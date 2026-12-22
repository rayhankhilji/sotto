//! A small blocking HTTP/1.1 client: TLS through rustls with the Mozilla roots (plus SSL_CERT_FILE and
//! NODE_EXTRA_CA_CERTS), HTTP(S)_PROXY with NO_PROXY, kept-alive connections for the next request to the
//! same host, redirects, a deadline per exchange, and cancellation that drops the connection at once.

use crate::cancel::Cancel;
use std::cell::RefCell;
use std::collections::HashMap;
use std::io::{self, BufRead, BufReader, Read, Write};
use std::net::{TcpStream, ToSocketAddrs};
use std::sync::{Arc, LazyLock, Mutex};
use std::time::{Duration, Instant};

#[derive(Clone, Debug)]
pub struct Request {
    pub method: String,
    pub url: String,
    pub headers: Vec<(String, String)>,
    pub body: Option<Vec<u8>>,
    pub timeout: Duration,
}

impl Request {
    pub fn new(method: &str, url: &str, timeout: Duration) -> Self {
        Request { method: method.into(), url: url.into(), headers: Vec::new(), body: None, timeout }
    }

    pub fn header(mut self, name: &str, value: &str) -> Self {
        self.headers.retain(|(n, _)| !n.eq_ignore_ascii_case(name));
        self.headers.push((name.to_ascii_lowercase(), value.to_string()));
        self
    }

    pub fn body(mut self, body: Vec<u8>) -> Self {
        self.body = Some(body);
        self
    }
}

#[derive(Clone, Debug)]
pub struct Response {
    pub status: u16,
    pub headers: Vec<(String, String)>,
    pub body: Vec<u8>,
}

impl Response {
    pub fn ok(&self) -> bool {
        (200..300).contains(&self.status)
    }

    pub fn header(&self, name: &str) -> Option<&str> {
        self.headers.iter().find(|(n, _)| n.eq_ignore_ascii_case(name)).map(|(_, v)| v.as_str())
    }

    pub fn text(&self) -> String {
        String::from_utf8_lossy(&self.body).into_owned()
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum NetError {
    /// The exchange ran past its deadline.
    Timeout,
    /// The caller's token cancelled it.
    Cancelled,
    /// No connection, a reset, a TLS failure or a malformed reply.
    Failed(String),
}

impl std::fmt::Display for NetError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            NetError::Timeout => f.write_str("timed out"),
            NetError::Cancelled => f.write_str("cancelled"),
            NetError::Failed(m) => f.write_str(m),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Url {
    pub https: bool,
    pub host: String,
    pub port: u16,
    /// Path and query, starting with '/'.
    pub path: String,
}

impl Url {
    pub fn parse(url: &str) -> Option<Url> {
        let (https, rest) = if let Some(r) = strip_prefix_ci(url, "https://") {
            (true, r)
        } else {
            (false, strip_prefix_ci(url, "http://")?)
        };
        let end = rest.find(['/', '?', '#']).unwrap_or(rest.len());
        let (authority, tail) = rest.split_at(end);
        let authority = authority.rsplit('@').next().unwrap_or(authority);
        let (host, port) = if let Some(v6) = authority.strip_prefix('[') {
            let close = v6.find(']')?;
            let port = v6[close + 1..].strip_prefix(':');
            (v6[..close].to_string(), port)
        } else {
            match authority.rsplit_once(':') {
                Some((h, p)) => (h.to_string(), Some(p)),
                None => (authority.to_string(), None),
            }
        };
        if host.is_empty() {
            return None;
        }
        let port = match port.filter(|p| !p.is_empty()) {
            Some(p) => p.parse().ok()?,
            None if https => 443,
            None => 80,
        };
        let tail = tail.split('#').next().unwrap_or("");
        let path = if tail.starts_with('/') { tail.to_string() } else { format!("/{tail}") };
        Some(Url { https, host: host.to_ascii_lowercase(), port, path })
    }

    fn default_port(&self) -> bool {
        self.port == if self.https { 443 } else { 80 }
    }

    /// "host" or "host:port", as the Host header and `new URL(u).host` write it.
    pub fn host_header(&self) -> String {
        let host = if self.host.contains(':') { format!("[{}]", self.host) } else { self.host.clone() };
        if self.default_port() { host } else { format!("{host}:{}", self.port) }
    }

    pub fn origin(&self) -> String {
        format!("{}://{}", if self.https { "https" } else { "http" }, self.host_header())
    }
}

fn strip_prefix_ci<'a>(s: &'a str, prefix: &str) -> Option<&'a str> {
    (s.len() >= prefix.len() && s[..prefix.len()].eq_ignore_ascii_case(prefix)).then(|| &s[prefix.len()..])
}

