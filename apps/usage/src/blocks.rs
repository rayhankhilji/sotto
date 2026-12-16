//! Five-hour billing blocks estimated from local logs, ported from ccusage's `blocks` (MIT).
//!
//! Records sorted by time are grouped into blocks that start at the first record's hour (UTC) and
//! last five hours; a record more than five hours after the block start, or after a gap of more
//! than five hours, starts a new block. A block is active while its last record is under five
//! hours old and its end is in the future. Burn rate is tokens over the span from the first to
//! the last record; the projection extends it to the block end. With no published token limit,
//! the limit estimate is the largest earlier block (ccusage's `--token-limit max`).

use serde::Serialize;

use crate::record::Record;
use crate::tokens::Tokens;
use crate::util::rfc3339;

const BLOCK_MS: i64 = 5 * 60 * 60 * 1000;
const HOUR_MS: i64 = 60 * 60 * 1000;

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct BurnRate {
    pub tokens_per_minute: f64,
    pub cost_per_hour: f64,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct BlockProjection {
    /// Tokens by the block end at the current burn rate.
    pub total_tokens: u64,
    pub cost_usd: f64,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct LimitEstimate {
    pub tokens: u64,
    /// `max-previous-block`: the most tokens any earlier block used.
    pub basis: &'static str,
}

/// The current (or most recent) five-hour block for one agent.
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Block {
    pub start: String,
    pub end: String,
    pub active: bool,
    pub last_activity: String,
    pub tokens: Tokens,
    pub total_tokens: u64,
    pub cost_usd: f64,
    pub requests: u64,
    pub burn_rate: Option<BurnRate>,
    pub projected: Option<BlockProjection>,
    pub limit_estimate: Option<LimitEstimate>,
    /// When the burn rate reaches the limit estimate, if that is before the block ends.
    pub projected_limit_at: Option<String>,
}

struct Span {
    start: i64,
    first: i64,
    last: i64,
    tokens: Tokens,
    cost: f64,
    requests: u64,
}

impl Span {
    fn new(record: &Record) -> Self {
        Self {
            start: record.ts.div_euclid(HOUR_MS) * HOUR_MS,
            first: record.ts,
            last: record.ts,
            tokens: Tokens::default(),
            cost: 0.0,
            requests: 0,
        }
    }

    fn add(&mut self, record: &Record) {
        self.last = record.ts;
        self.tokens.add(&record.tokens);
        self.cost += record.cost;
        self.requests += 1;
    }
}

/// The latest block from records of one agent (any order), with burn rate and projection at `now`.
pub(crate) fn current_block<'a>(records: impl Iterator<Item = &'a Record>, now: i64) -> Option<Block> {
    let mut sorted: Vec<&Record> = records.filter(|r| r.ts <= now).collect();
    sorted.sort_unstable_by_key(|r| r.ts);
    let mut spans: Vec<Span> = Vec::new();
    for record in sorted {
        let fresh = match spans.last() {
            Some(span) => record.ts - span.start > BLOCK_MS || record.ts - span.last > BLOCK_MS,
            None => true,
        };
        if fresh {
            spans.push(Span::new(record));
        }
        if let Some(span) = spans.last_mut() {
            span.add(record);
        }
    }
    let span = spans.pop()?;
    let end = span.start + BLOCK_MS;
    let active = now - span.last < BLOCK_MS && now < end;
    let total = span.tokens.total();
    let minutes = (span.last - span.first) as f64 / 60_000.0;
    let burn_rate = (minutes > 0.0).then(|| BurnRate {
        tokens_per_minute: total as f64 / minutes,
        cost_per_hour: span.cost / minutes * 60.0,
    });
    let remaining_minutes = ((end - now) as f64 / 60_000.0).round().max(0.0);
    let projected = burn_rate.as_ref().filter(|_| active).map(|rate| BlockProjection {
        total_tokens: (total as f64 + rate.tokens_per_minute * remaining_minutes).round() as u64,
        cost_usd: span.cost + rate.cost_per_hour / 60.0 * remaining_minutes,
    });
    let limit_estimate = spans
        .iter()
        .map(|s| s.tokens.total())
        .max()
        .filter(|&max| max > 0)
        .map(|tokens| LimitEstimate {
            tokens,
            basis: "max-previous-block",
        });
    let projected_limit_at = match (&burn_rate, &limit_estimate) {
        (Some(rate), Some(limit)) if active && rate.tokens_per_minute > 0.0 => {
            let at = if total >= limit.tokens {
                Some(span.last)
            } else {
                let minutes = (limit.tokens - total) as f64 / rate.tokens_per_minute;
                Some(now + (minutes * 60_000.0) as i64).filter(|&at| at < end)
            };
            at.map(rfc3339)
        }
        _ => None,
    };
    Some(Block {
        start: rfc3339(span.start),
        end: rfc3339(end),
        active,
        last_activity: rfc3339(span.last),
        tokens: span.tokens,
        total_tokens: total,
        cost_usd: span.cost,
        requests: span.requests,
        burn_rate,
        projected,
        limit_estimate,
        projected_limit_at,
    })
}
