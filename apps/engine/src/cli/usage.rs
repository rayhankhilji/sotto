//! Agent usage (apps/usage/RPC.md): the usage.* methods over one Tracker for the daemon's life, a timer that
//! sends usage.changed, usage.report (the Mac app's Usage page in one call), and Sotto's own usage log.

use super::daemon::{Failure, Write, invalid, json};
use super::runtime::Runtime;
use super::statusline;
use crate::contracts::{AgentKind, Llm, LlmRequest, LlmResponse, ProviderKind};
use crate::error::Error;
use crate::js;
use crate::providers::catalog::spec;
use jiff::ToSpan;
use jiff::civil::Date;
use serde_json::{Map, Value, json};
use sotto_usage::{
    Agent, Config, LimitStatus, Limits, SottoUsageEvent, Summary, SummaryRequest, Totals, Tracker, append_sotto_event,
};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, Instant};

pub const METHODS: [&str; 8] = [
    "usage.refresh",
    "usage.summary",
    "usage.limits",
    "usage.sources",
    "usage.report",
    "usage.statusline.status",
    "usage.statusline.install",
    "usage.statusline.uninstall",
];

/// The app polls its Usage page every 60 s; while it reads, look for new log lines every few seconds.
const READING_FOR: Duration = Duration::from_secs(120);
const READING_EVERY: Duration = Duration::from_secs(5);
const IDLE_EVERY: Duration = Duration::from_secs(60);
/// usage.report's period: the app asks for 7, 30 or 90 days.
const DAYS_MAX: u64 = 366;
/// Agents that keep no token counts in their logs: the app greys them out rather than estimating.
const WITHOUT_LOGS: [&str; 1] = ["cursor"];

fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

/// `<config dir>/usage`: Sotto's own usage log and the Claude status-line capture.
pub fn usage_dir(config_path: &str) -> PathBuf {
    Path::new(&crate::context::fs::dirname(config_path)).join("usage")
}

pub struct Usage {
    tracker: Mutex<Tracker>,
    last_read: Mutex<Option<Instant>>,
    watching: AtomicBool,
    stop: AtomicBool,
}

impl Usage {
    pub fn new(config: Config) -> Self {
        Usage {
            tracker: Mutex::new(Tracker::new(config)),
            last_read: Mutex::default(),
            watching: AtomicBool::new(false),
            stop: AtomicBool::new(false),
        }
    }

    /// The agents' own log locations from the environment; Sotto's files next to its config.
    pub fn for_runtime(runtime: &Runtime) -> Self {
        let mut config = Config::from_env();
        let dir = usage_dir(runtime.config_path());
        config.sotto_log = Some(dir.join("sotto.jsonl"));
        config.state_dir = Some(dir);
        Usage::new(config)
    }

    pub fn stop(&self) {
        self.stop.store(true, Ordering::SeqCst);
    }

