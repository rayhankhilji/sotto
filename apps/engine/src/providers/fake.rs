//! A real local HTTP server for tests: it records requests and answers with scripted replies.

use serde_json::Value;
use std::io::{BufRead, BufReader, Read, Write};
use std::net::{TcpListener, TcpStream};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

#[derive(Clone, Debug)]
pub struct Part {
    pub name: String,
    pub filename: Option<String>,
    pub data: Vec<u8>,
}

impl Part {
    pub fn text(&self) -> String {
        String::from_utf8_lossy(&self.data).into_owned()
    }
}

#[derive(Clone, Debug)]
pub struct Recorded {
    pub method: String,
    pub path: String,
    pub headers: Vec<(String, String)>,
    pub body: Option<Value>,
    pub form: Option<Vec<Part>>,
}

impl Recorded {
    pub fn header(&self, name: &str) -> Option<&str> {
        self.headers.iter().find(|(n, _)| n.eq_ignore_ascii_case(name)).map(|(_, v)| v.as_str())
    }

    pub fn json(&self) -> &Value {
        self.body.as_ref().expect("a JSON body")
    }

    pub fn field(&self, name: &str) -> Option<String> {
        self.form.as_ref()?.iter().find(|p| p.name == name).map(Part::text)
    }

    pub fn file(&self, name: &str) -> Option<&Part> {
        self.form.as_ref()?.iter().find(|p| p.name == name)
    }

    pub fn all(&self, name: &str) -> Vec<String> {
        self.form.iter().flatten().filter(|p| p.name == name).map(Part::text).collect()
    }
}

pub struct Reply {
    pub status: u16,
    pub headers: Vec<(String, String)>,
    pub body: Vec<u8>,
    pub delay: Duration,
}

impl Reply {
    pub fn text(status: u16, body: &str) -> Self {
        Reply { status, headers: Vec::new(), body: body.as_bytes().to_vec(), delay: Duration::ZERO }
    }

    pub fn header(mut self, name: &str, value: &str) -> Self {
        self.headers.push((name.into(), value.into()));
        self
    }

    /// Answer only after this long.
    pub fn after(mut self, ms: u64) -> Self {
        self.delay = Duration::from_millis(ms);
        self
    }
}

pub fn json(value: Value) -> Reply {
    json_status(value, 200)
}

pub fn json_status(value: Value, status: u16) -> Reply {
    Reply::text(status, &value.to_string()).header("content-type", "application/json")
}

type ReplyFn = dyn Fn(&Recorded, usize) -> Reply + Send + Sync;

pub struct FakeServer {
    pub url: String,
    requests: Arc<Mutex<Vec<Recorded>>>,
    stopped: Arc<AtomicBool>,
    port: u16,
}

impl FakeServer {
    pub fn requests(&self) -> Vec<Recorded> {
        self.requests.lock().unwrap().clone()
    }

    pub fn request(&self, i: usize) -> Recorded {
        self.requests()[i].clone()
    }
}

impl Drop for FakeServer {
    fn drop(&mut self) {
        self.stopped.store(true, Ordering::SeqCst);
        let _ = TcpStream::connect(("127.0.0.1", self.port));
    }
}

pub fn fake_server(reply: impl Fn(&Recorded, usize) -> Reply + Send + Sync + 'static) -> FakeServer {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let port = listener.local_addr().unwrap().port();
    let requests = Arc::new(Mutex::new(Vec::new()));
    let stopped = Arc::new(AtomicBool::new(false));
    let reply: Arc<ReplyFn> = Arc::new(reply);
    {
        let (requests, stopped) = (requests.clone(), stopped.clone());
        std::thread::spawn(move || {
            for stream in listener.incoming() {
                if stopped.load(Ordering::SeqCst) {
                    break;
                }
                let Ok(stream) = stream else { continue };
                let (requests, stopped, reply) = (requests.clone(), stopped.clone(), reply.clone());
                std::thread::spawn(move || serve(stream, &requests, &stopped, &*reply));
            }
        });
    }
    FakeServer { url: format!("http://127.0.0.1:{port}"), requests, stopped, port }
}

