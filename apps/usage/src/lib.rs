//! Sotto's usage tracker: reads coding agents' local logs (Claude Code, Codex, Gemini CLI) and
//! Sotto's own log into token, cost and plan-limit figures, entirely on this machine.
//!
//! The engine holds one [`Tracker`] and maps it to JSON-RPC (see `RPC.md`):
//! `usage.refresh` → [`Tracker::refresh`], `usage.summary` → [`Tracker::summary`],
//! `usage.limits` → [`Tracker::limits`], `usage.sources` → [`Tracker::sources`].
//! Every return type serialises with serde to the JSON shapes in `RPC.md`.

mod blocks;
mod config;
mod error;
mod http;
mod limits;
mod oauth;
mod pricing;
mod record;
mod scan;
mod sources;
mod summary;
mod tokens;
mod util;

use std::path::PathBuf;

use serde::Serialize;

pub use blocks::{Block, BlockProjection, BurnRate, LimitEstimate};
pub use config::Config;
pub use error::UsageError;
pub use limits::{
    LimitSource, LimitStatus, Limits, Meter, MeterProjection, ProviderLimits, capture_statusline,
};
pub use pricing::snapshot_date as pricing_snapshot_date;
pub use record::Agent;
pub use scan::RefreshReport;
pub use sources::sotto::{SottoUsageEvent, append_sotto_event};
pub use summary::{
    AgentTotals, DayRow, ModelRow, PricingInfo, ProjectRow, RangeInfo, Summary, SummaryRequest, Totals,
};
pub use tokens::Tokens;