    /// The tracker, with the opt-in Claude limits check following the config.
    fn tracker(&self, runtime: &Runtime) -> MutexGuard<'_, Tracker> {
        let mut tracker = lock(&self.tracker);
        let check = runtime.get_config().claude_limits_check();
        if tracker.config().claude_oauth_limits != check {
            tracker.set_claude_oauth_limits(check);
        }
        tracker
    }

    pub fn dispatch(
        self: &Arc<Self>,
        runtime: &Arc<Runtime>,
        write: &Write,
        method: &str,
        p: &Map<String, Value>,
    ) -> Option<Result<Value, Failure>> {
        if !METHODS.contains(&method) {
            return None;
        }
        *lock(&self.last_read) = Some(Instant::now());
        self.watch(runtime, write);
        Some(self.call(runtime, method, p))
    }

    fn call(&self, runtime: &Runtime, method: &str, p: &Map<String, Value>) -> Result<Value, Failure> {
        let claude = || statusline::Paths::for_env(runtime.env(), runtime.config_path());
        match method {
            "usage.refresh" => Ok(json(&self.tracker(runtime).refresh())),
            "usage.summary" => {
                let request: SummaryRequest = serde_json::from_value(Value::Object(p.clone()))
                    .map_err(|e| invalid(format!("usage.summary params: {e}.")))?;
                let mut tracker = self.tracker(runtime);
                tracker.refresh();
                Ok(json(&tracker.summary(&request).map_err(Failure::Usage)?))
            }
            "usage.limits" => {
                let mut tracker = self.tracker(runtime);
                tracker.refresh();
                Ok(json(&tracker.limits()))
            }
            "usage.sources" => {
                let mut tracker = self.tracker(runtime);
                tracker.refresh();
                Ok(json(&tracker.sources()))
            }
            "usage.report" => {
                let days = match p.get("days").and_then(Value::as_f64) {
                    Some(n) if n.fract() == 0.0 && (1.0..=DAYS_MAX as f64).contains(&n) => n as i64,
                    _ => return Err(invalid(format!("days must be a whole number from 1 to {DAYS_MAX}."))),
                };
                let today = jiff::Timestamp::now().to_zoned_datetime(jiff::tz::TimeZone::system()).date();
                let since = today.checked_sub((days - 1).days()).map_err(|e| Error::Other(e.to_string()))?;
                let request = SummaryRequest {
                    since: Some(since.to_string()),
                    until: Some(today.to_string()),
                    ..Default::default()
                };
                let mut tracker = self.tracker(runtime);
                tracker.refresh();
                let summary = tracker.summary(&request).map_err(Failure::Usage)?;
                Ok(report(&summary, &tracker.limits(), since, today))
            }
            "usage.statusline.status" => Ok(statusline::status(&claude())?),
            "usage.statusline.install" => Ok(statusline::install(&claude(), &statusline::own_path())?),
            "usage.statusline.uninstall" => Ok(statusline::uninstall(&claude())?),
            _ => Err(invalid(format!("Unknown method \"{method}\"."))),
        }
    }

    /// Started by the first usage call, so a daemon whose app never shows usage never reads the logs.
    fn watch(self: &Arc<Self>, runtime: &Arc<Runtime>, write: &Write) {
        if self.watching.swap(true, Ordering::SeqCst) {
            return;
        }
        let (usage, runtime, write) = (self.clone(), runtime.clone(), write.clone());
        std::thread::spawn(move || {
            let mut last = Instant::now();
            while !usage.stop.load(Ordering::SeqCst) {
                std::thread::sleep(Duration::from_secs(1));
                let reading = lock(&usage.last_read).is_some_and(|at| at.elapsed() < READING_FOR);
                if last.elapsed() < if reading { READING_EVERY } else { IDLE_EVERY } {
                    continue;
                }
                last = Instant::now();
                let refreshed = usage.tracker(&runtime).refresh();
                if refreshed.changed && !usage.stop.load(Ordering::SeqCst) {
                    let params = json!({ "generation": refreshed.generation });
                    write(&json!({ "jsonrpc": "2.0", "method": "usage.changed", "params": params }).to_string());
                }
            }
        });
    }
}

/// apps/usage/RPC.md, "Mapping to the app's TokenUsage.Report".
fn report(summary: &Summary, limits: &Limits, since: Date, today: Date) -> Value {
    // Null when nothing could be priced: the app shows no cost rather than $0.00.
    let cost = |t: &Totals| {
        if t.requests > 0 && t.unpriced_requests == t.requests { Value::Null } else { json!(t.cost_usd) }
    };
    let mut daily = Vec::new();
    let mut day = since;
    while day <= today {
        let date = day.to_string();
        daily.push(match summary.days.iter().find(|d| d.date == date) {
            Some(d) => json!({
                "date": date,
                "tokens": d.totals.total_tokens,
                "cost": cost(&d.totals),
                "topSpender": d.agents.first().map(|a| a.agent.id()),
            }),
            None => json!({ "date": date, "tokens": 0, "cost": null, "topSpender": null }),
        });
        let Ok(next) = day.tomorrow() else { break };
        day = next;
    }
    let agents: Vec<Value> = summary
        .agents
        .iter()
        .map(|a| json!({ "spender": a.agent.id(), "tokens": a.totals.total_tokens, "cost": cost(&a.totals) }))
        .collect();
    let projects: Vec<Value> = summary
        .projects
        .iter()
        .filter_map(|p| {
            // Sotto is a spender, not an agent the project stack can show.
            let agents: Vec<&str> = p.agents.iter().filter(|a| **a != Agent::Sotto).map(|a| a.id()).collect();
            Some(json!({ "name": p.name.as_ref()?, "agents": agents, "tokens": p.totals.total_tokens }))
        })
        .collect();
    let plans: Vec<Value> = [("claude", Agent::ClaudeCode), ("chatgpt", Agent::Codex)]
        .into_iter()
        .filter_map(|(service, agent)| {
            let p = limits.providers.iter().find(|p| p.agent == agent)?;
            let windows = matches!(p.status, LimitStatus::Available | LimitStatus::Stale).then(|| {
                p.meters
                    .iter()
                    .filter_map(|m| {
                        let kind = match m.id.as_str() {
                            "five-hour" => "session",
                            "weekly" => "week",
                            _ => return None,
                        };
                        // A window that reset since the reading has no known reset time yet.
                        let resets = m.resets_at.clone().unwrap_or_default();
                        Some(json!({ "kind": kind, "used": m.used_percent / 100.0, "resetsAt": resets }))
                    })
                    .collect::<Vec<_>>()
            });
            Some(json!({
                "service": service,
                "name": p.plan,
                "windows": windows,
                "status": json(&p.status),
                "reason": p.reason,
                "message": p.message,
                "observedAt": p.observed_at,
            }))
        })
        .collect();
    json!({ "plans": plans, "daily": daily, "agents": agents, "projects": projects, "withoutLogs": WITHOUT_LOGS })
}

