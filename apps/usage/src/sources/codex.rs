//! Codex rollouts: `<CODEX_HOME>/{sessions,archived_sessions}/**/rollout-*.jsonl[.zst]`.
//!
//! Ported from ccusage's Codex adapter (MIT). `event_msg` / `token_count` events carry
//! `info.total_token_usage` (cumulative for the session) and `info.last_token_usage` (the last
//! request). A snapshot whose cumulative total did not advance is a repeat and is skipped; otherwise
//! the request is `last_token_usage`, or the difference between consecutive totals when `last` is
//! missing. The model comes from the latest `turn_context`, the service tier from
//! `thread_settings_applied`, the project from `session_meta.cwd`.
//!
//! Forked sessions copy their parent's lines, timestamps included, so each request is keyed by its
//! timestamp and cumulative totals and counted once across files.
//!
//! The same events carry `rate_limits` (field names from openai/codex's protocol, Apache-2.0): the
//! plan's 5-hour (primary) and weekly (secondary) windows, shared with ChatGPT and the Codex apps.

use std::borrow::Cow;

use memchr::memmem;
use serde::Deserialize;

use crate::pricing::Tier;
use crate::record::{Dedupe, Event, hash_of};
use crate::sources::parse_ts;
use crate::tokens::Tokens;

#[derive(Default, Debug, Clone)]
pub(crate) struct FileState {
    previous_totals: Option<RawUsage>,
    model: Option<String>,
    tier: Tier,
    cwd: Option<String>,
}

#[derive(Deserialize, Default, Debug, Clone, Copy, PartialEq, Eq)]
#[serde(default)]
pub(crate) struct RawUsage {
    input_tokens: u64,
    cached_input_tokens: u64,
    #[serde(alias = "cache_creation_input_tokens")]
    cache_write_input_tokens: u64,
    output_tokens: u64,
    reasoning_output_tokens: u64,
    total_tokens: u64,
}

impl RawUsage {
    fn minus(&self, previous: Option<&RawUsage>) -> RawUsage {
        let p = previous.copied().unwrap_or_default();
        RawUsage {
            input_tokens: self.input_tokens.saturating_sub(p.input_tokens),
            cached_input_tokens: self.cached_input_tokens.saturating_sub(p.cached_input_tokens),
            cache_write_input_tokens: self
                .cache_write_input_tokens
                .saturating_sub(p.cache_write_input_tokens),
            output_tokens: self.output_tokens.saturating_sub(p.output_tokens),
            reasoning_output_tokens: self
                .reasoning_output_tokens
                .saturating_sub(p.reasoning_output_tokens),
            total_tokens: self.total_tokens.saturating_sub(p.total_tokens),
        }
    }

    /// OpenAI's input includes cached and cache-write tokens; ours does not.
    fn tokens(&self) -> Tokens {
        let cache_read = self.cached_input_tokens.min(self.input_tokens);
        let cache_write = self.cache_write_input_tokens.min(self.input_tokens - cache_read);
        Tokens {
            input: self.input_tokens - cache_read - cache_write,
            output: self.output_tokens,
            cache_write,
            cache_write_1h: 0,
            cache_read,
            reasoning: self.reasoning_output_tokens.min(self.output_tokens),
        }
    }
}

#[derive(Deserialize)]
struct Line<'a> {
    #[serde(borrow, default)]
    timestamp: Option<Cow<'a, str>>,
    #[serde(rename = "type", borrow, default)]
    kind: Option<Cow<'a, str>>,
    #[serde(borrow, default)]
    payload: Option<Payload<'a>>,
}

#[derive(Deserialize)]
struct Payload<'a> {
    #[serde(rename = "type", borrow, default)]
    kind: Option<Cow<'a, str>>,
    #[serde(borrow, default)]
    model: Option<Cow<'a, str>>,
    #[serde(borrow, default)]
    cwd: Option<Cow<'a, str>>,
    #[serde(default)]
    info: Option<Info>,
    #[serde(default)]
    rate_limits: Option<RateLimits>,
    #[serde(borrow, default)]
    thread_settings: Option<ThreadSettings<'a>>,
}

#[derive(Deserialize)]
struct Info {
    #[serde(default)]
    total_token_usage: Option<RawUsage>,
    #[serde(default)]
    last_token_usage: Option<RawUsage>,
}

#[derive(Deserialize)]
struct ThreadSettings<'a> {
    #[serde(borrow, default)]
    service_tier: Option<Cow<'a, str>>,
}

