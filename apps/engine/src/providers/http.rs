//! One HTTP exchange with a provider: timeout, caller cancel, one retry with backoff on 429/5xx, and every
//! failure mapped to a ProviderError a person can act on. Never logs bodies or keys.

use super::catalog::spec;
use crate::cancel::{self, Cancel};
use crate::contracts::ProviderKind;
use crate::error::{Error, ProviderError, ProviderErrorKind as Kind};
use crate::js;
use crate::net::{self, NetError, Request, Url};
use serde_json::Value;
use std::time::Duration;

pub struct HttpOptions<'a> {
    pub provider: ProviderKind,
    /// Shown in messages: "OpenRouter", "Ollama at 127.0.0.1:11434".
    pub label: String,
    pub headers: Vec<(String, String)>,
    pub timeout: Duration,
    pub cancel: Option<&'a Cancel>,
    /// Retries on 429 and 5xx. Default 1.
    pub retries: u32,
}

impl<'a> HttpOptions<'a> {
    pub fn new(provider: ProviderKind, label: impl Into<String>) -> Self {
        HttpOptions {
            provider,
            label: label.into(),
            headers: Vec::new(),
            timeout: Duration::from_secs(60),
            cancel: None,
            retries: 1,
        }
    }
}

pub enum Body {
    Json(String),
    /// A ready-made body with its content type (multipart forms).
    Raw {
        content_type: String,
        bytes: Vec<u8>,
    },
}

const MAX_RETRY_WAIT_MS: f64 = 4000.0;

pub fn request_json(url: &str, method: &str, body: Option<Body>, options: &HttpOptions) -> Result<Value, Error> {
    let response = request(url, method, body, options, None)?;
    serde_json::from_slice(&response.body).map_err(|_| not_json(response.status, options))
}

/// A streamed POST: the 2xx body goes to `sink` as it arrives and comes back whole at the end. Retries and
/// errors as request_json (a refused request has sent nothing to the sink).
pub fn request_stream(
    url: &str,
    body: Body,
    options: &HttpOptions,
    sink: net::BodySink,
) -> Result<net::Response, Error> {
    request(url, "POST", Some(body), options, Some(sink))
}

pub fn not_json(status: u16, options: &HttpOptions) -> Error {
    let mut error = provider_error(
        Kind::BadOutput,
        options.provider,
        format!("{} sent a response that isn't JSON.", options.label),
        hint_for(Kind::BadOutput, options.provider),
    );
    error.status = Some(status);
    Error::Provider(error)
}

fn request(
    url: &str,
    method: &str,
    body: Option<Body>,
    options: &HttpOptions,
    mut sink: Option<net::BodySink>,
) -> Result<net::Response, Error> {
    let mut req = Request::new(method, url, options.timeout);
    for (name, value) in &options.headers {
        req = req.header(name, value);
    }
    match body {
        Some(Body::Json(text)) => req = req.header("content-type", "application/json").body(text.into_bytes()),
        Some(Body::Raw { content_type, bytes }) => req = req.header("content-type", &content_type).body(bytes),
        None => {}
    }
    let mut attempt = 0;
    loop {
        let sink = sink.as_mut().map(|s| &mut **s as net::BodySink);
        let response = net::send_streaming(&req, options.cancel, sink).map_err(|e| network_error(e, options))?;
        if response.ok() {
            return Ok(response);
        }
        let wait = retry_delay(response.header("retry-after"), attempt);
        // A long Retry-After (a daily cap, a quota) won't clear in one retry: fail now and say when.
        let retryable = response.status == 429 || response.status >= 500;
        if let Some(wait) = wait.filter(|_| retryable && attempt < options.retries) {
            if cancel::sleep(options.cancel, Duration::from_millis(wait as u64)) {
                return Err(Error::Aborted);
            }
            attempt += 1;
            continue;
        }
        return Err(Error::Provider(status_error(response.status, &response.text(), options)));
    }
}

