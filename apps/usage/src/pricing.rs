//! Per-token prices from a trimmed, dated snapshot of LiteLLM's price list, embedded at build time.
//!
//! The snapshot is regenerated with `scripts/trim_pricing.py`; nothing is fetched at runtime.
//! Cost rules follow ccusage: a request whose prompt (input + cache write + cache read) crosses a
//! model's long-context threshold pays the long-context rate for every token of the request, and
//! missing cache rates fall back to the vendor's usual multipliers of the input rate.

use std::collections::HashMap;
use std::sync::OnceLock;

use serde::Deserialize;

use crate::tokens::Tokens;

const SNAPSHOT: &str = include_str!("../data/pricing.json");

/// Speed or service tier a request was billed at, where the agent records it.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Tier {
    #[default]
    Standard,
    /// OpenAI priority processing (Codex "fast").
    Priority,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
struct Rates {
    input: f64,
    output: f64,
    cache_write: Option<f64>,
    cache_write_1h: Option<f64>,
    cache_read: Option<f64>,
}

#[derive(Clone, Debug, PartialEq)]
pub(crate) struct ModelPrice {
    base: Rates,
    long: Option<(u64, Rates)>,
    priority: Option<Rates>,
    long_priority: Option<Rates>,
    vendor: Vendor,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Vendor {
    Anthropic,
    OpenAi,
    Google,
}

impl Vendor {
    fn of(model: &str) -> Self {
        if model.starts_with("claude") {
            Self::Anthropic
        } else if model.starts_with("gemini") {
            Self::Google
        } else {
            Self::OpenAi
        }
    }

    /// (cache write ×, 1-hour cache write ×, cache read ×) of the input rate when a rate is missing.
    fn defaults(self) -> (f64, f64, f64) {
        match self {
            Self::Anthropic => (1.25, 2.0, 0.1),
            Self::OpenAi | Self::Google => (1.0, 1.0, 0.1),
        }
    }
}

#[derive(Deserialize)]
struct Snapshot {
    snapshot: String,
    models: HashMap<String, HashMap<String, f64>>,
}

pub(crate) struct PriceTable {
    pub(crate) snapshot: String,
    models: HashMap<String, ModelPrice>,
}

/// The embedded table, parsed once.
pub(crate) fn table() -> &'static PriceTable {
    static TABLE: OnceLock<PriceTable> = OnceLock::new();
    TABLE.get_or_init(|| PriceTable::parse(SNAPSHOT).expect("embedded pricing snapshot is valid"))
}

/// Date the embedded price snapshot was taken (YYYY-MM-DD).
pub fn snapshot_date() -> &'static str {
    &table().snapshot
}

fn rates(fields: &HashMap<String, f64>, suffix: &str) -> Option<Rates> {
    let get = |name: &str| fields.get(&format!("{name}{suffix}")).copied();
    Some(Rates {
        input: get("input_cost_per_token")?,
        output: get("output_cost_per_token")?,
        cache_write: get("cache_creation_input_token_cost"),
        cache_write_1h: get("cache_creation_input_token_cost_above_1hr"),
        cache_read: get("cache_read_input_token_cost"),
    })
}

fn long_threshold(fields: &HashMap<String, f64>) -> Option<(u64, String)> {
    fields.keys().find_map(|key| {
        let rest = key.strip_prefix("input_cost_per_token_above_")?;
        let k = rest.strip_suffix("k_tokens")?;
        Some((k.parse::<u64>().ok()? * 1000, format!("_above_{k}k_tokens")))
    })
}

