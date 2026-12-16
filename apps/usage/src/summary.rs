//! `usage.summary`: totals by day, agent, project and model over a local-date range.

use std::collections::HashMap;

use jiff::civil::Date;
use jiff::tz::TimeZone;
use jiff::{Timestamp, ToSpan};
use serde::{Deserialize, Serialize};

use crate::error::UsageError;
use crate::pricing;
use crate::record::{Agent, Record, Sym};
use crate::scan::Store;
use crate::tokens::Tokens;

/// Parameters of `usage.summary`. All fields are optional.
#[derive(Clone, Debug, Default, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct SummaryRequest {
    /// `today`, `7d`, `30d`, `month` (this calendar month) or `all`. Ignored when `since` or
    /// `until` is given. Default `30d`.
    pub range: Option<String>,
    /// First local date, inclusive, `YYYY-MM-DD`.
    pub since: Option<String>,
    /// Last local date, inclusive, `YYYY-MM-DD`.
    pub until: Option<String>,
    /// IANA zone (or a fixed offset such as `-08:00`) for day boundaries. Default: the system zone.
    pub timezone: Option<String>,
    /// Only these agents. Default: all.
    pub agents: Option<Vec<Agent>>,
    /// Only this project path.
    pub project: Option<String>,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Totals {
    #[serde(flatten)]
    pub tokens: Tokens,
    pub total_tokens: u64,
    /// USD at API list prices (for subscription plans: what the usage would have cost on the API).
    pub cost_usd: f64,
    pub requests: u64,
    /// Requests whose model has no price in the snapshot; their tokens count, their cost is 0.
    pub unpriced_requests: u64,
}