fn provider_error(kind: Kind, provider: ProviderKind, message: String, hint: String) -> ProviderError {
    ProviderError { kind, provider: Some(provider), message, hint, status: None }
}

pub fn network_error(error: NetError, options: &HttpOptions) -> Error {
    if options.cancel.is_some_and(Cancel::is_cancelled) || error == NetError::Cancelled {
        return Error::Aborted;
    }
    let (message, hint) = if error == NetError::Timeout {
        let seconds = (options.timeout.as_millis() as f64 / 1000.0).round();
        (
            format!("{} didn't answer within {seconds} s.", options.label),
            if spec(options.provider).local {
                "The model may still be loading. Try again, or pick a smaller model.".to_string()
            } else {
                "Try again in a moment, or switch to another provider.".to_string()
            },
        )
    } else {
        (format!("Couldn't reach {}.", options.label), hint_for(Kind::Unreachable, options.provider))
    };
    Error::Provider(provider_error(Kind::Unreachable, options.provider, message, hint))
}

/// Sotto Cloud's "not on your plan" codes: a settings problem, not a bad key.
const PLAN_CODES: [&str; 3] = ["model_requires_pro", "pro_required", "subscription_inactive"];

pub fn status_error(status: u16, body: &str, options: &HttpOptions) -> ProviderError {
    let vendor = vendor_error(body);
    let kind = kind_for_status(status, &vendor.message, &vendor.code);
    let suffix = if vendor.message.is_empty() { ".".to_string() } else { format!(": {}", vendor.message) };
    let when = vendor.resets_at.map(|r| format!(" It resets {r}.")).unwrap_or_default();
    let label = &options.label;
    let lead = if status == 402 {
        format!("{label} says the account is out of credits")
    } else if status == 401 || (kind == Kind::Auth && status == 400) {
        format!("{label} rejected the key")
    } else if status == 403 {
        format!("{label} refused access")
    } else if kind == Kind::RateLimit {
        format!("{label} is rate limiting requests")
    } else if kind == Kind::Unreachable {
        format!("{label} is having trouble ({status})")
    } else {
        format!("{label} couldn't handle the request ({status})")
    };
    let hint = if status == 402 {
        credits_hint(options.provider).to_string()
    } else if PLAN_CODES.contains(&vendor.code.as_str()) {
        "Use a model on your plan (sotto-cloud/auto), or upgrade.".to_string()
    } else {
        hint_for(kind, options.provider)
    };
    ProviderError {
        kind,
        provider: Some(options.provider),
        message: format!("{lead}{suffix}{when}"),
        hint,
        status: Some(status),
    }
}

fn kind_for_status(status: u16, detail: &str, code: &str) -> Kind {
    if PLAN_CODES.contains(&code) {
        return Kind::Config;
    }
    match status {
        401 | 403 => Kind::Auth,
        429 | 402 => Kind::RateLimit,
        s if s >= 500 => Kind::Unreachable,
        // Some vendors answer 400 for a bad key.
        400 if crate::js_re!(r"(?i)api[ _-]?key|unauthori[sz]ed|invalid.*(key|token)").is_match(detail) => Kind::Auth,
        _ => Kind::Config,
    }
}

pub fn hint_for(kind: Kind, provider: ProviderKind) -> String {
    let spec = spec(provider);
    match kind {
        Kind::Auth => {
            if provider == ProviderKind::SottoCloud {
                return "Check your Sotto Cloud key in Settings, or set SOTTO_CLOUD_KEY (get one with: sotto cloud trial)."
                    .into();
            }
            match spec.env_key {
                Some(env) => format!(
                    "Check the key in Settings, or set {env}{}.",
                    spec.keys_url.map(|u| format!(". Keys: {u}")).unwrap_or_default()
                ),
                None => "Check the server's API key setting.".into(),
            }
        }
        Kind::RateLimit => "Wait a few seconds and try again, or switch to another provider.".into(),
        Kind::Unreachable => match provider {
            ProviderKind::Ollama => "Start Ollama (ollama serve) and try again.".into(),
            ProviderKind::Lmstudio => "Open LM Studio and start its local server, then try again.".into(),
            _ if spec.local || provider == ProviderKind::OpenaiCompatible => {
                "Check the server is running and the base URL is right.".into()
            }
            _ => "Check your connection and try again, or switch to another provider.".into(),
        },
        Kind::BadOutput => "Try again, or pick a stronger model for compiling.".into(),
        Kind::Config => "Check the model name and provider settings.".into(),
    }
}