#[derive(Deserialize, Debug, Clone, PartialEq)]
pub(crate) struct RateLimits {
    #[serde(default)]
    pub(crate) limit_id: Option<String>,
    #[serde(default)]
    pub(crate) limit_name: Option<String>,
    #[serde(default)]
    pub(crate) primary: Option<RateWindow>,
    #[serde(default)]
    pub(crate) secondary: Option<RateWindow>,
    #[serde(default)]
    pub(crate) plan_type: Option<String>,
}

#[derive(Deserialize, Debug, Clone, Copy, PartialEq)]
pub(crate) struct RateWindow {
    pub(crate) used_percent: f64,
    #[serde(default)]
    pub(crate) window_minutes: Option<i64>,
    /// Unix seconds.
    #[serde(default)]
    pub(crate) resets_at: Option<i64>,
    /// Older Codex versions wrote a countdown instead of a reset time.
    #[serde(default)]
    pub(crate) resets_in_seconds: Option<i64>,
}

/// A plan-limit reading from a rollout.
#[derive(Debug, Clone, PartialEq)]
pub(crate) struct LimitsSeen {
    /// Unix milliseconds of the event that carried it.
    pub(crate) ts: i64,
    pub(crate) limits: RateLimits,
}

pub(crate) enum Parsed {
    Usage(Event, Option<LimitsSeen>),
    Limits(LimitsSeen),
    Skip,
    Malformed,
}

const MARKERS: [&[u8]; 4] = [
    b"token_count",
    b"turn_context",
    b"session_meta",
    b"thread_settings_applied",
];

pub(crate) fn parse_line(state: &mut FileState, line: &[u8]) -> Parsed {
    if !MARKERS.iter().any(|m| memmem::find(line, m).is_some()) {
        return Parsed::Skip;
    }
    let Ok(parsed) = serde_json::from_slice::<Line>(line) else {
        return Parsed::Malformed;
    };
    let Some(payload) = parsed.payload else {
        return Parsed::Skip;
    };
    match parsed.kind.as_deref() {
        Some("session_meta") => {
            if let Some(cwd) = payload.cwd.filter(|cwd| !cwd.is_empty()) {
                state.cwd = Some(cwd.into_owned());
            }
            return Parsed::Skip;
        }
        Some("turn_context") => {
            if let Some(model) = payload.model.filter(|m| !m.is_empty()) {
                state.model = Some(model.into_owned());
            }
            if state.cwd.is_none()
                && let Some(cwd) = payload.cwd.filter(|cwd| !cwd.is_empty())
            {
                state.cwd = Some(cwd.into_owned());
            }
            return Parsed::Skip;
        }
        Some("event_msg") => {}
        _ => return Parsed::Skip,
    }
    match payload.kind.as_deref() {
        Some("thread_settings_applied") => {
            if let Some(tier) = payload.thread_settings.and_then(|s| s.service_tier) {
                state.tier = match tier.as_ref() {
                    "fast" | "priority" => Tier::Priority,
                    _ => Tier::Standard,
                };
            }
            return Parsed::Skip;
        }
        Some("token_count") => {}
        _ => return Parsed::Skip,
    }
    let Some(ts) = parsed.timestamp.as_deref().and_then(parse_ts) else {
        return Parsed::Malformed;
    };
    let limits = payload.rate_limits.map(|limits| LimitsSeen { ts, limits });
    let skip = |limits: Option<LimitsSeen>| limits.map_or(Parsed::Skip, Parsed::Limits);
    let Some(info) = payload.info else {
        return skip(limits);
    };
    let total = info.total_token_usage;
    let advanced = total.is_none_or(|total| state.previous_totals != Some(total));
    let raw = info
        .last_token_usage
        .filter(|_| advanced)
        .or_else(|| total.map(|total| total.minus(state.previous_totals.as_ref())));
    if let Some(total) = total {
        state.previous_totals = Some(total);
    }
    let Some(raw) = raw else {
        return skip(limits);
    };
    let tokens = raw.tokens();
    if tokens.is_empty() {
        return skip(limits);
    }
    let model = payload
        .model
        .map(Cow::into_owned)
        .or_else(|| state.model.clone())
        .unwrap_or_else(|| "gpt-5".to_string());
    let totals = total.unwrap_or_default();
    let key = hash_of((
        ts,
        totals.input_tokens,
        totals.cached_input_tokens,
        totals.output_tokens,
        totals.total_tokens,
        raw.input_tokens,
        raw.output_tokens,
    ));
    let event = Event {
        ts,
        model,
        project: state.cwd.clone().unwrap_or_default(),
        tokens,
        tier: state.tier,
        recorded_cost: None,
        dedupe: Dedupe::Key(key),
        sidechain: false,
        detail: 0,
    };
    Parsed::Usage(event, limits)
}
