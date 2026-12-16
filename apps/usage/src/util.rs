/// Unix milliseconds → RFC 3339 UTC (`2026-12-16T09:30:00Z`).
pub(crate) fn rfc3339(ms: i64) -> String {
    jiff::Timestamp::from_millisecond(ms).map_or_else(|_| String::new(), |ts| ts.to_string())
}

pub(crate) fn now_ms() -> i64 {
    jiff::Timestamp::now().as_millisecond()
}
