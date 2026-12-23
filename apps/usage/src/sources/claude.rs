//! Claude Code transcripts: `<config>/projects/<project>/<session>.jsonl` (and `subagents/` below it).
//!
//! Ported from ccusage's Claude adapter (MIT): one usage record per assistant message, counted from
//! `message.usage`; Claude Code writes a line per content block and copies responses into resumed
//! and sidechain transcripts, so records are de-duplicated by message id + request id (see
//! `record::Dedupe::Claude`). Records with null usage counters (synthetic errors, interrupts) and
//! `<synthetic>` models are skipped. Agent-progress envelopes (`data.message.message`) carry
//! subagent usage and are read too. Only token counts and metadata are read; message content is
//! skipped by the parser and never stored.

use std::borrow::Cow;
use std::path::Path;

use memchr::memmem;
use serde::Deserialize;

use crate::pricing::Tier;
use crate::record::{Dedupe, Event, hash_of};
use crate::sources::parse_ts;
use crate::tokens::Tokens;

#[derive(Default, Debug, Clone)]
pub(crate) struct FileState {
    /// `cwd` from the most recent line that had one; transcripts of one session share a cwd.
    cwd: Option<String>,
}

/// File-level facts derived from the path.
#[derive(Debug)]
pub(crate) struct FileInfo {
    /// The project directory name under `projects/` (Claude's lossy encoding of the cwd).
    pub(crate) project_dir: String,
    /// The session id from the file name (`<session>.jsonl`, or the parent of `subagents/`).
    pub(crate) session: String,
}

pub(crate) fn file_info(projects_root: &Path, path: &Path) -> FileInfo {
    let parts: Vec<&str> = path
        .strip_prefix(projects_root)
        .map(|rel| rel.iter().filter_map(|part| part.to_str()).collect())
        .unwrap_or_default();
    let project_dir = parts.first().filter(|_| parts.len() > 1).map_or("", |dir| *dir);
    let session = match parts.iter().position(|part| *part == "subagents") {
        Some(i) if i >= 1 => parts[i - 1],
        _ => parts
            .last()
            .and_then(|name| name.strip_suffix(".jsonl"))
            .unwrap_or(""),
    };
    FileInfo {
        project_dir: project_dir.to_string(),
        session: session.to_string(),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Line<'a> {
    #[serde(borrow, default)]
    timestamp: Option<Cow<'a, str>>,
    #[serde(borrow, default)]
    session_id: Option<Cow<'a, str>>,
    #[serde(borrow, default)]
    request_id: Option<Cow<'a, str>>,
    #[serde(rename = "costUSD", default)]
    cost_usd: Option<f64>,
    #[serde(default)]
    is_sidechain: Option<bool>,
    #[serde(borrow, default)]
    cwd: Option<Cow<'a, str>>,
    #[serde(borrow, default)]
    message: Option<Message<'a>>,
    #[serde(borrow, default)]
    data: Option<Progress<'a>>,
}

#[derive(Deserialize)]
struct Progress<'a> {
    #[serde(borrow, default)]
    message: Option<ProgressMessage<'a>>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct ProgressMessage<'a> {
    #[serde(borrow, default)]
    timestamp: Option<Cow<'a, str>>,
    #[serde(borrow, default)]
    request_id: Option<Cow<'a, str>>,
    #[serde(rename = "costUSD", default)]
    cost_usd: Option<f64>,
    #[serde(default)]
    is_sidechain: Option<bool>,
    #[serde(borrow, default)]
    message: Option<Message<'a>>,
}

#[derive(Deserialize)]
struct Message<'a> {
    #[serde(borrow, default)]
    id: Option<Cow<'a, str>>,
    #[serde(borrow, default)]
    model: Option<Cow<'a, str>>,
    #[serde(default)]
    usage: Option<Usage<'a>>,
}

#[derive(Deserialize)]
struct Usage<'a> {
    input_tokens: Option<u64>,
    output_tokens: Option<u64>,
    #[serde(default)]
    cache_creation_input_tokens: Option<u64>,
    #[serde(default)]
    cache_read_input_tokens: Option<u64>,
    #[serde(default)]
    cache_creation: Option<CacheSplit>,
    #[serde(borrow, default)]
    speed: Option<Cow<'a, str>>,
}

#[derive(Deserialize, Clone, Copy)]
struct CacheSplit {
    #[serde(default)]
    ephemeral_5m_input_tokens: u64,
    #[serde(default)]
    ephemeral_1h_input_tokens: u64,
}

/// What a line yields.
pub(crate) enum Parsed {
    Usage(Event),
    Skip,
    Malformed,
}

