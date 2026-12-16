//! `usage.limits`: subscription plan meters plus local five-hour block estimates.
//!
//! Plan windows are shared by an account's CLI, desktop and web use (claude.ai, chatgpt.com in any
//! browser), so a meter read here covers browser tabs too. Sources, best first:
//! - Codex: the newest `rate_limits` in any rollout (written by Codex itself, local, no network).
//! - Claude: Claude Code's documented status-line payload (`rate_limits.five_hour` / `seven_day`),
//!   captured by [`capture_statusline`] when the user routes their status line through Sotto; and,
//!   opt-in only, Anthropic's undocumented OAuth usage endpoint (see `oauth.rs`).

use std::fs;
use std::io;
use std::path::Path;

use serde::{Deserialize, Serialize};

use crate::blocks::Block;
use crate::record::Agent;
use crate::sources::codex::{LimitsSeen, RateWindow};
use crate::util::rfc3339;

/// A reading older than this is reported as `stale`: the agent hasn't run since, so use in other
/// apps or the browser may not be reflected.
pub(crate) const STALE_AFTER_MS: i64 = 30 * 60 * 1000;
pub(crate) const STATUSLINE_FILE: &str = "claude-statusline.json";

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "kebab-case")]
pub enum LimitStatus {
    /// Meters are fresh.
    Available,
    /// Meters are the last reading, older than 30 minutes.
    Stale,
    /// No reading exists; `reason` and `message` say why and what to do.
    Unavailable,
    /// The opt-in source failed; `message` says why. Older meters may still be present.
    Error,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "kebab-case")]