impl PriceTable {
    fn parse(json: &str) -> Result<Self, serde_json::Error> {
        let snapshot: Snapshot = serde_json::from_str(json)?;
        let models = snapshot
            .models
            .iter()
            .filter_map(|(name, fields)| {
                let base = rates(fields, "")?;
                let long = long_threshold(fields).and_then(|(threshold, suffix)| {
                    let mut long = rates(fields, &suffix)?;
                    // A tier that lists no cache rates keeps the base tier's (ccusage: token-split tiers).
                    long.cache_write = long.cache_write.or(base.cache_write);
                    long.cache_write_1h = long.cache_write_1h.or(base.cache_write_1h);
                    long.cache_read = long.cache_read.or(base.cache_read);
                    Some((threshold, long))
                });
                let priority = rates(fields, "_priority");
                let long_priority = long_threshold(fields)
                    .and_then(|(_, suffix)| rates(fields, &format!("{suffix}_priority")));
                let price = ModelPrice {
                    base,
                    long,
                    priority,
                    long_priority,
                    vendor: Vendor::of(name),
                };
                Some((name.clone(), price))
            })
            .collect();
        Ok(Self {
            snapshot: snapshot.snapshot,
            models,
        })
    }

    /// Finds the price row for a model id as an agent logs it.
    ///
    /// Tries the id as logged, then without a provider prefix (`anthropic/`, `openai/`, `models/`),
    /// a Bedrock/Vertex spelling (`us.anthropic.…-v1:0`, `…@20250514`), a trailing date, and finally
    /// the longest priced id that the logged id starts with (`gpt-5.5-codex-high` → `gpt-5.5`).
    pub(crate) fn find(&self, model: &str) -> Option<&ModelPrice> {
        let mut id = model.trim().to_ascii_lowercase();
        if let Some(found) = self.models.get(&id) {
            return Some(found);
        }
        if let Some((_, rest)) = id.rsplit_once('/') {
            id = rest.to_string();
        }
        if let Some(rest) = id.split_once("anthropic.").map(|(_, rest)| rest.to_string()) {
            id = rest;
        }
        if let Some((head, _)) = id.split_once(['@', ':']) {
            id = head.to_string();
        }
        if let Some(head) = id.strip_suffix("-v1").or_else(|| id.strip_suffix("-v2")) {
            id = head.to_string();
        }
        if let Some(found) = self.models.get(&id) {
            return Some(found);
        }
        if let Some(head) = strip_date(&id)
            && let Some(found) = self.models.get(head)
        {
            return Some(found);
        }
        self.models
            .iter()
            .filter(|(name, _)| {
                id.starts_with(name.as_str())
                    && id[name.len()..].starts_with(['-', '.', '_'])
                    && !name.ends_with("-latest")
            })
            .max_by_key(|(name, _)| name.len())
            .map(|(_, price)| price)
    }
}

/// `claude-sonnet-4-5-20250929` → `claude-sonnet-4-5`; `gpt-5-2025-08-07` → `gpt-5`.
fn strip_date(id: &str) -> Option<&str> {
    let bytes = id.as_bytes();
    let compact = bytes.len() > 9
        && bytes[bytes.len() - 9] == b'-'
        && bytes[bytes.len() - 8..].iter().all(u8::is_ascii_digit);
    if compact {
        return Some(&id[..id.len() - 9]);
    }
    let dashed = bytes.len() > 11
        && bytes[bytes.len() - 11] == b'-'
        && id[id.len() - 10..]
            .split('-')
            .map(|part| part.len())
            .eq([4, 2, 2])
        && id[id.len() - 10..]
            .bytes()
            .all(|b| b.is_ascii_digit() || b == b'-');
    dashed.then(|| &id[..id.len() - 11])
}

