//! Gemini CLI chat recordings: `~/.gemini/tmp/<project>/chats/**/session-*.jsonl` (and the older
//! whole-document `session-*.json`). `GEMINI_DATA_DIR` replaces `~/.gemini/tmp`, as in ccusage.
//!
//! Gemini CLI (google-gemini/gemini-cli, Apache-2.0) appends each `gemini` message, then appends it
//! again once its `tokens` (`input`, `output`, `cached`, `thoughts`, `tool`, `total`, straight from
//! the API's usage metadata) are known. Messages are keyed by session + message id. Token
//! normalisation follows ccusage's Gemini adapter (MIT): when `total` shows `input` already
//! includes `cached`, the cached share is taken out of input; thoughts are billed as output.
//! `<project>/.project_root` names the project directory.

use std::borrow::Cow;

use memchr::memmem;
use serde::Deserialize;
use serde_json::{Map, Value};

use crate::pricing::Tier;
use crate::record::{Dedupe, Event, hash_of};
use crate::sources::parse_ts;
use crate::tokens::Tokens;

#[derive(Default, Debug, Clone)]
pub(crate) struct FileState {
    session: Option<String>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Record<'a> {
    #[serde(borrow, default)]
    session_id: Option<Cow<'a, str>>,
    #[serde(rename = "type", borrow, default)]
    kind: Option<Cow<'a, str>>,
    #[serde(borrow, default)]
    id: Option<Cow<'a, str>>,
    #[serde(borrow, default)]
    model: Option<Cow<'a, str>>,
    #[serde(borrow, default)]
    timestamp: Option<Cow<'a, str>>,
    #[serde(default)]
    tokens: Option<Map<String, Value>>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Document {
    #[serde(default)]
    session_id: Option<String>,
    #[serde(default)]
    messages: Vec<Value>,
}

fn number(map: &Map<String, Value>, keys: &[&str]) -> Option<u64> {
    keys.iter().find_map(|key| {
        let value = map.get(*key)?;
        value.as_u64().or_else(|| {
            value
                .as_f64()
                .filter(|f| f.is_finite() && *f >= 0.0)
                .map(|f| f as u64)
        })
    })
}

fn tokens(map: &Map<String, Value>) -> Tokens {
    let input = number(map, &["input", "prompt", "input_tokens", "prompt_tokens"]).unwrap_or(0);
    let output = number(
        map,
        &["output", "candidates", "output_tokens", "candidates_tokens"],
    )
    .unwrap_or(0);
    let cached = number(map, &["cached", "cached_tokens"]).unwrap_or(0);
    let thoughts = number(map, &["thoughts", "thoughts_tokens", "reasoning_tokens"]).unwrap_or(0);
    let tool = number(map, &["tool", "tool_tokens"]).unwrap_or(0);
    let total = number(map, &["total", "total_tokens"]);
    let inclusive = input + output + thoughts + tool;
    let cached_in_input = cached > 0 && total == Some(inclusive) && total != Some(inclusive + cached);
    let input_only = if cached_in_input {
        input - input.min(cached)
    } else {
        input
    };
    Tokens {
        input: input_only + tool,
        output: output + thoughts,
        cache_write: 0,
        cache_write_1h: 0,
        cache_read: cached,
        reasoning: thoughts,
    }
}

fn event(record: Record, session: &str, project: &str) -> Option<Event> {
    if record.kind.as_deref() != Some("gemini") {
        return None;
    }
    let tokens = tokens(record.tokens.as_ref()?);
    if tokens.is_empty() {
        return None;
    }
    let ts = parse_ts(record.timestamp.as_deref()?)?;
    let model = record
        .model
        .as_deref()
        .filter(|m| !m.is_empty())
        .unwrap_or("gemini-2.5-pro");
    let dedupe = match record.id.as_deref() {
        Some(id) => Dedupe::Key(hash_of(("gemini", session, id))),
        None => Dedupe::None,
    };
    Some(Event {
        ts,
        model: model.to_string(),
        project: project.to_string(),
        tokens,
        tier: Tier::Standard,
        recorded_cost: None,
        dedupe,
        sidechain: false,
        detail: 0,
    })
}

pub(crate) enum Parsed {
    Usage(Event),
    Skip,
    Malformed,
}

/// One line of a `.jsonl` recording.
pub(crate) fn parse_line(state: &mut FileState, project: &str, line: &[u8]) -> Parsed {
    let has_session = memmem::find(line, b"\"sessionId\"").is_some();
    if !has_session && memmem::find(line, b"\"tokens\"").is_none() {
        return Parsed::Skip;
    }
    let Ok(record) = serde_json::from_slice::<Record>(line) else {
        return Parsed::Malformed;
    };
    if let Some(session) = record.session_id.as_deref().filter(|s| !s.is_empty()) {
        state.session = Some(session.to_string());
    }
    let session = state.session.clone().unwrap_or_default();
    match event(record, &session, project) {
        Some(event) => Parsed::Usage(event),
        None => Parsed::Skip,
    }
}

/// A whole `.json` recording (older Gemini CLI versions rewrite the file on every message).
pub(crate) fn parse_document(bytes: &[u8], project: &str) -> Result<Vec<Event>, ()> {
    let document: Document = serde_json::from_slice(bytes).map_err(|_| ())?;
    let session = document.session_id.unwrap_or_default();
    Ok(document
        .messages
        .iter()
        .filter_map(|message| {
            let record = Record::deserialize(message).ok()?;
            event(record, &session, project)
        })
        .collect())
}