/// A model whose calls are appended to Sotto's usage log (counts and metadata only, never text).
pub struct Logged {
    pub inner: Box<dyn Llm>,
    pub log: PathBuf,
    /// What the call was for: compile, check.
    pub kind: &'static str,
    pub provider: ProviderKind,
    pub model: String,
    pub target: Option<AgentKind>,
    pub project: Option<String>,
}

impl Llm for Logged {
    fn id(&self) -> String {
        self.inner.id()
    }

    fn complete(&self, request: &LlmRequest) -> Result<LlmResponse, Error> {
        let response = self.inner.complete(request)?;
        if let Some(usage) = &response.usage {
            let event = SottoUsageEvent {
                v: 1,
                ts: js::iso_time(js::now_ms()),
                kind: self.kind.into(),
                model: self.model.clone(),
                provider: Some(self.provider.as_str().into()),
                input_tokens: usage.input_tokens,
                output_tokens: usage.output_tokens,
                // A model on this machine costs nothing; hosted ones are priced from the snapshot.
                cost_usd: spec(self.provider).local.then_some(0.0),
                target: self.target.map(|a| a.as_str().into()),
                project: self.project.clone(),
                ..Default::default()
            };
            if let Err(e) = append_sotto_event(&self.log, &event) {
                eprintln!("[sotto] Couldn't write the usage log {}: {e}", self.log.display());
            }
        }
        Ok(response)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::contracts::Usage as Tokens;

    fn temp(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("sotto-usage-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    struct Fixed(Option<Tokens>);

    impl Llm for Fixed {
        fn id(&self) -> String {
            "openrouter/vendor/model".into()
        }
        fn complete(&self, _: &LlmRequest) -> Result<LlmResponse, Error> {
            Ok(LlmResponse { text: "{}".into(), usage: self.0, ms: 1 })
        }
    }

    fn request() -> LlmRequest {
        LlmRequest {
            system: String::new(),
            messages: Vec::new(),
            json_schema: None,
            max_tokens: None,
            temperature: None,
            cancel: None,
            cache_prefix: None,
        }
    }

    #[test]
    fn model_calls_append_to_the_log_the_tracker_reads() {
        let home = temp("log");
        let mut config = Config::for_home(&home);
        let log = home.join(".config/sotto/usage/sotto.jsonl");
        let logged = |usage: Option<Tokens>, provider: ProviderKind| Logged {
            inner: Box::new(Fixed(usage)),
            log: log.clone(),
            kind: "compile",
            provider,
            model: "vendor/model".into(),
            target: Some(AgentKind::Codex),
            project: Some("/code/shader".into()),
        };
        let tokens = Tokens { input_tokens: 1200, output_tokens: 300 };
        logged(Some(tokens), ProviderKind::Openrouter).complete(&request()).unwrap();
        logged(Some(tokens), ProviderKind::Ollama).complete(&request()).unwrap();
        logged(None, ProviderKind::Openrouter).complete(&request()).unwrap();

        let text = std::fs::read_to_string(&log).unwrap();
        let lines: Vec<Value> = text.lines().map(|l| serde_json::from_str(l).unwrap()).collect();
        assert_eq!(lines.len(), 2, "a call without counts writes nothing");
        assert_eq!(lines[0]["model"], "vendor/model");
        assert_eq!(lines[0]["provider"], "openrouter");
        assert_eq!(lines[0]["target"], "codex");
        assert_eq!(lines[0]["project"], "/code/shader");
        assert_eq!(lines[0].get("costUsd"), None);
        assert_eq!(lines[1]["costUsd"], 0.0);

        config.claude_dirs.clear();
        let mut tracker = Tracker::new(config);
        tracker.refresh();
        let summary = tracker.summary(&SummaryRequest { range: Some("all".into()), ..Default::default() }).unwrap();
        assert_eq!(summary.totals.requests, 2);
        assert_eq!(summary.totals.tokens.input, 2400);
        assert_eq!(summary.agents[0].agent, Agent::Sotto);
        let _ = std::fs::remove_dir_all(home);
    }

    #[test]
    fn the_report_fills_every_day_and_maps_plans_to_the_app() {
        let home = temp("report");
        let log = home.join(".config/sotto/usage/sotto.jsonl");
        let line = |ts: &str, model: &str, project: &str| {
            let event = SottoUsageEvent {
                v: 1,
                ts: ts.into(),
                kind: "compile".into(),
                model: model.into(),
                input_tokens: 1000,
                output_tokens: 100,
                project: Some(project.into()),
                ..Default::default()
            };
            append_sotto_event(&log, &event).unwrap();
        };
        line("2026-12-14T12:00:00.000Z", "not-a-priced-model", "/code/api");
        line("2026-12-16T12:00:00.000Z", "not-a-priced-model", "/code/api");
        let codex = home.join(".codex/sessions/2026/12/16");
        std::fs::create_dir_all(&codex).unwrap();
        let mut tracker = Tracker::new(Config::for_home(&home));
        tracker.refresh();
        let (since, today) = (jiff::civil::date(2026, 12, 10), jiff::civil::date(2026, 12, 16));
        let request = SummaryRequest {
            since: Some(since.to_string()),
            until: Some(today.to_string()),
            timezone: Some("UTC".into()),
            ..Default::default()
        };
        let summary = tracker.summary(&request).unwrap();
        let report = report(&summary, &tracker.limits(), since, today);

        let daily = report["daily"].as_array().unwrap();
        assert_eq!(daily.len(), 7);
        assert_eq!(daily[0], json!({ "date": "2026-12-10", "tokens": 0, "cost": null, "topSpender": null }));
        assert_eq!(daily[4]["tokens"], 1100);
        assert_eq!(daily[4]["cost"], Value::Null, "an unpriced model has no cost, not $0");
        assert_eq!(daily[4]["topSpender"], "sotto");
        assert_eq!(daily[6]["date"], "2026-12-16");
        assert_eq!(report["agents"], json!([{ "spender": "sotto", "tokens": 2200, "cost": null }]));
        assert_eq!(report["projects"], json!([{ "name": "api", "agents": [], "tokens": 2200 }]));
        assert_eq!(report["withoutLogs"], json!(["cursor"]));

        let plans = report["plans"].as_array().unwrap();
        assert_eq!(plans.len(), 2);
        assert_eq!(plans[0]["service"], "claude");
        assert_eq!(plans[0]["status"], "unavailable");
        assert_eq!(plans[0]["reason"], "statusline-not-captured");
        assert_eq!(plans[0]["windows"], Value::Null);
        assert_eq!(plans[1]["service"], "chatgpt");
        assert!(plans[1]["message"].as_str().unwrap().contains("Codex"));
        let _ = std::fs::remove_dir_all(home);
    }

    #[test]
    fn statusline_meters_become_session_and_week_windows() {
        let home = temp("windows");
        let state = home.join(".config/sotto/usage");
        let now = js::now_ms();
        let resets = now / 1000 + 3600;
        let payload = json!({ "rate_limits": {
            "five_hour": { "used_percentage": 25.0, "resets_at": resets },
            "seven_day": { "used_percentage": 41.0, "resets_at": resets + 86_400 },
        }});
        assert!(sotto_usage::capture_statusline(payload.to_string().as_bytes(), &state, now).unwrap());
        let mut tracker = Tracker::new(Config::for_home(&home));
        tracker.refresh();
        let today = jiff::Timestamp::now().to_zoned_datetime(jiff::tz::TimeZone::system()).date();
        let summary = tracker.summary(&SummaryRequest { range: Some("today".into()), ..Default::default() }).unwrap();
        let report = report(&summary, &tracker.limits(), today, today);
        let claude = &report["plans"][0];
        assert_eq!(claude["status"], "available");
        let windows = claude["windows"].as_array().unwrap();
        assert_eq!(windows[0]["kind"], "session");
        assert_eq!(windows[0]["used"], 0.25);
        assert_eq!(windows[1]["kind"], "week");
        assert_eq!(windows[1]["used"], 0.41);
        assert!(windows[0]["resetsAt"].as_str().unwrap().ends_with('Z'));
        let _ = std::fs::remove_dir_all(home);
    }
}