// ── Connections ─────────────────────────────────────────────────────────────

enum Stream {
    Plain(TcpStream),
    Tls(Box<rustls::StreamOwned<rustls::ClientConnection, TcpStream>>),
}

impl Stream {
    fn tcp(&self) -> &TcpStream {
        match self {
            Stream::Plain(s) => s,
            Stream::Tls(s) => s.get_ref(),
        }
    }
}

impl Read for Stream {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        match self {
            Stream::Plain(s) => s.read(buf),
            Stream::Tls(s) => s.read(buf),
        }
    }
}

impl Write for Stream {
    fn write(&mut self, buf: &[u8]) -> io::Result<usize> {
        match self {
            Stream::Plain(s) => s.write(buf),
            Stream::Tls(s) => s.write(buf),
        }
    }
    fn flush(&mut self) -> io::Result<()> {
        match self {
            Stream::Plain(s) => s.flush(),
            Stream::Tls(s) => s.flush(),
        }
    }
}

/// One HTTP exchange, as `trace` records it. Times are from the start of the exchange.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Exchange {
    /// Opening the connection (DNS, TCP, proxy tunnel, TLS); 0 when a kept-alive connection served it.
    pub connect_ms: u64,
    /// The reply's first line arrived.
    pub ttfb_ms: u64,
    /// The whole reply was read.
    pub ms: u64,
    pub status: u16,
}

thread_local! {
    static TRACE: RefCell<Option<Vec<Exchange>>> = const { RefCell::new(None) };
}

/// Runs `f` and returns the HTTP exchanges it made on this thread, so a compile can say where its time went.
pub fn trace<T>(f: impl FnOnce() -> T) -> (T, Vec<Exchange>) {
    let outer = TRACE.with(|t| t.borrow_mut().replace(Vec::new()));
    let value = f();
    let exchanges = TRACE.with(|t| std::mem::replace(&mut *t.borrow_mut(), outer)).unwrap_or_default();
    (value, exchanges)
}

fn record(exchange: Exchange) {
    TRACE.with(|t| {
        if let Some(list) = t.borrow_mut().as_mut() {
            list.push(exchange);
        }
    });
}

fn ms_since(start: Instant) -> u64 {
    start.elapsed().as_millis() as u64
}

/// Idle kept-alive connections by origin, so a warmed connection serves the compile that follows.
type Idle = HashMap<String, Vec<(Instant, Stream)>>;
static POOL: LazyLock<Mutex<Idle>> = LazyLock::new(|| Mutex::new(HashMap::new()));
const IDLE_MAX: Duration = Duration::from_secs(50);

fn pooled(origin: &str) -> Option<Stream> {
    let mut pool = POOL.lock().unwrap_or_else(|e| e.into_inner());
    let idle = pool.get_mut(origin)?;
    while let Some((at, stream)) = idle.pop() {
        if at.elapsed() < IDLE_MAX {
            return Some(stream);
        }
    }
    None
}

fn give_back(origin: String, stream: Stream) {
    let mut pool = POOL.lock().unwrap_or_else(|e| e.into_inner());
    let idle = pool.entry(origin).or_default();
    idle.retain(|(at, _)| at.elapsed() < IDLE_MAX);
    if idle.len() < 4 {
        idle.push((Instant::now(), stream));
    }
}

static TLS: LazyLock<Arc<rustls::ClientConfig>> = LazyLock::new(|| {
    use rustls::pki_types::{CertificateDer, pem::PemObject};
    let mut roots = rustls::RootCertStore::empty();
    roots.extend(webpki_roots::TLS_SERVER_ROOTS.iter().cloned());
    for var in ["SSL_CERT_FILE", "NODE_EXTRA_CA_CERTS"] {
        let Some(path) = std::env::var_os(var) else { continue };
        if let Ok(certs) = CertificateDer::pem_file_iter(path) {
            for cert in certs.flatten() {
                let _ = roots.add(cert);
            }
        }
    }
    // ring keeps the build free of a C/CMake toolchain (aws-lc-rs needs one); its lack of post-quantum key
    // exchange is why rustls marks it deprecated.
    #[allow(deprecated)]
    let provider = Arc::new(rustls::crypto::ring::default_provider());
    let config = rustls::ClientConfig::builder_with_provider(provider)
        .with_safe_default_protocol_versions()
        .expect("TLS versions")
        .with_root_certificates(roots)
        .with_no_client_auth();
    Arc::new(config)
});

