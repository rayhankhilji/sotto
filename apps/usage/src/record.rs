//! The in-memory usage records every source feeds, with per-agent de-duplication.

use std::collections::HashMap;
use std::collections::hash_map::Entry;
use std::hash::{DefaultHasher, Hash, Hasher};

use serde::{Deserialize, Serialize};

use crate::pricing::{self, Tier};
use crate::tokens::Tokens;

/// The tools whose usage Sotto tracks. Ids match `AgentKind` in `packages/contracts`.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
pub enum Agent {
    #[serde(rename = "claude-code")]
    ClaudeCode,
    #[serde(rename = "codex")]
    Codex,
    #[serde(rename = "gemini-cli")]
    GeminiCli,
    /// Sotto's own compiles, from the log the engine writes.
    #[serde(rename = "sotto")]
    Sotto,
}

impl Agent {
    pub const ALL: [Agent; 4] = [Agent::ClaudeCode, Agent::Codex, Agent::GeminiCli, Agent::Sotto];

    pub fn id(self) -> &'static str {
        match self {
            Agent::ClaudeCode => "claude-code",
            Agent::Codex => "codex",
            Agent::GeminiCli => "gemini-cli",
            Agent::Sotto => "sotto",
        }
    }

    pub(crate) fn index(self) -> usize {
        self as usize
    }
}

/// Interned string id (models and projects repeat across hundreds of thousands of records).
pub(crate) type Sym = u32;

#[derive(Default)]
pub(crate) struct Interner {
    names: Vec<String>,
    ids: HashMap<String, Sym>,
}

impl Interner {
    pub(crate) fn get(&mut self, name: &str) -> Sym {
        if let Some(&id) = self.ids.get(name) {
            return id;
        }
        let id = self.names.len() as Sym;
        self.names.push(name.to_string());
        self.ids.insert(name.to_string(), id);
        id
    }

    pub(crate) fn lookup(&self, name: &str) -> Option<Sym> {
        self.ids.get(name).copied()
    }

    pub(crate) fn name(&self, id: Sym) -> &str {
        &self.names[id as usize]
    }
}

#[derive(Clone, Copy, Debug)]
pub(crate) struct Record {
    /// Unix milliseconds.
    pub(crate) ts: i64,
    pub(crate) model: Sym,
    /// Project path, or the agent's own project key when the path is unknown; empty when neither.
    pub(crate) project: Sym,
    pub(crate) tokens: Tokens,
    /// USD: the agent's recorded cost when it logs one, otherwise list price from the snapshot.
    pub(crate) cost: f64,
    /// False when the model has no price in the snapshot and no cost was recorded.
    pub(crate) priced: bool,
    /// Claude: whether the record came from a sidechain, and how much detail it carries.
    pub(crate) sidechain: bool,
    pub(crate) detail: u8,
}

/// How a parsed event may duplicate another one.
#[derive(Clone, Copy, Debug)]
pub(crate) enum Dedupe {
    None,
    /// Claude Code (ccusage's rules): `exact` is message id + request id (plus session and timestamp
    /// when the request id is missing); `replay` is message id + session, which matches a `/btw`
    /// sidechain replaying its parent's usage under a new request id.
    Claude {
        exact: u64,
        replay: u64,
    },
    /// Any other agent: one key; the copy reporting more tokens wins.
    Key(u64),
}

/// One usage event as a source parsed it, before interning and de-duplication.
#[derive(Clone, Debug)]
pub(crate) struct Event {
    pub(crate) ts: i64,
    pub(crate) model: String,
    pub(crate) project: String,
    pub(crate) tokens: Tokens,
    pub(crate) tier: Tier,
    pub(crate) recorded_cost: Option<f64>,
    pub(crate) dedupe: Dedupe,
    pub(crate) sidechain: bool,
    pub(crate) detail: u8,
}

pub(crate) fn hash_of(parts: impl Hash) -> u64 {
    let mut hasher = DefaultHasher::new();
    parts.hash(&mut hasher);
    hasher.finish()
}

/// Records of one agent plus the indexes that de-duplicate them as they arrive.
#[derive(Default)]
pub(crate) struct AgentRecords {
    pub(crate) records: Vec<Record>,
    exact: HashMap<u64, u32>,
    replay: HashMap<u64, u32>,
}

impl AgentRecords {
    pub(crate) fn clear(&mut self) {
        *self = Self::default();
    }

    /// Adds an event; returns whether the stored totals changed.
    pub(crate) fn ingest(&mut self, event: Event, names: &mut Interner) -> bool {
        let model = names.get(&event.model);
        let project = names.get(&event.project);
        let (cost, priced) = match event.recorded_cost {
            Some(cost) => (cost, true),
            None => match pricing::cost(&event.model, &event.tokens, event.tier) {
                Some(cost) => (cost, true),
                None => (0.0, false),
            },
        };
        let record = Record {
            ts: event.ts,
            model,
            project,
            tokens: event.tokens,
            cost,
            priced,
            sidechain: event.sidechain,
            detail: event.detail,
        };
        let existing = match event.dedupe {
            Dedupe::None => None,
            Dedupe::Key(key) => self.exact.get(&key).copied(),
            Dedupe::Claude { exact, replay } => self.exact.get(&exact).copied().or_else(|| {
                self.replay
                    .get(&replay)
                    .copied()
                    .filter(|&i| record.sidechain || self.records[i as usize].sidechain)
            }),
        };
        if let Some(index) = existing {
            if let Dedupe::Claude { exact, .. } = event.dedupe {
                self.exact.entry(exact).or_insert(index);
            }
            let slot = &mut self.records[index as usize];
            if replaces(&record, slot) {
                *slot = record;
                return true;
            }
            return false;
        }
        let index = self.records.len() as u32;
        self.records.push(record);
        match event.dedupe {
            Dedupe::None => {}
            Dedupe::Key(key) => {
                self.exact.insert(key, index);
            }
            Dedupe::Claude { exact, replay } => {
                self.exact.insert(exact, index);
                if let Entry::Vacant(slot) = self.replay.entry(replay) {
                    slot.insert(index);
                }
            }
        }
        true
    }
}

/// ccusage's tie-break between two copies of one request: a non-sidechain copy beats a sidechain
/// replay, then the copy reporting more tokens, then the one with more detail (fast speed, a cache
/// TTL split, a recorded cost).
fn replaces(candidate: &Record, existing: &Record) -> bool {
    if candidate.sidechain != existing.sidechain {
        return existing.sidechain;
    }
    let (new, old) = (candidate.tokens.total(), existing.tokens.total());
    if new != old {
        return new > old;
    }
    candidate.detail > existing.detail
}