fn serve(stream: TcpStream, requests: &Mutex<Vec<Recorded>>, stopped: &AtomicBool, reply: &ReplyFn) {
    let mut writer = stream.try_clone().unwrap();
    let mut reader = BufReader::new(stream);
    loop {
        let mut line = String::new();
        if reader.read_line(&mut line).unwrap_or(0) == 0 || stopped.load(Ordering::SeqCst) {
            return;
        }
        let mut parts = line.split_whitespace();
        let method = parts.next().unwrap_or("").to_string();
        let target = parts.next().unwrap_or("/");
        let path = target.split('?').next().unwrap_or("/").to_string();
        let mut headers = Vec::new();
        loop {
            let mut h = String::new();
            if reader.read_line(&mut h).unwrap_or(0) == 0 {
                return;
            }
            let h = h.trim_end();
            if h.is_empty() {
                break;
            }
            if let Some((n, v)) = h.split_once(':') {
                headers.push((n.trim().to_ascii_lowercase(), v.trim().to_string()));
            }
        }
        let header = |name: &str| headers.iter().find(|(n, _)| n == name).map(|(_, v)| v.clone());
        let len: usize = header("content-length").and_then(|l| l.parse().ok()).unwrap_or(0);
        let mut raw = vec![0; len];
        if reader.read_exact(&mut raw).is_err() {
            return;
        }
        let content_type = header("content-type").unwrap_or_default();
        let (body, form) = if content_type.contains("multipart/form-data") {
            (None, Some(parse_form(&content_type, &raw)))
        } else if raw.is_empty() {
            (None, None)
        } else {
            (Some(serde_json::from_slice(&raw).unwrap_or(Value::Null)), None)
        };
        let recorded = Recorded { method: method.clone(), path, headers, body, form };
        let index = {
            let mut list = requests.lock().unwrap();
            list.push(recorded.clone());
            list.len() - 1
        };
        let answer = reply(&recorded, index);
        if !answer.delay.is_zero() {
            std::thread::sleep(answer.delay);
        }
        let mut out = format!("HTTP/1.1 {} X\r\ncontent-length: {}\r\n", answer.status, answer.body.len());
        for (n, v) in &answer.headers {
            out.push_str(&format!("{n}: {v}\r\n"));
        }
        out.push_str("\r\n");
        let mut bytes = out.into_bytes();
        if method != "HEAD" {
            bytes.extend_from_slice(&answer.body);
        }
        if writer.write_all(&bytes).is_err() {
            return;
        }
    }
}

fn parse_form(content_type: &str, raw: &[u8]) -> Vec<Part> {
    let boundary = content_type.split("boundary=").nth(1).unwrap_or("").trim_matches('"');
    let delimiter = format!("--{boundary}");
    let mut parts = Vec::new();
    let mut rest = raw;
    while let Some(start) = find(rest, delimiter.as_bytes()) {
        rest = &rest[start + delimiter.len()..];
        if rest.starts_with(b"--") {
            break;
        }
        let rest_body = rest.strip_prefix(b"\r\n").unwrap_or(rest);
        let Some(head_end) = find(rest_body, b"\r\n\r\n") else { break };
        let head = String::from_utf8_lossy(&rest_body[..head_end]).into_owned();
        let after = &rest_body[head_end + 4..];
        let end = find(after, delimiter.as_bytes()).unwrap_or(after.len());
        let data = after[..end].strip_suffix(b"\r\n").unwrap_or(&after[..end]).to_vec();
        let disposition =
            head.lines().find(|l| l.to_ascii_lowercase().starts_with("content-disposition")).unwrap_or("");
        let attr = |key: &str| {
            disposition
                .split(';')
                .map(str::trim)
                .find_map(|p| p.strip_prefix(&format!("{key}=\"")))
                .map(|v| v.trim_end_matches('"').to_string())
        };
        parts.push(Part { name: attr("name").unwrap_or_default(), filename: attr("filename"), data });
        rest = after;
    }
    parts
}

fn find(haystack: &[u8], needle: &[u8]) -> Option<usize> {
    haystack.windows(needle.len()).position(|w| w == needle)
}