fn env_any(names: &[&str]) -> Option<String> {
    names.iter().find_map(|n| std::env::var(n).ok()).filter(|v| !v.trim().is_empty())
}

/// The proxy for a URL, from HTTPS_PROXY / HTTP_PROXY, unless NO_PROXY covers the host.
fn proxy_for(url: &Url) -> Option<Url> {
    let proxy =
        if url.https { env_any(&["HTTPS_PROXY", "https_proxy"]) } else { env_any(&["HTTP_PROXY", "http_proxy"]) }?;
    let no_proxy = env_any(&["NO_PROXY", "no_proxy"]).unwrap_or_default();
    if bypasses(&no_proxy, &url.host) {
        return None;
    }
    let with_scheme = if proxy.contains("://") { proxy } else { format!("http://{proxy}") };
    Url::parse(&with_scheme)
}

fn bypasses(no_proxy: &str, host: &str) -> bool {
    no_proxy.split([',', ' ']).map(str::trim).filter(|e| !e.is_empty()).any(|entry| {
        if entry == "*" {
            return true;
        }
        let entry = entry.trim_start_matches("*.").trim_start_matches('.');
        let entry = entry.rsplit_once(':').filter(|(_, p)| p.parse::<u16>().is_ok()).map_or(entry, |(h, _)| h);
        if let Some((net, bits)) = entry.split_once('/') {
            return in_cidr(host, net, bits);
        }
        let entry = entry.to_ascii_lowercase();
        host == entry || host.ends_with(&format!(".{entry}"))
    })
}

fn in_cidr(host: &str, net: &str, bits: &str) -> bool {
    let (Ok(host), Ok(net), Ok(bits)) =
        (host.parse::<std::net::Ipv4Addr>(), net.parse::<std::net::Ipv4Addr>(), bits.parse::<u32>())
    else {
        return false;
    };
    if bits > 32 {
        return false;
    }
    let mask = if bits == 0 { 0 } else { u32::MAX << (32 - bits) };
    u32::from(host) & mask == u32::from(net) & mask
}

fn base64(input: &[u8]) -> String {
    const ALPHABET: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::new();
    for chunk in input.chunks(3) {
        let b = [chunk[0], *chunk.get(1).unwrap_or(&0), *chunk.get(2).unwrap_or(&0)];
        let n = (u32::from(b[0]) << 16) | (u32::from(b[1]) << 8) | u32::from(b[2]);
        for i in 0..4 {
            if i <= chunk.len() {
                out.push(ALPHABET[(n >> (18 - 6 * i) & 63) as usize] as char);
            } else {
                out.push('=');
            }
        }
    }
    out
}