/// What the tracker can see, for onboarding and settings ("Found Claude Code and Codex logs").
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SourceInfo {
    pub agent: Agent,
    /// Directories (or the file, for Sotto) searched, whether or not they exist.
    pub paths: Vec<PathBuf>,
    pub records: usize,
    /// Oldest and newest record, RFC 3339.
    pub first_seen: Option<String>,
    pub last_seen: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Sources {
    pub sources: Vec<SourceInfo>,
    /// Whether the opt-in Claude OAuth limits check is on.
    pub claude_oauth_limits: bool,
    pub pricing_snapshot: String,
}

/// Long-lived tracker state: remembered file offsets, records and the last plan readings.
pub struct Tracker {
    config: Config,
    scanner: scan::Scanner,
    store: scan::Store,
    oauth: oauth::OauthState,
}

impl Tracker {
    pub fn new(config: Config) -> Self {
        Self {
            config,
            scanner: scan::Scanner::default(),
            store: scan::Store::default(),
            oauth: oauth::OauthState::default(),
        }
    }

    pub fn config(&self) -> &Config {
        &self.config
    }

    /// Turns the opt-in Claude OAuth limits check on or off (the engine calls this when the user
    /// changes the setting).
    pub fn set_claude_oauth_limits(&mut self, enabled: bool) {
        self.config.claude_oauth_limits = enabled;
        if !enabled {
            self.oauth = oauth::OauthState::default();
        }
    }

    /// Reads whatever was appended to the logs since the last call. Cheap when nothing changed
    /// (a directory walk and a `stat` per file), so the engine can call it every few seconds and
    /// push `usage.changed` when `changed` is true.
    pub fn refresh(&mut self) -> RefreshReport {
        self.scanner.refresh(&self.config, &mut self.store)
    }

    /// Totals for a range, from records already loaded (call [`Tracker::refresh`] first).
    pub fn summary(&self, request: &SummaryRequest) -> Result<Summary, UsageError> {
        self.summary_at(request, util::now_ms())
    }

    /// [`Tracker::summary`] with "today" fixed at a given time (Unix milliseconds).
    pub fn summary_at(&self, request: &SummaryRequest, now: i64) -> Result<Summary, UsageError> {
        let now = jiff::Timestamp::from_millisecond(now).unwrap_or_else(|_| jiff::Timestamp::now());
        summary::summarize(&self.store, request, now)
    }

    /// Plan meters and local block estimates now. With the opt-in Claude check on, this may block
    /// for up to ~10 s, at most once every five minutes; run it off the RPC read loop.
    pub fn limits(&mut self) -> Limits {
        self.limits_at(util::now_ms())
    }

    /// [`Tracker::limits`] at a given time (Unix milliseconds), for tests and replays.
    pub fn limits_at(&mut self, now: i64) -> Limits {
        if self.config.claude_oauth_limits {
            oauth::poll(&mut self.oauth, &self.config, now);
        }
        let block = |agent: Agent| blocks::current_block(self.store.records(agent).records.iter(), now);

        // Claude: the newest of the status-line capture and the OAuth reading.
        let statusline = self
            .config
            .state_dir
            .as_deref()
            .and_then(limits::statusline_reading);
        let oauth = self
            .oauth
            .last
            .clone()
            .filter(|_| self.config.claude_oauth_limits);
        let claude_reading = [statusline, oauth]
            .into_iter()
            .flatten()
            .max_by_key(|r| r.observed_at);
        let claude_unavailable = (
            "statusline-not-captured",
            "Claude Code doesn't write plan limits to its logs. Route its status line through Sotto, or turn on the Claude limits check in Settings.".to_string(),
        );
        let mut claude = limits::provider(
            Agent::ClaudeCode,
            claude_reading.as_ref(),
            claude_unavailable,
            now,
            block(Agent::ClaudeCode),
        );
        if self.config.claude_oauth_limits
            && let Some(error) = &self.oauth.error
            && claude.source != Some(LimitSource::ClaudeStatusline)
        {
            claude.status = LimitStatus::Error;
            claude.reason = Some("oauth-error");
            claude.message = Some(error.clone());
        }

        let codex_reading = self.store.codex_limits.as_ref().map(limits::codex_reading);
        let codex_unavailable = if self.store.records(Agent::Codex).records.is_empty() {
            (
                "no-codex-sessions",
                "No Codex sessions on this Mac yet. Limits appear after your first Codex run.".to_string(),
            )
        } else {
            (
                "no-limits-recorded",
                "This Codex version doesn't record plan limits. Update Codex to see them.".to_string(),
            )
        };
        let codex = limits::provider(
            Agent::Codex,
            codex_reading.as_ref(),
            codex_unavailable,
            now,
            block(Agent::Codex),
        );

        Limits {
            providers: vec![claude, codex],
            generated_at: util::rfc3339(now),
            generation: self.store.generation,
        }
    }

    /// Where the tracker looks and what it found.
    pub fn sources(&self) -> Sources {
        let paths = |agent: Agent| -> Vec<PathBuf> {
            match agent {
                Agent::ClaudeCode => self
                    .config
                    .claude_dirs
                    .iter()
                    .map(|d| d.join("projects"))
                    .collect(),
                Agent::Codex => self
                    .config
                    .codex_homes
                    .iter()
                    .flat_map(|h| [h.join("sessions"), h.join("archived_sessions")])
                    .collect(),
                Agent::GeminiCli => self.config.gemini_roots.clone(),
                Agent::Sotto => self.config.sotto_log.iter().cloned().collect(),
            }
        };
        let sources = Agent::ALL
            .into_iter()
            .map(|agent| {
                let records = &self.store.records(agent).records;
                let first = records.iter().map(|r| r.ts).min();
                let last = records.iter().map(|r| r.ts).max();
                SourceInfo {
                    agent,
                    paths: paths(agent),
                    records: records.len(),
                    first_seen: first.map(util::rfc3339),
                    last_seen: last.map(util::rfc3339),
                }
            })
            .collect();
        Sources {
            sources,
            claude_oauth_limits: self.config.claude_oauth_limits,
            pricing_snapshot: pricing::snapshot_date().to_string(),
        }
    }
}
