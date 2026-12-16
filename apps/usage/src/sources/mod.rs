//! Per-agent log parsers. Each turns one line (or one document) into usage events.

pub(crate) mod claude;
pub(crate) mod codex;
pub(crate) mod gemini;
pub(crate) mod sotto;

/// RFC 3339 timestamp → Unix milliseconds.
pub(crate) fn parse_ts(text: &str) -> Option<i64> {
    let ts: jiff::Timestamp = text.trim().parse().ok()?;
    Some(ts.as_millisecond())
}