fn percent_decode(s: &str) -> String {
    let bytes = s.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%'
            && let Some(v) = s.get(i + 1..i + 3).and_then(|h| u8::from_str_radix(h, 16).ok())
        {
            out.push(v);
            i += 3;
            continue;
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

/// "user:pass" from a proxy URL, for Proxy-Authorization.
fn proxy_auth(raw: &str) -> Option<String> {
    let rest = raw.split("://").nth(1).unwrap_or(raw);
    let authority = rest.split('/').next()?;
    let (userinfo, _) = authority.rsplit_once('@')?;
    Some(format!("Basic {}", base64(percent_decode(userinfo).as_bytes())))
}

fn connect_tcp(host: &str, port: u16, deadline: Instant) -> Result<TcpStream, NetError> {
    let addrs = (host, port).to_socket_addrs().map_err(|e| NetError::Failed(format!("can't resolve {host}: {e}")))?;
    let mut last = NetError::Failed(format!("can't resolve {host}"));
    for addr in addrs {
        let left = deadline.saturating_duration_since(Instant::now());
        if left.is_zero() {
            return Err(NetError::Timeout);
        }
        match TcpStream::connect_timeout(&addr, left) {
            Ok(s) => {
                let _ = s.set_nodelay(true);
                return Ok(s);
            }
            Err(e) if e.kind() == io::ErrorKind::TimedOut => last = NetError::Timeout,
            Err(e) => last = NetError::Failed(e.to_string()),
        }
    }
    Err(last)
}

fn set_deadline(tcp: &TcpStream, deadline: Instant) -> Result<(), NetError> {
    let left = deadline.saturating_duration_since(Instant::now());
    if left.is_zero() {
        return Err(NetError::Timeout);
    }
    tcp.set_read_timeout(Some(left)).and_then(|_| tcp.set_write_timeout(Some(left))).map_err(io_error)
}

fn io_error(e: io::Error) -> NetError {
    match e.kind() {
        io::ErrorKind::TimedOut | io::ErrorKind::WouldBlock => NetError::Timeout,
        _ => NetError::Failed(e.to_string()),
    }
}

fn open(url: &Url, deadline: Instant) -> Result<(Stream, bool), NetError> {
    let proxy = proxy_for(url);
    let raw_proxy =
        if url.https { env_any(&["HTTPS_PROXY", "https_proxy"]) } else { env_any(&["HTTP_PROXY", "http_proxy"]) };
    let tcp = match &proxy {
        Some(p) => connect_tcp(&p.host, p.port, deadline)?,
        None => connect_tcp(&url.host, url.port, deadline)?,
    };
    set_deadline(&tcp, deadline)?;
    if !url.https {
        // Plain HTTP through a proxy sends absolute-form requests on the proxy connection.
        return Ok((Stream::Plain(tcp), proxy.is_some()));
    }
    let mut tcp = tcp;
    if proxy.is_some() {
        let target = format!(
            "{}:{}",
            if url.host.contains(':') { format!("[{}]", url.host) } else { url.host.clone() },
            url.port
        );
        let mut connect = format!("CONNECT {target} HTTP/1.1\r\nHost: {target}\r\n");
        if let Some(auth) = raw_proxy.as_deref().and_then(proxy_auth) {
            connect.push_str(&format!("Proxy-Authorization: {auth}\r\n"));
        }
        connect.push_str("\r\n");
        tcp.write_all(connect.as_bytes()).map_err(io_error)?;
        let mut reader = BufReader::new(&tcp);
        let (status, _) = read_head(&mut reader)?;
        if !reader.buffer().is_empty() {
            return Err(NetError::Failed("proxy sent data before the tunnel opened".into()));
        }
        if status != 200 {
            return Err(NetError::Failed(format!("proxy refused the tunnel ({status})")));
        }
    }
    let name = rustls::pki_types::ServerName::try_from(url.host.clone())
        .map_err(|_| NetError::Failed(format!("bad host name {}", url.host)))?;
    let conn = rustls::ClientConnection::new(TLS.clone(), name).map_err(|e| NetError::Failed(e.to_string()))?;
    Ok((Stream::Tls(Box::new(rustls::StreamOwned::new(conn, tcp))), false))
}

fn read_line(reader: &mut impl BufRead) -> Result<String, NetError> {
    let mut line = Vec::new();
    let n = reader.read_until(b'\n', &mut line).map_err(io_error)?;
    if n == 0 {
        return Err(NetError::Failed("the connection closed before a reply".into()));
    }
    Ok(String::from_utf8_lossy(&line).trim_end_matches(['\r', '\n']).to_string())
}

fn read_head(reader: &mut impl BufRead) -> Result<(u16, Vec<(String, String)>), NetError> {
    let mut status_line = read_line(reader)?;
    loop {
        let status: u16 = status_line
            .split_whitespace()
            .nth(1)
            .and_then(|s| s.parse().ok())
            .ok_or_else(|| NetError::Failed("malformed reply".into()))?;
        let mut headers = Vec::new();
        loop {
            let line = read_line(reader)?;
            if line.is_empty() {
                break;
            }
            if let Some((n, v)) = line.split_once(':') {
                headers.push((n.trim().to_ascii_lowercase(), v.trim().to_string()));
            }
        }
        // 1xx interim replies (100 Continue) are followed by the real one.
        if (100..200).contains(&status) && status != 101 {
            status_line = read_line(reader)?;
            continue;
        }
        return Ok((status, headers));
    }
}

/// One exchange on an open stream. Returns the response and whether the stream can be reused.
/// Body bytes as they arrive, for a 2xx reply (the whole body still comes back in the Response).
pub type BodySink<'a> = &'a mut dyn FnMut(&[u8]);

/// The same sink again for one more attempt (a retry, a redirect).
fn again<'s>(sink: &'s mut Option<BodySink<'_>>) -> Option<BodySink<'s>> {
    match sink {
        Some(sink) => Some(&mut **sink),
        None => None,
    }
}

fn exchange(
    stream: &mut Stream,
    req: &Request,
    url: &Url,
    absolute: bool,
    mut sink: Option<BodySink>,
    replied: &mut bool,
) -> Result<(Response, bool, Instant), NetError> {
    let target = if absolute { format!("{}{}", url.origin(), url.path) } else { url.path.clone() };
    let mut head = format!("{} {target} HTTP/1.1\r\nhost: {}\r\n", req.method, url.host_header());
    let has = |name: &str| req.headers.iter().any(|(n, _)| n.eq_ignore_ascii_case(name));
    for (n, v) in &req.headers {
        head.push_str(&format!("{n}: {v}\r\n"));
    }
    if !has("accept") {
        head.push_str("accept: */*\r\n");
    }
    if !has("user-agent") {
        head.push_str(concat!("user-agent: sotto/", env!("CARGO_PKG_VERSION"), "\r\n"));
    }
    head.push_str("accept-encoding: identity\r\n");
    if let Some(body) = &req.body {
        head.push_str(&format!("content-length: {}\r\n", body.len()));
    } else if req.method != "GET" && req.method != "HEAD" {
        head.push_str("content-length: 0\r\n");
    }
    head.push_str("\r\n");
    let mut out = head.into_bytes();
    if let Some(body) = &req.body {
        out.extend_from_slice(body);
    }
    stream.write_all(&out).map_err(io_error)?;
    stream.flush().map_err(io_error)?;

    let mut reader = BufReader::new(stream);
    let (status, headers) = read_head(&mut reader)?;
    // From here the server has answered: the request reached it, and body bytes may already be in the sink.
    *replied = true;
    let first_byte = Instant::now();
    let header = |name: &str| headers.iter().find(|(n, _)| n == name).map(|(_, v)| v.to_ascii_lowercase());
    let mut reusable = header("connection").as_deref() != Some("close");
    if !(200..300).contains(&status) {
        sink = None;
    }
    let mut emit = |bytes: &[u8]| {
        if let Some(sink) = sink.as_mut().filter(|_| !bytes.is_empty()) {
            sink(bytes);
        }
    };
    let mut body = Vec::new();
    if req.method == "HEAD" || status == 204 || status == 304 {
        // No body.
    } else if header("transfer-encoding").is_some_and(|t| t.contains("chunked")) {
        loop {
            let size_line = read_line(&mut reader)?;
            let size = usize::from_str_radix(size_line.split(';').next().unwrap_or("").trim(), 16)
                .map_err(|_| NetError::Failed("malformed chunked reply".into()))?;
            if size == 0 {
                // Trailers, then the blank line.
                while !read_line(&mut reader)?.is_empty() {}
                break;
            }
            let start = body.len();
            body.resize(start + size, 0);
            reader.read_exact(&mut body[start..]).map_err(io_error)?;
            emit(&body[start..]);
            read_line(&mut reader)?;
        }
    } else if let Some(len) = header("content-length").and_then(|l| l.parse::<usize>().ok()) {
        body.resize(len, 0);
        let mut filled = 0;
        while filled < len {
            let n = reader.read(&mut body[filled..]).map_err(io_error)?;
            if n == 0 {
                return Err(io_error(io::ErrorKind::UnexpectedEof.into()));
            }
            emit(&body[filled..filled + n]);
            filled += n;
        }
    } else {
        let mut piece = [0u8; 16 * 1024];
        loop {
            let n = reader.read(&mut piece).map_err(io_error)?;
            if n == 0 {
                break;
            }
            body.extend_from_slice(&piece[..n]);
            emit(&piece[..n]);
        }
        reusable = false;
    }
    if !reader.buffer().is_empty() {
        reusable = false;
    }
    Ok((Response { status, headers, body }, reusable, first_byte))
}

fn send_once(
    req: &Request,
    url: &Url,
    deadline: Instant,
    cancel: Option<&Cancel>,
    mut sink: Option<BodySink>,
) -> Result<Response, NetError> {
    let origin = url.origin();
    // A kept-alive connection may have been closed by the server meanwhile: one fresh retry if nothing came back.
    // HTTPS through a proxy pools too: the CONNECT tunnel carries TLS to the origin, so it is the origin's
    // connection. Plain HTTP through a proxy (absolute-form) is never given back, so never comes out here.
    let reused = pooled(&origin);
    let mut attempts: Vec<Option<Stream>> = vec![reused];
    if attempts[0].is_some() {
        attempts.push(None);
    }
    let mut last = NetError::Failed("no connection".into());
    for (i, slot) in attempts.into_iter().enumerate() {
        let was_reused = slot.is_some();
        let started = Instant::now();
        let (mut stream, absolute) = match slot {
            Some(s) => (s, false),
            None => open(url, deadline)?,
        };
        let connect_ms = if was_reused { 0 } else { ms_since(started) };
        let _watch = match cancel {
            Some(c) => Some(c.watch(stream.tcp()).ok_or(NetError::Cancelled)?),
            None => None,
        };
        set_deadline(stream.tcp(), deadline)?;
        let mut replied = false;
        match exchange(&mut stream, req, url, absolute, again(&mut sink), &mut replied) {
            Ok((response, reusable, first_byte)) => {
                let ttfb_ms = first_byte.duration_since(started).as_millis() as u64;
                record(Exchange { connect_ms, ttfb_ms, ms: ms_since(started), status: response.status });
                if reusable && !absolute && !cancel.is_some_and(Cancel::is_cancelled) {
                    give_back(origin, stream);
                }
                return Ok(response);
            }
            Err(e) => {
                if cancel.is_some_and(Cancel::is_cancelled) {
                    return Err(NetError::Cancelled);
                }
                // Retry only a pooled connection the server had already closed: nothing came back on it. Once a
                // reply has started, sending again would repeat the request (a second paid model call) and feed
                // a second body into a sink that already holds part of the first.
                if e == NetError::Timeout || !was_reused || i > 0 || replied {
                    return Err(e);
                }
                last = e;
            }
        }
    }
    Err(last)
}

/// Send a request, following up to 20 redirects as fetch does. Fails with Timeout once `req.timeout`
/// has passed, and with Cancelled as soon as the token is cancelled.
pub fn send(req: &Request, cancel: Option<&Cancel>) -> Result<Response, NetError> {
    send_streaming(req, cancel, None)
}

/// `send`, handing the final 2xx reply's body to `sink` as it arrives (a streamed model reply).
pub fn send_streaming(
    req: &Request,
    cancel: Option<&Cancel>,
    mut sink: Option<BodySink>,
) -> Result<Response, NetError> {
    let deadline = Instant::now() + req.timeout;
    let mut req = req.clone();
    let mut url = Url::parse(&req.url).ok_or_else(|| NetError::Failed(format!("invalid URL {}", req.url)))?;
    for _ in 0..=20 {
        if cancel.is_some_and(Cancel::is_cancelled) {
            return Err(NetError::Cancelled);
        }
        let response = send_once(&req, &url, deadline, cancel, again(&mut sink))?;
        let location = response.header("location").map(String::from);
        let Some(location) = location.filter(|_| matches!(response.status, 301 | 302 | 303 | 307 | 308)) else {
            return Ok(response);
        };
        let next = if location.starts_with("http://") || location.starts_with("https://") {
            Url::parse(&location)
        } else if location.starts_with('/') {
            Some(Url { path: location.clone(), ..url.clone() })
        } else {
            let dir = url.path.rsplit_once('/').map_or("", |(d, _)| d);
            Some(Url { path: format!("{dir}/{location}"), ..url.clone() })
        }
        .ok_or_else(|| NetError::Failed("bad redirect".into()))?;
        if response.status == 303 || (matches!(response.status, 301 | 302) && req.method == "POST") {
            req.method = "GET".into();
            req.body = None;
            req.headers.retain(|(n, _)| n != "content-type");
        }
        if next.origin() != url.origin() {
            req.headers.retain(|(n, _)| !matches!(n.as_str(), "authorization" | "x-api-key" | "x-goog-api-key"));
        }
        url = next;
    }
    Err(NetError::Failed("too many redirects".into()))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_urls_like_fetch() {
        let u = Url::parse("https://api.example.com/v1/chat?x=1#frag").unwrap();
        assert_eq!((u.https, u.host.as_str(), u.port, u.path.as_str()), (true, "api.example.com", 443, "/v1/chat?x=1"));
        let u = Url::parse("http://user:pw@127.0.0.1:11434").unwrap();
        assert_eq!((u.host.as_str(), u.port, u.path.as_str()), ("127.0.0.1", 11434, "/"));
        assert_eq!(u.host_header(), "127.0.0.1:11434");
        assert_eq!(Url::parse("http://[::1]:8080/x").unwrap().host_header(), "[::1]:8080");
        assert!(Url::parse("ftp://x").is_none());
        assert!(Url::parse("http://").is_none());
    }

    #[test]
    fn no_proxy_matches_hosts_suffixes_wildcards_and_cidrs() {
        assert!(bypasses("localhost,127.0.0.1", "127.0.0.1"));
        assert!(bypasses(".example.com", "api.example.com"));
        assert!(bypasses("example.com", "api.example.com"));
        assert!(!bypasses("example.com", "badexample.com"));
        assert!(bypasses("*", "anything"));
        assert!(bypasses("10.0.0.0/8", "10.2.3.4"));
        assert!(!bypasses("10.0.0.0/8", "11.2.3.4"));
    }

    #[test]
    fn trace_records_each_exchange_and_reuses_the_kept_alive_connection() {
        use std::io::{BufRead, BufReader, Write};
        use std::sync::atomic::{AtomicUsize, Ordering};
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let port = listener.local_addr().unwrap().port();
        let accepts = Arc::new(AtomicUsize::new(0));
        let counted = accepts.clone();
        std::thread::spawn(move || {
            for stream in listener.incoming().flatten() {
                counted.fetch_add(1, Ordering::SeqCst);
                std::thread::spawn(move || {
                    let mut reader = BufReader::new(stream.try_clone().unwrap());
                    let mut writer = stream;
                    loop {
                        let mut line = String::new();
                        if reader.read_line(&mut line).unwrap_or(0) == 0 {
                            return;
                        }
                        while line != "\r\n" {
                            line.clear();
                            if reader.read_line(&mut line).unwrap_or(0) == 0 {
                                return;
                            }
                        }
                        let reply = "HTTP/1.1 200 OK\r\ncontent-length: 2\r\nconnection: keep-alive\r\n\r\nok";
                        if writer.write_all(reply.as_bytes()).is_err() {
                            return;
                        }
                    }
                });
            }
        });
        let url = format!("http://127.0.0.1:{port}/x");
        let timeout = Duration::from_secs(5);
        let (bodies, calls) =
            trace(|| (0..2).map(|_| send(&Request::new("GET", &url, timeout), None).unwrap().body).collect::<Vec<_>>());
        assert_eq!(bodies, vec![b"ok".to_vec(), b"ok".to_vec()]);
        assert_eq!(calls.len(), 2);
        assert!(calls.iter().all(|c| c.status == 200 && c.ttfb_ms <= c.ms));
        assert_eq!(calls[1].connect_ms, 0);
        assert_eq!(accepts.load(Ordering::SeqCst), 1, "the second request rode the first connection");
        // Outside trace nothing is recorded, and nested traces don't leak into the outer one.
        let (_, outer) = trace(|| {
            let (_, inner) = trace(|| send(&Request::new("GET", &url, timeout), None).unwrap());
            assert_eq!(inner.len(), 1);
        });
        assert!(outer.is_empty());
    }

    #[test]
    fn base64_encodes() {
        assert_eq!(base64(b"user:pass"), "dXNlcjpwYXNz");
        assert_eq!(base64(b"ab"), "YWI=");
        assert_eq!(base64(b"a"), "YQ==");
    }
}

#[cfg(test)]
mod live {
    /// Run by hand (`cargo test -- --ignored live`): TLS through the environment's proxy and CA settings.
    #[test]
    #[ignore]
    fn live_https_through_the_environment() {
        let req = super::Request::new("HEAD", "https://openrouter.ai/api/v1", std::time::Duration::from_secs(10));
        let response = super::send(&req, None).unwrap();
        assert!(response.status > 0);
        let again =
            super::send(&super::Request::new("GET", "https://openrouter.ai/api/v1/models", req.timeout), None).unwrap();
        assert!(again.ok(), "{}", again.status);
        assert!(again.body.len() > 1000);
        // The proxy tunnel (if any) stays open between calls, unless a reply asked to close it.
        let closes = again.header("connection").is_some_and(|c| c.eq_ignore_ascii_case("close"));
        let (third, calls) = super::trace(|| super::send(&req, None).unwrap());
        assert!(third.status > 0);
        assert!(closes || calls[0].connect_ms == 0, "the kept-alive connection was reused");
    }
}