impl ModelPrice {
    /// USD for one request.
    pub(crate) fn cost(&self, tokens: &Tokens, tier: Tier) -> f64 {
        let prompt = tokens.input + tokens.cache_write + tokens.cache_read;
        let long = self
            .long
            .filter(|(threshold, _)| prompt > *threshold)
            .map(|(_, rates)| rates);
        let rates = match (tier, long) {
            (Tier::Priority, Some(_)) => self.long_priority.or(long),
            (Tier::Priority, None) => self.priority,
            (Tier::Standard, long) => long,
        }
        .unwrap_or(self.base);
        let (write_x, write_1h_x, read_x) = self.vendor.defaults();
        let write = rates.cache_write.unwrap_or(rates.input * write_x);
        let write_1h = rates.cache_write_1h.unwrap_or(rates.input * write_1h_x);
        let read = rates.cache_read.unwrap_or(rates.input * read_x);
        let write_1h_tokens = tokens.cache_write_1h.min(tokens.cache_write);
        tokens.input as f64 * rates.input
            + tokens.output as f64 * rates.output
            + (tokens.cache_write - write_1h_tokens) as f64 * write
            + write_1h_tokens as f64 * write_1h
            + tokens.cache_read as f64 * read
    }
}

/// USD for one request, or `None` when the model is not in the snapshot.
pub(crate) fn cost(model: &str, tokens: &Tokens, tier: Tier) -> Option<f64> {
    table().find(model).map(|price| price.cost(tokens, tier))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tokens(input: u64, output: u64, cache_write: u64, cache_read: u64) -> Tokens {
        Tokens {
            input,
            output,
            cache_write,
            cache_read,
            ..Tokens::default()
        }
    }

    fn close(a: f64, b: f64) -> bool {
        (a - b).abs() < 1e-9
    }

    #[test]
    fn snapshot_parses_and_is_dated() {
        assert!(table().models.len() > 50);
        assert_eq!(snapshot_date().len(), 10);
    }

    #[test]
    fn prices_claude_with_cache_tokens() {
        // claude-sonnet-4-5: $3 in, $15 out, $3.75 cache write, $0.30 cache read per million.
        let cost = cost(
            "claude-sonnet-4-5-20250929",
            &tokens(1_000_000, 1_000_000, 1_000_000, 1_000_000),
            Tier::Standard,
        )
        .unwrap();
        assert!(close(cost, 3.0 + 15.0 + 3.75 + 0.30), "{cost}");
    }

    #[test]
    fn one_hour_cache_writes_use_their_own_rate() {
        let mut t = tokens(0, 0, 1_000_000, 0);
        t.cache_write_1h = 400_000;
        let cost = cost("claude-sonnet-4-5", &t, Tier::Standard).unwrap();
        assert!(close(cost, 0.6 * 3.75 + 0.4 * 6.0), "{cost}");
    }

    #[test]
    fn long_context_rate_applies_to_the_whole_request() {
        // gpt-5.5 doubles input above 272k prompt tokens.
        let short = cost("gpt-5.5", &tokens(272_000, 0, 0, 0), Tier::Standard).unwrap();
        let long = cost("gpt-5.5", &tokens(272_001, 0, 0, 0), Tier::Standard).unwrap();
        assert!(close(short, 272_000.0 * 5e-6));
        assert!(close(long, 272_001.0 * 1e-5));
    }

    #[test]
    fn priority_tier_uses_priority_rates() {
        let standard = cost("gpt-5.5", &tokens(1000, 0, 0, 0), Tier::Standard).unwrap();
        let priority = cost("gpt-5.5", &tokens(1000, 0, 0, 0), Tier::Priority).unwrap();
        assert!(close(priority, standard * 2.5));
    }

    #[test]
    fn resolves_logged_spellings() {
        let t = table();
        let sonnet = t.find("claude-sonnet-4-5").unwrap();
        assert_eq!(t.find("anthropic/claude-sonnet-4-5"), Some(sonnet));
        assert_eq!(
            t.find("us.anthropic.claude-sonnet-4-5-20250929-v1:0"),
            Some(sonnet)
        );
        assert_eq!(t.find("claude-sonnet-4-5@20250929"), Some(sonnet));
        assert_eq!(t.find("gpt-5-2025-08-07"), t.find("gpt-5"));
        assert_eq!(t.find("gpt-5.5-codex-high"), t.find("gpt-5.5"));
        assert!(t.find("totally-unknown-model").is_none());
        assert!(t.find("<synthetic>").is_none());
    }
}