fn credits_hint(provider: ProviderKind) -> &'static str {
    match provider {
        ProviderKind::Openrouter => "Add credits at https://openrouter.ai/settings/credits.",
        ProviderKind::SottoCloud => "Upgrade your Sotto Cloud plan, or add your own provider key.",
        _ => "Top up the account, or switch to another provider.",
    }
}

#[derive(Debug, PartialEq)]
pub struct VendorError {
    pub message: String,
    pub code: String,
    pub resets_at: Option<String>,
}

/// The human part of a vendor error body (never more than a line), plus the OpenAI-style `code` and
/// Sotto Cloud's `resets_at` when present.
pub fn vendor_error(body: &str) -> VendorError {
    let mut message = body.to_string();
    let mut code = String::new();
    let mut resets_at = None;
    match serde_json::from_str::<Value>(body) {
        Ok(parsed) => {
            message = find_message(&parsed).unwrap_or_default();
            if let Some(Value::Object(e)) = parsed.get("error").filter(|_| parsed.is_object()) {
                if let Some(Value::String(c)) = e.get("code") {
                    code = c.clone();
                }
                if let Some(Value::String(r)) = e.get("resets_at") {
                    resets_at = readable_time(r);
                }
            }
        }
        // Not JSON: an HTML error page or plain text. Only keep short plain text.
        Err(_) => {
            if crate::js_re!(r"(?i)<html|<!doctype").is_match(body) {
                message.clear();
            }
        }
    }
    let line = js::replace_all(&js::re(r"\s+"), &message, " ");
    let line = js::trim(&line);
    let message = if js::len16(line) > 240 { format!("{}…", js::slice16(line, 0, 239)) } else { line.to_string() };
    VendorError { message, code, resets_at }
}

fn readable_time(iso: &str) -> Option<String> {
    let ms = js::parse_iso(iso)?;
    let (offset, zone) = local_zone(ms);
    Some(format!("on {}", js::en_gb_short(ms, offset, &zone)))
}

/// The local UTC offset (minutes) at an instant, and its short name as en-GB writes it: "GMT", "BST",
/// "CEST", "UTC", or "GMT-7" where English has no common abbreviation.
pub fn local_zone(ms: i64) -> (i64, String) {
    let secs = (ms.div_euclid(1000)) as libc::time_t;
    // SAFETY: localtime_r only writes into the zeroed tm we own.
    let mut tm: libc::tm = unsafe { std::mem::zeroed() };
    let ok = unsafe { !libc::localtime_r(&secs, &mut tm).is_null() };
    if !ok {
        return (0, "UTC".into());
    }
    let offset = tm.tm_gmtoff as i64 / 60;
    let abbr = if tm.tm_zone.is_null() {
        String::new()
    } else {
        // SAFETY: tm_zone points at a NUL-terminated string owned by libc's zone data.
        unsafe { std::ffi::CStr::from_ptr(tm.tm_zone) }.to_string_lossy().into_owned()
    };
    const COMMON: [&str; 10] = ["UTC", "GMT", "BST", "WET", "WEST", "CET", "CEST", "EET", "EEST", "IST"];
    let name = if COMMON.contains(&abbr.as_str()) {
        abbr
    } else if offset == 0 {
        "GMT".into()
    } else {
        let sign = if offset < 0 { '-' } else { '+' };
        let (h, m) = (offset.abs() / 60, offset.abs() % 60);
        if m == 0 { format!("GMT{sign}{h}") } else { format!("GMT{sign}{h}:{m:02}") }
    };
    (offset, name)
}