pub enum LimitSource {
    CodexLog,
    ClaudeStatusline,
    ClaudeOauth,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct MeterProjection {
    /// Percent used by the reset if use continues at the window's average pace so far.
    pub percent_at_reset: f64,
    /// When that pace reaches 100%, if before the reset.
    pub full_at: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Meter {
    /// `five-hour`, `weekly`, `weekly-opus`, `weekly-sonnet`, `spend`, or `window-<minutes>`.
    pub id: String,
    /// Sentence-case label for the UI: "5-hour", "Weekly", "Weekly (Opus)".
    pub label: String,
    /// 0–100; can exceed 100 when a plan allows overage.
    pub used_percent: f64,
    pub window_minutes: Option<i64>,
    pub resets_at: Option<String>,
    /// The window has reset since the reading; `usedPercent` is then 0.
    pub reset_since_observed: bool,
    pub projection: Option<MeterProjection>,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ProviderLimits {
    pub agent: Agent,
    pub status: LimitStatus,
    pub source: Option<LimitSource>,
    /// Plan name when the source reports it (`plus`, `pro`, `max`, ...).
    pub plan: Option<String>,
    pub observed_at: Option<String>,
    /// Machine-readable reason when unavailable or failed: `no-codex-sessions`,
    /// `no-limits-recorded`, `statusline-not-captured`, `oauth-error`.
    pub reason: Option<&'static str>,
    /// One plain sentence with the next step, for the UI.
    pub message: Option<String>,
    pub meters: Vec<Meter>,
    /// Local estimate from this agent's logs (ccusage's five-hour blocks).
    pub block: Option<Block>,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Limits {
    pub providers: Vec<ProviderLimits>,
    pub generated_at: String,
    pub generation: u64,
}

/// A plan window reading in one shape, from any source.
#[derive(Clone, Debug, PartialEq)]
pub(crate) struct Window {
    pub(crate) id: String,
    pub(crate) label: String,
    pub(crate) used_percent: f64,
    pub(crate) window_minutes: Option<i64>,
    /// Unix milliseconds.
    pub(crate) resets_at: Option<i64>,
}

#[derive(Clone, Debug, PartialEq)]
pub(crate) struct Reading {
    pub(crate) source: LimitSource,
    /// Unix milliseconds.
    pub(crate) observed_at: i64,
    pub(crate) plan: Option<String>,
    pub(crate) windows: Vec<Window>,
}

pub(crate) fn meter(window: &Window, observed_at: i64, now: i64) -> Meter {
    let reset = window.resets_at.is_some_and(|at| at <= now);
    let projection = match (window.window_minutes, window.resets_at) {
        (Some(minutes), Some(resets)) if !reset && minutes > 0 && window.used_percent > 0.0 => {
            let start = resets - minutes * 60_000;
            let elapsed = observed_at - start;
            (elapsed >= 60_000).then(|| {
                let per_ms = window.used_percent / elapsed as f64;
                let full = start + (100.0 / per_ms) as i64;
                MeterProjection {
                    percent_at_reset: (per_ms * (minutes * 60_000) as f64 * 10.0).round() / 10.0,
                    full_at: if window.used_percent >= 100.0 {
                        Some(rfc3339(observed_at))
                    } else {
                        (full < resets).then(|| rfc3339(full))
                    },
                }
            })
        }
        _ => None,
    };
    Meter {
        id: window.id.clone(),
        label: window.label.clone(),
        used_percent: if reset { 0.0 } else { window.used_percent },
        window_minutes: window.window_minutes,
        resets_at: window.resets_at.filter(|_| !reset).map(rfc3339),
        reset_since_observed: reset,
        projection,
    }
}

pub(crate) fn window_label(minutes: Option<i64>) -> (String, String) {
    match minutes {
        Some(300) => ("five-hour".into(), "5-hour".into()),
        Some(10_080) => ("weekly".into(), "Weekly".into()),
        Some(1_440) => ("daily".into(), "Daily".into()),
        Some(m) if m % 1_440 == 0 => (format!("window-{m}"), format!("{}-day", m / 1_440)),
        Some(m) if m % 60 == 0 => (format!("window-{m}"), format!("{}-hour", m / 60)),
        Some(m) => (format!("window-{m}"), format!("{m}-minute")),
        None => ("window".into(), "Plan window".into()),
    }
}

fn codex_window(window: &RateWindow, observed_at: i64) -> Window {
    let (id, label) = window_label(window.window_minutes);
    let resets_at = window
        .resets_at
        .map(|s| s * 1000)
        .or_else(|| window.resets_in_seconds.map(|s| observed_at + s * 1000));
    Window {
        id,
        label,
        used_percent: window.used_percent,
        window_minutes: window.window_minutes,
        resets_at,
    }
}

pub(crate) fn codex_reading(seen: &LimitsSeen) -> Reading {
    let windows = [seen.limits.primary.as_ref(), seen.limits.secondary.as_ref()]
        .into_iter()
        .flatten()
        .map(|w| codex_window(w, seen.ts))
        .collect();
    Reading {
        source: LimitSource::CodexLog,
        observed_at: seen.ts,
        plan: seen.limits.plan_type.clone(),
        windows,
    }
}

// --- Claude status line capture -------------------------------------------------------------

#[derive(Deserialize, Serialize, Clone, Copy, Debug, Default, PartialEq)]
struct StatuslineWindow {
    #[serde(default)]
    used_percentage: Option<f64>,
    /// Unix seconds.
    #[serde(default)]
    resets_at: Option<i64>,
}

#[derive(Deserialize, Serialize, Clone, Debug, Default, PartialEq)]
struct StatuslineLimits {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    five_hour: Option<StatuslineWindow>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    seven_day: Option<StatuslineWindow>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    spend_limit: Option<StatuslineWindow>,
}

#[derive(Deserialize)]
struct StatuslinePayload {
    #[serde(default)]
    rate_limits: Option<StatuslineLimits>,
}

/// What `capture_statusline` stores: only the limit numbers, never the session, path or model.
#[derive(Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
struct StatuslineCapture {
    captured_at_ms: i64,
    rate_limits: StatuslineLimits,
}

/// Guards Claude Code's known slip where `used_percentage` carries the reset epoch: values over
/// 101 are dropped, 100–101 clamp to 100 (from Claude-Code-Usage-Monitor, MIT).
fn clean_percent(value: Option<f64>) -> Option<f64> {
    let value = value.filter(|v| v.is_finite() && *v >= 0.0)?;
    if value > 101.0 {
        None
    } else {
        Some(value.min(100.0))
    }
}

/// Saves the plan-limit part of a Claude Code status-line payload (the JSON Claude Code pipes to
/// the status-line command) into `<state_dir>/claude-statusline.json`. Returns `Ok(false)` when the
/// payload has no `rate_limits` (API-key users, or before the session's first response), leaving
/// the previous capture in place. Writes atomically.
pub fn capture_statusline(payload: &[u8], state_dir: &Path, now_ms: i64) -> io::Result<bool> {
    let Ok(parsed) = serde_json::from_slice::<StatuslinePayload>(payload) else {
        return Ok(false);
    };
    let Some(limits) = parsed.rate_limits else {
        return Ok(false);
    };
    let clean = |w: Option<StatuslineWindow>| {
        w.and_then(|w| {
            Some(StatuslineWindow {
                used_percentage: Some(clean_percent(w.used_percentage)?),
                resets_at: w.resets_at,
            })
        })
    };
    let rate_limits = StatuslineLimits {
        five_hour: clean(limits.five_hour),
        seven_day: clean(limits.seven_day),
        spend_limit: limits
            .spend_limit
            .filter(|w| w.used_percentage.is_some_and(f64::is_finite)),
    };
    if rate_limits == StatuslineLimits::default() {
        return Ok(false);
    }
    let capture = StatuslineCapture {
        captured_at_ms: now_ms,
        rate_limits,
    };
    fs::create_dir_all(state_dir)?;
    let path = state_dir.join(STATUSLINE_FILE);
    let temp = state_dir.join(format!("{STATUSLINE_FILE}.{}.tmp", std::process::id()));
    fs::write(&temp, serde_json::to_vec(&capture).map_err(io::Error::other)?)?;
    fs::rename(&temp, &path)?;
    Ok(true)
}

pub(crate) fn statusline_reading(state_dir: &Path) -> Option<Reading> {
    let bytes = fs::read(state_dir.join(STATUSLINE_FILE)).ok()?;
    let capture: StatuslineCapture = serde_json::from_slice(&bytes).ok()?;
    let window = |id: &str, label: &str, minutes: Option<i64>, w: Option<StatuslineWindow>| {
        let w = w?;
        Some(Window {
            id: id.to_string(),
            label: label.to_string(),
            used_percent: w.used_percentage?,
            window_minutes: minutes,
            resets_at: w.resets_at.map(|s| s * 1000),
        })
    };
    let limits = capture.rate_limits;
    let windows: Vec<Window> = [
        window("five-hour", "5-hour", Some(300), limits.five_hour),
        window("weekly", "Weekly", Some(10_080), limits.seven_day),
        window("spend", "Spend limit", None, limits.spend_limit),
    ]
    .into_iter()
    .flatten()
    .collect();
    (!windows.is_empty()).then_some(Reading {
        source: LimitSource::ClaudeStatusline,
        observed_at: capture.captured_at_ms,
        plan: None,
        windows,
    })
}

/// Builds one provider's entry from its best reading.
pub(crate) fn provider(
    agent: Agent,
    reading: Option<&Reading>,
    unavailable: (&'static str, String),
    now: i64,
    block: Option<Block>,
) -> ProviderLimits {
    match reading {
        Some(reading) => ProviderLimits {
            agent,
            status: if now - reading.observed_at > STALE_AFTER_MS {
                LimitStatus::Stale
            } else {
                LimitStatus::Available
            },
            source: Some(reading.source),
            plan: reading.plan.clone(),
            observed_at: Some(rfc3339(reading.observed_at)),
            reason: None,
            message: None,
            meters: reading
                .windows
                .iter()
                .map(|w| meter(w, reading.observed_at, now))
                .collect(),
            block,
        },
        None => ProviderLimits {
            agent,
            status: LimitStatus::Unavailable,
            source: None,
            plan: None,
            observed_at: None,
            reason: Some(unavailable.0),
            message: Some(unavailable.1),
            meters: Vec::new(),
            block,
        },
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::sources::codex::RateLimits;

    #[test]
    fn older_codex_countdowns_become_reset_times() {
        let seen = LimitsSeen {
            ts: 1_000_000,
            limits: RateLimits {
                limit_id: None,
                limit_name: None,
                primary: Some(RateWindow {
                    used_percent: 100.0,
                    window_minutes: Some(300),
                    resets_at: None,
                    resets_in_seconds: Some(60),
                }),
                secondary: None,
                plan_type: None,
            },
        };
        let reading = codex_reading(&seen);
        assert_eq!(reading.windows[0].resets_at, Some(1_060_000));
        let full = meter(&reading.windows[0], seen.ts, seen.ts);
        assert_eq!(full.projection.unwrap().full_at, Some(rfc3339(seen.ts)));
    }

    #[test]
    fn labels_windows_by_length() {
        assert_eq!(window_label(Some(300)).1, "5-hour");
        assert_eq!(window_label(Some(10_080)).1, "Weekly");
        assert_eq!(window_label(Some(4_320)).1, "3-day");
        assert_eq!(window_label(Some(90)).1, "90-minute");
    }
}
