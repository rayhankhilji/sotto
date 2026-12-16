//! Sotto's own usage log: one JSON object per line, appended by the engine after each model call.
//! The format is documented in `RPC.md` ("Sotto's usage log").

use std::fs::OpenOptions;
use std::io::{self, Write};
use std::path::Path;

use serde::{Deserialize, Serialize};

use crate::pricing::Tier;
use crate::record::{Dedupe, Event};
use crate::sources::parse_ts;
use crate::tokens::Tokens;

/// One line of `sotto.jsonl`. Counts and metadata only: never prompt or transcript text.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SottoUsageEvent {
    /// Format version; 1.
    pub v: u32,
    /// RFC 3339 UTC time of the call, e.g. `2026-12-16T09:30:12.345Z`.
    pub ts: String,
    /// What the call was for: `compile`, `retarget`, `transcribe`, ...
    pub kind: String,
    /// Model id as sent to the provider, e.g. `anthropic/claude-haiku-4-5`.
    pub model: String,
    /// Provider kind from the config, e.g. `openrouter`, `anthropic`, `ollama`, `cloud`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub provider: Option<String>,
    /// Prompt tokens not read from or written to a cache.
    pub input_tokens: u64,
    pub output_tokens: u64,
    #[serde(default)]
    pub cache_read_tokens: u64,
    #[serde(default)]
    pub cache_write_tokens: u64,
    /// The provider's reported charge in USD when it reports one (OpenRouter does); otherwise
    /// omitted and the tracker prices the call from its snapshot.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub cost_usd: Option<f64>,
    /// The agent the compiled prompt was for (`claude-code`, `codex`, ...).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub target: Option<String>,
    /// Absolute path of the project the user was in, when known.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub project: Option<String>,
}

/// Appends one event to the log, creating the file and its directory if needed. One `write` per
/// line, so concurrent writers never interleave partial lines.
pub fn append_sotto_event(path: &Path, event: &SottoUsageEvent) -> io::Result<()> {
    if let Some(dir) = path.parent() {
        std::fs::create_dir_all(dir)?;
    }
    let mut line = serde_json::to_vec(event).map_err(io::Error::other)?;
    line.push(b'\n');
    let mut file = OpenOptions::new().create(true).append(true).open(path)?;
    file.write_all(&line)
}

pub(crate) enum Parsed {
    Usage(Event),
    Malformed,
}

pub(crate) fn parse_line(line: &[u8]) -> Parsed {
    let Ok(event) = serde_json::from_slice::<SottoUsageEvent>(line) else {
        return Parsed::Malformed;
    };
    let Some(ts) = parse_ts(&event.ts) else {
        return Parsed::Malformed;
    };
    let tokens = Tokens {
        input: event.input_tokens,
        output: event.output_tokens,
        cache_write: event.cache_write_tokens,
        cache_write_1h: 0,
        cache_read: event.cache_read_tokens,
        reasoning: 0,
    };
    Parsed::Usage(Event {
        ts,
        model: event.model,
        project: event.project.unwrap_or_default(),
        tokens,
        tier: Tier::Standard,
        recorded_cost: event.cost_usd.filter(|c| c.is_finite() && *c >= 0.0),
        dedupe: Dedupe::None,
        sidechain: false,
        detail: 0,
    })
}