fn find_message(value: &Value) -> Option<String> {
    match value {
        Value::String(s) => Some(s.clone()),
        Value::Array(list) => list.first().and_then(find_message),
        Value::Object(record) => {
            if let Some(Value::String(m)) = record.get("message") {
                return Some(m.clone());
            }
            if let Some(error) = record.get("error") {
                return find_message(error);
            }
            match record.get("detail") {
                Some(Value::String(d)) => Some(d.clone()),
                _ => None,
            }
        }
        _ => None,
    }
}

/// Milliseconds to wait before the retry, or None when the server asks for longer than we'll wait.
fn retry_delay(header: Option<&str>, attempt: u32) -> Option<f64> {
    if let Some(seconds) = header.and_then(js_number).filter(|s| s.is_finite() && *s >= 0.0) {
        return (seconds * 1000.0 <= MAX_RETRY_WAIT_MS).then_some(seconds * 1000.0);
    }
    Some((500.0 * 2f64.powi(attempt as i32) + jitter() * 250.0).min(MAX_RETRY_WAIT_MS))
}

/// `Number(s)` for the decimal forms a header carries ("" is 0).
fn js_number(s: &str) -> Option<f64> {
    let t = js::trim(s);
    if t.is_empty() {
        return Some(0.0);
    }
    if !t.bytes().all(|b| b.is_ascii_digit() || matches!(b, b'.' | b'+' | b'-' | b'e' | b'E')) {
        return None;
    }
    t.parse().ok()
}

/// A number in [0, 1) that differs between calls, enough to spread retries.
fn jitter() -> f64 {
    let nanos = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.subsec_nanos());
    f64::from(nanos % 1000) / 1000.0
}

/// "http://localhost:8080" → "http://localhost:8080/v1"; URLs with a path are left alone.
pub fn api_base(url: &str, version_path: &str) -> String {
    let trimmed = url.trim_end_matches('/');
    match Url::parse(trimmed) {
        Some(parsed) if parsed.path.split(['?']).next() == Some("/") => format!("{trimmed}{version_path}"),
        _ => trimmed.to_string(),
    }
}

/// `new URL(url).host`, or the URL itself when it doesn't parse.
pub fn host_of(url: &str) -> String {
    Url::parse(url).map_or_else(|| url.to_string(), |u| u.host_header())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn vendor_errors_keep_one_short_line() {
        let v = vendor_error(r#"{"error":{"message":"Bad\n  key","code":"invalid_api_key"}}"#);
        assert_eq!((v.message.as_str(), v.code.as_str()), ("Bad key", "invalid_api_key"));
        assert_eq!(vendor_error("<!DOCTYPE html><p>x</p>").message, "");
        assert_eq!(vendor_error("plain").message, "plain");
        assert_eq!(vendor_error(r#"[{"detail":"d"}]"#).message, "d");
        let long = "x".repeat(300);
        assert_eq!(js::len16(&vendor_error(&long).message), 240);
        let reset = vendor_error(r#"{"error":{"message":"m","resets_at":"2026-12-21T00:00:00Z"}}"#);
        assert!(reset.resets_at.unwrap().starts_with("on "));
    }

    #[test]
    fn api_base_adds_the_version_path_only_to_bare_hosts() {
        assert_eq!(api_base("http://localhost:8080/", "/v1"), "http://localhost:8080/v1");
        assert_eq!(api_base("http://localhost:8080/api/v1", "/v1"), "http://localhost:8080/api/v1");
        assert_eq!(api_base("not a url", "/v1"), "not a url");
    }

    #[test]
    fn retry_after() {
        assert_eq!(retry_delay(Some("0"), 0), Some(0.0));
        assert_eq!(retry_delay(Some("3600"), 0), None);
        let backoff = retry_delay(None, 0).unwrap();
        assert!((500.0..750.0).contains(&backoff));
    }
}
