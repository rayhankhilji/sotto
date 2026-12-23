//! Sotto Cloud's own account routes: mint a free per-device key, and read the account it belongs to.
//! Chat and speech go through create_llm / transcribe like any provider.

use super::http::{Body, HttpOptions, api_base, request_json};
use super::llm::missing_base_url;
use crate::cancel::Cancel;
use crate::contracts::ProviderKind;
use crate::error::{Error, ProviderError, ProviderErrorKind as Kind};
use serde_json::{Map, Value, json};
use std::time::Duration;

pub struct CloudOptions<'a> {
    /// Sotto Cloud's base URL (SOTTO_CLOUD_URL or endpoints["sotto-cloud"]).
    pub base_url: Option<&'a str>,
    pub cancel: Option<&'a Cancel>,
    pub timeout: Option<Duration>,
}

/// The server's rule: 16–128 characters of [A-Za-z0-9_-].
pub fn is_device_id(id: &str) -> bool {
    (16..=128).contains(&id.len()) && id.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
}

fn error(kind: Kind, message: &str, hint: &str) -> Error {
    Error::Provider(ProviderError {
        kind,
        provider: Some(ProviderKind::SottoCloud),
        message: message.into(),
        hint: hint.into(),
        status: None,
    })
}

/// POST /v1/license/trial {deviceId} → a free `sk-sotto-…` key and its account. The same device again gets
/// a fresh key on the same account (the old one is revoked, the quota kept).
pub fn cloud_trial(device_id: &str, options: &CloudOptions) -> Result<(String, Value), Error> {
    if !is_device_id(device_id) {
        return Err(error(
            Kind::Config,
            "This device's id isn't one Sotto Cloud accepts.",
            "Use 16–128 letters, digits, '-' or '_' (a UUID works).",
        ));
    }
    let body = json!({ "deviceId": device_id }).to_string();
    let json =
        request_json(&format!("{}/license/trial", base(options)?), "POST", Some(Body::Json(body)), &http(options))?;
    let api_key = json.get("apiKey").and_then(Value::as_str).filter(|k| !k.is_empty() && json.is_object());
    let account = json.get("account").and_then(parse_account);
    match (api_key, account) {
        (Some(key), Some(account)) => Ok((key.to_string(), account)),
        _ => Err(malformed()),
    }
}

/// GET /v1/account with the device's key: plan, usage this week, subscription and devices.
pub fn cloud_account(api_key: Option<&str>, options: &CloudOptions) -> Result<Value, Error> {
    let url = format!("{}/account", base(options)?);
    let Some(api_key) = api_key.filter(|k| !k.is_empty()) else {
        return Err(error(
            Kind::Auth,
            "No Sotto Cloud key is set.",
            "Get a free one with: sotto cloud trial (then set SOTTO_CLOUD_KEY).",
        ));
    };
    let mut http = http(options);
    http.headers.push(("authorization".into(), format!("Bearer {api_key}")));
    let json = request_json(&url, "GET", None, &http)?;
    parse_account(&json).ok_or_else(malformed)
}

fn base(options: &CloudOptions) -> Result<String, Error> {
    let url = options.base_url.filter(|u| !u.is_empty()).ok_or_else(|| missing_base_url(ProviderKind::SottoCloud))?;
    Ok(api_base(url, "/v1"))
}

fn http<'a>(options: &CloudOptions<'a>) -> HttpOptions<'a> {
    let mut http = HttpOptions::new(ProviderKind::SottoCloud, "Sotto Cloud");
    http.timeout = options.timeout.unwrap_or(Duration::from_secs(15));
    http.cancel = options.cancel;
    http
}

fn malformed() -> Error {
    error(
        Kind::BadOutput,
        "Sotto Cloud sent an account reply Sotto doesn't understand.",
        "Check SOTTO_CLOUD_URL points at a Sotto Cloud deployment, and update Sotto.",
    )
}

fn parse_usage(value: Option<&Value>) -> Option<Value> {
    let u = value?.as_object()?;
    let used = u.get("used").filter(|v| v.is_number())?;
    let limit = match u.get("limit") {
        Some(Value::Null) => Value::Null,
        Some(n @ Value::Number(_)) => n.clone(),
        _ => return None,
    };
    Some(json!({ "used": used, "limit": limit }))
}

/// The account in the shape the app reads, or None when the reply isn't one.
pub fn parse_account(value: &Value) -> Option<Value> {
    let a = value.as_object()?;
    let usage = a.get("usage")?.as_object()?;
    let plan = a.get("plan").and_then(Value::as_str).filter(|p| *p == "free" || *p == "pro")?;
    let compiles = parse_usage(usage.get("compiles"))?;
    let transcriptions = parse_usage(usage.get("transcriptions"))?;
    let resets_at = usage.get("resetsAt").and_then(Value::as_str)?;
    let raw_devices = a.get("devices")?.as_array()?;
    let device_limit = a.get("deviceLimit").filter(|v| v.is_number())?;
    let mut devices = Vec::new();
    for raw in raw_devices {
        let d = raw.as_object()?;
        let id = d.get("id").and_then(Value::as_str)?;
        let text = |key: &str| d.get(key).and_then(Value::as_str).unwrap_or("").to_string();
        devices.push(json!({
            "id": id,
            "createdAt": text("createdAt"),
            "lastUsedAt": text("lastUsedAt"),
            "current": d.get("current") == Some(&Value::Bool(true)),
        }));
    }
    let subscription = match a.get("subscription").and_then(Value::as_object) {
        Some(sub) if sub.get("status").is_some_and(Value::is_string) => json!({
            "status": sub["status"],
            "currentPeriodEnd": sub.get("currentPeriodEnd").filter(|v| v.is_string()).cloned().unwrap_or(Value::Null),
        }),
        _ => Value::Null,
    };
    let mut usage_out = Map::new();
    usage_out.insert("compiles".into(), compiles);
    usage_out.insert("transcriptions".into(), transcriptions);
    usage_out.insert("resetsAt".into(), json!(resets_at));
    if let Some(fair) = usage.get("fairUsePerDay").filter(|v| v.is_number()) {
        usage_out.insert("fairUsePerDay".into(), fair.clone());
    }
    Some(json!({
        "plan": plan,
        "usage": usage_out,
        "subscription": subscription,
        "devices": devices,
        "deviceLimit": device_limit,
    }))
}