impl Totals {
    fn add(&mut self, record: &Record) {
        self.tokens.add(&record.tokens);
        self.total_tokens = self.tokens.total();
        self.cost_usd += record.cost;
        self.requests += 1;
        self.unpriced_requests += u64::from(!record.priced);
    }
}

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct AgentTotals {
    pub agent: Agent,
    #[serde(flatten)]
    pub totals: Totals,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DayRow {
    /// Local date, `YYYY-MM-DD`.
    pub date: String,
    #[serde(flatten)]
    pub totals: Totals,
    /// The same day split by agent, largest cost first.
    pub agents: Vec<AgentTotals>,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ProjectRow {
    /// Absolute path when the agent logged one; `null` when the project is unknown.
    pub path: Option<String>,
    /// Last path component, for display; `null` when unknown.
    pub name: Option<String>,
    #[serde(flatten)]
    pub totals: Totals,
    pub agents: Vec<Agent>,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ModelRow {
    pub model: String,
    pub agent: Agent,
    #[serde(flatten)]
    pub totals: Totals,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RangeInfo {
    /// Resolved first date, or `null` for "since the oldest record".
    pub since: Option<String>,
    pub until: Option<String>,
    pub timezone: String,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PricingInfo {
    pub source: &'static str,
    /// Date of the embedded price snapshot.
    pub snapshot: String,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Summary {
    pub range: RangeInfo,
    pub totals: Totals,
    /// Days with usage, oldest first.
    pub days: Vec<DayRow>,
    /// Largest cost first.
    pub agents: Vec<AgentTotals>,
    pub projects: Vec<ProjectRow>,
    pub models: Vec<ModelRow>,
    pub pricing: PricingInfo,
    pub generation: u64,
}

/// `+05:30` / `-08:00` → a fixed-offset zone.
fn fixed_offset(name: &str) -> Option<TimeZone> {
    let (sign, rest) = match name.as_bytes().first()? {
        b'+' => (1, &name[1..]),
        b'-' => (-1, &name[1..]),
        _ => return None,
    };
    let (hours, minutes) = rest.split_once(':').unwrap_or((rest, "0"));
    let seconds = sign * (hours.parse::<i32>().ok()? * 3600 + minutes.parse::<i32>().ok()? * 60);
    jiff::tz::Offset::from_seconds(seconds).ok().map(TimeZone::fixed)
}

pub(crate) fn resolve_zone(name: Option<&str>) -> Result<(TimeZone, String), UsageError> {
    let Some(name) = name.map(str::trim).filter(|n| !n.is_empty()) else {
        let tz = TimeZone::system();
        let name = tz.iana_name().unwrap_or("UTC").to_string();
        return Ok((tz, name));
    };
    if let Some(tz) = fixed_offset(name) {
        return Ok((tz, name.to_string()));
    }
    TimeZone::get(name)
        .map(|tz| (tz, name.to_string()))
        .map_err(|_| {
            UsageError::invalid(
                format!("Unknown time zone \"{name}\"."),
                "Use an IANA name such as Europe/London or an offset such as -08:00, or leave it out for the system zone.",
            )
        })
}

fn parse_date(field: &str, value: &str) -> Result<Date, UsageError> {
    value.trim().parse::<Date>().map_err(|_| {
        UsageError::invalid(
            format!("{field} \"{value}\" isn't a date."),
            "Use YYYY-MM-DD, for example 2026-12-01.",
        )
    })
}

/// Days since 1970-01-01 of a local civil date.
fn day_number(date: Date) -> i64 {
    let epoch = Date::constant(1970, 1, 1);
    i64::from(epoch.until(date).map_or(0, |span| span.get_days()))
}

fn day_date(day: i64) -> String {
    Date::constant(1970, 1, 1)
        .checked_add(day.days())
        .map_or_else(|_| String::new(), |date| date.to_string())
}

/// Maps Unix milliseconds to a local day number, caching the zone offset per UTC hour.
pub(crate) struct DayMapper<'a> {
    tz: &'a TimeZone,
    cache: HashMap<i64, i64>,
}

impl<'a> DayMapper<'a> {
    pub(crate) fn new(tz: &'a TimeZone) -> Self {
        Self {
            tz,
            cache: HashMap::new(),
        }
    }

    pub(crate) fn day(&mut self, ts_ms: i64) -> i64 {
        let secs = ts_ms.div_euclid(1000);
        let hour = secs.div_euclid(3600);
        let tz = self.tz;
        let offset = *self.cache.entry(hour).or_insert_with(|| {
            Timestamp::from_second(hour * 3600).map_or(0, |ts| i64::from(tz.to_offset(ts).seconds()))
        });
        (secs + offset).div_euclid(86_400)
    }
}

pub(crate) fn summarize(
    store: &Store,
    request: &SummaryRequest,
    now: Timestamp,
) -> Result<Summary, UsageError> {
    let (tz, zone_name) = resolve_zone(request.timezone.as_deref())?;
    let today = now.to_zoned_datetime(tz.clone()).date();
    let (since, until) = if request.since.is_some() || request.until.is_some() {
        let since = request
            .since
            .as_deref()
            .map(|v| parse_date("since", v))
            .transpose()?;
        let until = request
            .until
            .as_deref()
            .map(|v| parse_date("until", v))
            .transpose()?;
        (since, until)
    } else {
        let back = |days: i64| today.checked_sub(days.days()).ok();
        match request.range.as_deref().unwrap_or("30d") {
            "today" => (Some(today), Some(today)),
            "7d" => (back(6), Some(today)),
            "30d" => (back(29), Some(today)),
            "month" => (Some(today.first_of_month()), Some(today)),
            "all" => (None, None),
            other => {
                return Err(UsageError::invalid(
                    format!("Unknown range \"{other}\"."),
                    "Use today, 7d, 30d, month or all, or give since/until dates.",
                ));
            }
        }
    };
    if let (Some(since), Some(until)) = (since, until)
        && since > until
    {
        return Err(UsageError::invalid(
            "since is after until.".to_string(),
            "Swap the dates.",
        ));
    }
    let since_day = since.map(day_number);
    let until_day = until.map(day_number);
    let project_filter: Option<Sym> = match &request.project {
        Some(path) => match store.names_lookup(path) {
            Some(sym) => Some(sym),
            None => Some(Sym::MAX),
        },
        None => None,
    };

    let mut mapper = DayMapper::new(&tz);
    let mut totals = Totals::default();
    let mut days: HashMap<i64, [Totals; 4]> = HashMap::new();
    let mut agents = [Totals::default(); 4];
    let mut projects: HashMap<Sym, (Totals, [bool; 4])> = HashMap::new();
    let mut models: HashMap<(Sym, Agent), Totals> = HashMap::new();
    for agent in Agent::ALL {
        if request.agents.as_ref().is_some_and(|only| !only.contains(&agent)) {
            continue;
        }
        for record in &store.records(agent).records {
            if project_filter.is_some_and(|p| p != record.project) {
                continue;
            }
            let day = mapper.day(record.ts);
            if since_day.is_some_and(|s| day < s) || until_day.is_some_and(|u| day > u) {
                continue;
            }
            totals.add(record);
            days.entry(day).or_default()[agent.index()].add(record);
            agents[agent.index()].add(record);
            let project = projects.entry(record.project).or_default();
            project.0.add(record);
            project.1[agent.index()] = true;
            models.entry((record.model, agent)).or_default().add(record);
        }
    }

    let by_cost = |a: &Totals, b: &Totals| {
        b.cost_usd
            .total_cmp(&a.cost_usd)
            .then(b.total_tokens.cmp(&a.total_tokens))
    };
    let agent_rows = |split: &[Totals; 4]| {
        let mut rows: Vec<AgentTotals> = Agent::ALL
            .iter()
            .filter(|agent| split[agent.index()].requests > 0)
            .map(|&agent| AgentTotals {
                agent,
                totals: split[agent.index()],
            })
            .collect();
        rows.sort_by(|a, b| by_cost(&a.totals, &b.totals));
        rows
    };
    let mut day_rows: Vec<(i64, DayRow)> = days
        .into_iter()
        .map(|(day, split)| {
            let mut day_totals = Totals::default();
            for t in &split {
                day_totals.tokens.add(&t.tokens);
                day_totals.cost_usd += t.cost_usd;
                day_totals.requests += t.requests;
                day_totals.unpriced_requests += t.unpriced_requests;
            }
            day_totals.total_tokens = day_totals.tokens.total();
            let row = DayRow {
                date: day_date(day),
                totals: day_totals,
                agents: agent_rows(&split),
            };
            (day, row)
        })
        .collect();
    day_rows.sort_by_key(|(day, _)| *day);

    let mut project_rows: Vec<ProjectRow> = projects
        .into_iter()
        .map(|(sym, (totals, seen))| {
            let path = store.names.name(sym);
            let known = !path.is_empty();
            ProjectRow {
                path: known.then(|| path.to_string()),
                name: known.then(|| project_name(path)),
                totals,
                agents: Agent::ALL.into_iter().filter(|a| seen[a.index()]).collect(),
            }
        })
        .collect();
    project_rows.sort_by(|a, b| by_cost(&a.totals, &b.totals));
    let mut model_rows: Vec<ModelRow> = models
        .into_iter()
        .map(|((sym, agent), totals)| ModelRow {
            model: store.names.name(sym).to_string(),
            agent,
            totals,
        })
        .collect();
    model_rows.sort_by(|a, b| by_cost(&a.totals, &b.totals));

    Ok(Summary {
        range: RangeInfo {
            since: since.map(|d| d.to_string()),
            until: until.map(|d| d.to_string()),
            timezone: zone_name,
        },
        totals,
        days: day_rows.into_iter().map(|(_, row)| row).collect(),
        agents: agent_rows(&agents),
        projects: project_rows,
        models: model_rows,
        pricing: PricingInfo {
            source: "LiteLLM model_prices_and_context_window.json",
            snapshot: pricing::snapshot_date().to_string(),
        },
        generation: store.generation,
    })
}

/// `/Users/me/code/sotto` → `sotto`. Claude's encoded fallback (`-Users-me-code-sotto`) stays whole.
pub(crate) fn project_name(path: &str) -> String {
    path.trim_end_matches(['/', '\\'])
        .rsplit(['/', '\\'])
        .next()
        .filter(|name| !name.is_empty())
        .unwrap_or(path)
        .to_string()
}