pub(crate) fn parse_line(info: &FileInfo, state: &mut FileState, line: &[u8]) -> Parsed {
    if memmem::find(line, b"\"usage\"").is_none() {
        return Parsed::Skip;
    }
    let Ok(parsed) = serde_json::from_slice::<Line>(line) else {
        return Parsed::Malformed;
    };
    if let Some(cwd) = parsed.cwd.as_deref().filter(|cwd| !cwd.is_empty())
        && state.cwd.as_deref() != Some(cwd)
    {
        state.cwd = Some(cwd.to_string());
    }
    let session = parsed
        .session_id
        .as_deref()
        .filter(|s| !s.is_empty())
        .unwrap_or(&info.session)
        .to_string();
    let (timestamp, request_id, cost_usd, sidechain, message) = match parsed.message {
        Some(message) if message.usage.is_some() => (
            parsed.timestamp,
            parsed.request_id,
            parsed.cost_usd,
            parsed.is_sidechain,
            message,
        ),
        _ => match parsed.data.and_then(|data| data.message) {
            Some(progress) => match progress.message {
                Some(message) if message.usage.is_some() => (
                    progress.timestamp,
                    progress.request_id,
                    progress.cost_usd,
                    progress.is_sidechain,
                    message,
                ),
                _ => return Parsed::Skip,
            },
            None => return Parsed::Skip,
        },
    };
    let Some(usage) = message.usage else {
        return Parsed::Skip;
    };
    let (Some(input), Some(output)) = (usage.input_tokens, usage.output_tokens) else {
        return Parsed::Malformed;
    };
    let Some(ts) = timestamp.as_deref().and_then(parse_ts) else {
        return Parsed::Malformed;
    };
    let model = message.model.as_deref().unwrap_or("unknown");
    if model == "<synthetic>" {
        return Parsed::Skip;
    }
    // ccusage: the total is the count; the split only says how much used the one-hour TTL.
    let cache_write = usage.cache_creation_input_tokens.unwrap_or_else(|| {
        usage.cache_creation.map_or(0, |split| {
            split
                .ephemeral_5m_input_tokens
                .saturating_add(split.ephemeral_1h_input_tokens)
        })
    });
    let tokens = Tokens {
        input,
        output,
        cache_write,
        cache_write_1h: usage
            .cache_creation
            .map_or(0, |split| split.ephemeral_1h_input_tokens.min(cache_write)),
        cache_read: usage.cache_read_input_tokens.unwrap_or(0),
        reasoning: 0,
    };
    if tokens.is_empty() {
        return Parsed::Skip;
    }
    let speed_rank = match usage.speed.as_deref() {
        Some("fast") => 2,
        Some(_) => 1,
        None => 0,
    };
    let detail =
        speed_rank << 2 | u8::from(usage.cache_creation.is_some()) << 1 | u8::from(cost_usd.is_some());
    let message_id = message.id.as_deref().filter(|id| !id.is_empty());
    let request_id = request_id.as_deref().filter(|id| !id.is_empty());
    let dedupe = match message_id {
        Some(id) => Dedupe::Claude {
            exact: match request_id {
                Some(request) => hash_of(("req", id, request)),
                None => hash_of(("noreq", id, session.as_str(), ts)),
            },
            replay: hash_of(("replay", id, session.as_str())),
        },
        None => Dedupe::None,
    };
    let project = state.cwd.clone().unwrap_or_else(|| info.project_dir.clone());
    Parsed::Usage(Event {
        ts,
        model: model.to_string(),
        project,
        tokens,
        tier: Tier::Standard,
        recorded_cost: cost_usd,
        dedupe,
        sidechain: sidechain.unwrap_or(false),
        detail,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn info() -> FileInfo {
        FileInfo {
            project_dir: "-Users-dev-x".into(),
            session: "file-session".into(),
        }
    }

    #[test]
    fn reads_subagent_usage_from_progress_envelopes() {
        let line = br#"{"type":"progress","sessionId":"s","data":{"message":{"timestamp":"2026-12-01T00:00:00Z","requestId":"r","message":{"id":"m","model":"claude-haiku-4-5","usage":{"input_tokens":3,"output_tokens":4}}}}}"#;
        let Parsed::Usage(event) = parse_line(&info(), &mut FileState::default(), line) else {
            panic!("expected usage");
        };
        assert_eq!((event.tokens.input, event.tokens.output), (3, 4));
        assert_eq!(event.project, "-Users-dev-x");
    }

    #[test]
    fn maps_paths_to_project_and_session() {
        let root = Path::new("/h/.claude/projects");
        let top = file_info(root, Path::new("/h/.claude/projects/-Users-a-b/abc.jsonl"));
        assert_eq!(
            (top.project_dir.as_str(), top.session.as_str()),
            ("-Users-a-b", "abc")
        );
        let sub = file_info(
            root,
            Path::new("/h/.claude/projects/-Users-a-b/abc/subagents/agent-1.jsonl"),
        );
        assert_eq!(
            (sub.project_dir.as_str(), sub.session.as_str()),
            ("-Users-a-b", "abc")
        );
    }
}
