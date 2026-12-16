//! Opt-in, experimental: Claude's plan meters from `GET https://api.anthropic.com/api/oauth/usage`.
//!
//! The endpoint is undocumented. CodexBar (MIT) and other menu-bar trackers use it with Claude
//! Code's own sign-in, which is what this does: it reads Claude Code's stored OAuth credential
//! (`<claude dir>/.credentials.json`, or on macOS Claude Code's own Keychain item
//! "Claude Code-credentials" through `/usr/bin/security`), read-only. It never refreshes or
//! rewrites the credential, never touches browser cookies or any other secret, and sends the token
//! only to api.anthropic.com. Every failure is soft: the provider reports `error` with a next step.

use serde::Deserialize;

use crate::config::Config;
use crate::limits::{LimitSource, Reading, Window};

/// Minimum time between successful checks; the endpoint rate-limits aggressive pollers.
pub(crate) const MIN_INTERVAL_MS: i64 = 5 * 60 * 1000;
/// Wait after an error before trying again (or the server's `Retry-After`, if longer).
pub(crate) const ERROR_BACKOFF_MS: i64 = 15 * 60 * 1000;

#[derive(Default)]
pub(crate) struct OauthState {
    pub(crate) last: Option<Reading>,
    pub(crate) error: Option<String>,
    next_attempt_at: i64,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct CredentialFile {
    claude_ai_oauth: Option<Credential>,
}

#[derive(Deserialize, Clone)]
#[serde(rename_all = "camelCase")]
pub(crate) struct Credential {
    access_token: String,
    /// Unix milliseconds.
    #[serde(default)]
    expires_at: Option<i64>,
    #[serde(default)]
    subscription_type: Option<String>,
    #[serde(default)]
    scopes: Option<Vec<String>>,
}

pub(crate) fn parse_credential(bytes: &[u8]) -> Option<Credential> {
    serde_json::from_slice::<CredentialFile>(bytes)
        .ok()?
        .claude_ai_oauth
        .filter(|c| !c.access_token.is_empty())
}

fn read_credential(config: &Config) -> Result<Credential, String> {
    for dir in &config.claude_dirs {
        if let Ok(bytes) = std::fs::read(dir.join(".credentials.json"))
            && let Some(credential) = parse_credential(&bytes)
        {
            return Ok(credential);
        }
    }
    #[cfg(target_os = "macos")]
    {
        let output = std::process::Command::new("/usr/bin/security")
            .args(["find-generic-password", "-s", "Claude Code-credentials", "-w"])
            .output();
        if let Ok(output) = output
            && output.status.success()
            && let Some(credential) = parse_credential(output.stdout.trim_ascii())
        {
            return Ok(credential);
        }
    }
    Err(
        "Claude Code isn't signed in to a Claude plan on this Mac. Run claude and sign in, then try again."
            .into(),
    )
}

#[derive(Deserialize)]
struct UsageWindow {
    #[serde(default)]
    utilization: Option<f64>,
    #[serde(default)]
    resets_at: Option<String>,
}

#[derive(Deserialize)]
struct UsageResponse {
    #[serde(default)]
    five_hour: Option<UsageWindow>,
    #[serde(default)]
    seven_day: Option<UsageWindow>,
    #[serde(default)]
    seven_day_opus: Option<UsageWindow>,
    #[serde(default)]
    seven_day_sonnet: Option<UsageWindow>,
}

/// Maps the endpoint's JSON to a reading.
pub(crate) fn parse_usage(body: &[u8], plan: Option<String>, now: i64) -> Option<Reading> {
    let value: serde_json::Value = serde_json::from_slice(body).ok()?;
    if !value.is_object() {
        return None;
    }
    let response = UsageResponse::deserialize(value).ok()?;
    let window = |id: &str, label: &str, minutes: i64, w: Option<UsageWindow>| {
        let w = w?;
        Some(Window {
            id: id.into(),
            label: label.into(),
            used_percent: w.utilization.filter(|u| u.is_finite())?,
            window_minutes: Some(minutes),
            resets_at: w.resets_at.as_deref().and_then(crate::sources::parse_ts),
        })
    };
    let windows: Vec<Window> = [
        window("five-hour", "5-hour", 300, response.five_hour),
        window("weekly", "Weekly", 10_080, response.seven_day),
        window("weekly-opus", "Weekly (Opus)", 10_080, response.seven_day_opus),
        window(
            "weekly-sonnet",
            "Weekly (Sonnet)",
            10_080,
            response.seven_day_sonnet,
        ),
    ]
    .into_iter()
    .flatten()
    .collect();
    Some(Reading {
        source: LimitSource::ClaudeOauth,
        observed_at: now,
        plan,
        windows,
    })
}

/// Refreshes the reading if it is due. Blocks for at most ~10 s, at most once per five minutes.
pub(crate) fn poll(state: &mut OauthState, config: &Config, now: i64) {
    if now < state.next_attempt_at {
        return;
    }
    match fetch(config, now) {
        Ok(reading) => {
            state.last = Some(reading);
            state.error = None;
            state.next_attempt_at = now + MIN_INTERVAL_MS;
        }
        Err((message, retry_after_ms)) => {
            state.error = Some(message);
            state.next_attempt_at = now + retry_after_ms.unwrap_or(0).max(ERROR_BACKOFF_MS);
        }
    }
}

fn fetch(config: &Config, now: i64) -> Result<Reading, (String, Option<i64>)> {
    let credential = read_credential(config).map_err(|m| (m, None))?;
    if credential.expires_at.is_some_and(|at| at <= now) {
        return Err((
            "Claude Code's sign-in has expired. Open Claude Code once so it renews, then try again.".into(),
            None,
        ));
    }
    if let Some(scopes) = &credential.scopes
        && !scopes.iter().any(|s| s == "user:profile")
    {
        return Err((
            "Claude Code's sign-in doesn't allow reading plan usage. Run claude, use /login, then try again."
                .into(),
            None,
        ));
    }
    let bearer = format!("Bearer {}", credential.access_token);
    let response = crate::http::get(
        "api.anthropic.com",
        "/api/oauth/usage",
        &[
            ("Authorization", bearer.as_str()),
            ("anthropic-beta", "oauth-2025-04-20"),
            ("Accept", "application/json"),
            ("User-Agent", concat!("sotto-usage/", env!("CARGO_PKG_VERSION"))),
        ],
    )
    .map_err(|_| {
        (
            "Couldn't reach api.anthropic.com to check Claude's limits. Sotto will try again later."
                .to_string(),
            None,
        )
    })?;
    match response.status {
        200 => parse_usage(&response.body, credential.subscription_type, now).ok_or_else(|| {
            (
                "Anthropic's usage answer changed shape, so Claude's limits can't be read right now.".into(),
                None,
            )
        }),
        401 | 403 => Err((
            "Anthropic rejected Claude Code's sign-in for the usage check. Run claude and sign in again."
                .into(),
            None,
        )),
        429 => Err((
            "Anthropic is limiting how often usage can be checked. Sotto will try again later.".into(),
            response.retry_after.map(|s| s * 1000),
        )),
        status => Err((
            format!("Anthropic's usage check answered HTTP {status}. Sotto will try again later."),
            None,
        )),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_claude_codes_credential_file_shape() {
        let json = br#"{"claudeAiOauth":{"accessToken":"tok","refreshToken":"r","expiresAt":1,"scopes":["user:inference","user:profile"],"subscriptionType":"max"}}"#;
        let credential = parse_credential(json).unwrap();
        assert_eq!(credential.access_token, "tok");
        assert_eq!(credential.subscription_type.as_deref(), Some("max"));
        assert!(parse_credential(br#"{"claudeAiOauth":{"accessToken":""}}"#).is_none());
        assert!(parse_credential(b"not json").is_none());
    }

    #[test]
    fn maps_usage_windows() {
        let body = br#"{"five_hour":{"utilization":42.0,"resets_at":"2026-12-16T15:00:00.000000+00:00"},
            "seven_day":{"utilization":12.5,"resets_at":"2026-12-20T09:00:00Z"},
            "seven_day_opus":null,"extra_usage":{"is_enabled":false}}"#;
        let reading = parse_usage(body, Some("max".into()), 1_000).unwrap();
        assert_eq!(reading.source, LimitSource::ClaudeOauth);
        assert_eq!(reading.windows.len(), 2);
        assert_eq!(reading.windows[0].id, "five-hour");
        assert_eq!(reading.windows[0].used_percent, 42.0);
        assert_eq!(
            reading.windows[0].resets_at,
            crate::sources::parse_ts("2026-12-16T15:00:00Z")
        );
        assert!(parse_usage(b"[]", None, 0).is_none());
    }
}
