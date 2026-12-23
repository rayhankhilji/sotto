//! The target catalog (catalog/*.json at the repo root), embedded in the binary: which harness a prompt is for,
//! what it can do, which model it runs and how that model wants to be prompted, and the work types with the
//! specifics a specialist states. Every guidance line in the JSON cites research/targets or research/work-types.md;
//! this module only reads it. Parsed and compiled once, on first use.

use crate::contracts::{AgentKind, CompileMode, Intent, Scope, Target};
use crate::js;
use regex::Regex;
use serde::Deserialize;
use std::sync::LazyLock;

const TARGETS: &str = include_str!("../../../../catalog/targets.json");
const PROVIDERS: &str = include_str!("../../../../catalog/providers.json");
const MODELS: &str = include_str!("../../../../catalog/models.json");
const WORK_TYPES: &str = include_str!("../../../../catalog/work-types.json");

#[derive(Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(rename_all = "kebab-case")]
pub enum Layout {
    ClaudeXml,
    CodexMd,
    CursorMd,
    GeminiMd,
    GenericMd,
}

impl Layout {
    pub fn as_str(self) -> &'static str {
        match self {
            Layout::ClaudeXml => "claude-xml",
            Layout::CodexMd => "codex-md",
            Layout::CursorMd => "cursor-md",
            Layout::GeminiMd => "gemini-md",
            Layout::GenericMd => "generic-md",
        }
    }
}

#[derive(Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(rename_all = "kebab-case")]
pub enum FileRefs {
    Backtick,
    AtMention,
}

#[derive(Deserialize, Clone, Copy, Debug)]
#[serde(rename_all = "camelCase")]
pub struct Surface {
    pub repo_access: bool,
    pub runs_commands: bool,
    pub file_refs: FileRefs,
}

/// What the prompt asks the tool to hand back (research/targets/deliverables.md).
#[derive(Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(rename_all = "kebab-case")]
pub enum DeliverableKind {
    /// The change made in place, checks run.
    Repo,
    /// A branch from an unattended cloud run.
    PullRequest,
    /// Everything in the reply: the tool has no file tools.
    Reply,
    /// Built in an app builder's own project and preview.
    Builder,
}

#[derive(Deserialize, Clone, Copy, Debug)]
pub struct Capability {
    pub deliverable: DeliverableKind,
}

#[derive(Deserialize, Debug)]
#[serde(rename_all = "camelCase")]
pub struct Deliverable {
    pub id: String,
    pub text: String,
    pub covered_by: Vec<String>,
}

#[derive(Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum ProfileSource {
    Harness,
    Model,
}

#[derive(Deserialize, Debug)]
#[serde(rename_all = "camelCase")]
pub struct Harness {
    pub id: String,
    pub provider: Option<String>,
    pub legacy_agent: Option<String>,
    pub profile: Layout,
    pub profile_source: ProfileSource,
    pub surface: Surface,
    pub capability: Capability,
    pub default_model: Option<String>,
    /// Aliases the harness documents ("opus" in Claude Code), keyed by normalised alias.
    #[serde(default)]
    pub model_aliases: Option<ModelAliases>,
}

#[derive(Deserialize, Debug)]
pub struct ModelAliases {
    pub aliases: std::collections::HashMap<String, String>,
}

#[derive(Deserialize, Debug)]
pub struct Provider {
    pub id: String,
    pub layout: Layout,
    pub clauses: Vec<String>,
}

#[derive(Deserialize, Debug, Default)]
#[serde(rename_all = "camelCase")]
pub struct When {
    pub modes: Option<Vec<String>>,
    pub scopes: Option<Vec<Scope>>,
    #[serde(default)]
    pub needs_done_when: bool,
    #[serde(default)]
    pub needs_runs_commands: bool,
    #[serde(default)]
    pub changes_code: bool,
    /// Only for work that changes no code (research, writing).
    #[serde(default)]
    pub read_only: bool,
    /// Only when the main work type is one of these.
    pub work_types: Option<Vec<String>>,
}

#[derive(Deserialize, Debug)]
pub struct Clause {
    pub id: String,
    pub order: u32,
    pub when: When,
    pub text: String,
    /// Specialist suggestions this clause contradicts ("add a regression test" against "skip new tests").
    #[serde(default)]
    drops: Option<String>,
    #[serde(skip)]
    drops_re: Option<Regex>,
}

#[derive(Deserialize, Debug)]
#[serde(rename_all = "camelCase")]
pub struct Model {
    pub id: String,
    pub provider: String,
    #[serde(rename = "match")]
    pub pattern: String,
    #[serde(default)]
    pub clauses: Vec<String>,
    pub constraint_style: Option<String>,
    #[serde(default)]
    pub fallback: bool,
    #[serde(skip)]
    re: Option<Regex>,
}

impl Model {
    pub fn asks_before(&self) -> bool {
        self.constraint_style.as_deref() == Some("ask-before")
    }
}

#[derive(Deserialize, Debug, Default)]
pub struct WorkWhen {
    #[serde(default)]
    pub always: bool,
    pub missing: Option<Vec<String>>,
    pub present: Option<Vec<String>>,
}

impl WorkWhen {
    pub fn holds(&self, present: &[&str]) -> bool {
        if self.always {
            return true;
        }
        if let Some(missing) = &self.missing {
            return missing.iter().any(|m| !present.contains(&m.as_str()));
        }
        if let Some(want) = &self.present {
            return want.iter().all(|p| present.contains(&p.as_str()));
        }
        false
    }
}

#[derive(Deserialize, Debug)]
pub struct Cues {
    pub strong: Vec<String>,
    pub weak: Vec<String>,
}

#[derive(Deserialize, Debug)]
pub struct Specify {
    pub id: String,
    pub label: String,
    pub detect: Vec<String>,
}

#[derive(Deserialize, Debug)]
#[serde(rename_all = "camelCase")]
pub struct WorkClause {
    /// A repo the tool can open, stack not identified.
    pub text: String,
    /// A repo with an identified stack; defaults to `text`.
    pub known_stack: Option<String>,
    /// Nothing to look at (a chat, or no project yet); empty drops the clause.
    pub no_repo: String,
    pub when: WorkWhen,
}

/// What the tool can see of the user's project, which decides how a work clause is phrased.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ProjectView {
    /// No repo, or a tool that can't open it: the clause asks for sensible defaults, stated.
    NoRepo,
    /// A repo whose stack Sotto couldn't identify: defer to it, and say what was picked if it has nothing yet.
    UnknownStack,
    /// A repo with an identified stack: defer to it.
    KnownStack,
}

impl ProjectView {
    pub fn of(harness: &Harness, stack: Option<&[String]>) -> ProjectView {
        match stack {
            Some(_) if !harness.surface.repo_access => ProjectView::NoRepo,
            None => ProjectView::NoRepo,
            Some([]) => ProjectView::UnknownStack,
            Some(_) => ProjectView::KnownStack,
        }
    }
}

impl WorkClause {
    pub fn for_view(&self, view: ProjectView) -> &str {
        match view {
            ProjectView::NoRepo => &self.no_repo,
            ProjectView::UnknownStack => &self.text,
            ProjectView::KnownStack => self.known_stack.as_deref().unwrap_or(&self.text),
        }
    }
}

#[derive(Deserialize, Debug)]
pub struct WorkLine {
    pub text: String,
    pub when: WorkWhen,
}

#[derive(Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum Axis {
    Domain,
    Task,
    Context,
}

#[derive(Deserialize, Debug)]
#[serde(rename_all = "camelCase")]
pub struct WorkType {
    pub id: String,
    pub name: String,
    pub axis: Axis,
    pub changes_code: bool,
    pub cues: Cues,
    pub specify: Vec<Specify>,
    pub clauses: Vec<WorkClause>,
    pub done_when: Vec<WorkLine>,
    /// What a specialist would suggest; the extraction call picks the ones that fit this request.
    pub checklist: Vec<String>,
    /// The deliverable line for a tool without file tools, when this work isn't code.
    pub reply: Option<String>,
    #[serde(skip)]
    compiled: Compiled,
}

/// The work type's regexes, compiled once.
#[derive(Debug, Default)]
struct Compiled {
    strong: Vec<Regex>,
    weak: Vec<Regex>,
    specify: Vec<(String, Vec<Regex>)>,
}

impl WorkType {
    /// The specify ids the text already covers.
    pub fn present(&self, text: &str) -> Vec<&str> {
        let lower = text.to_lowercase();
        self.compiled
            .specify
            .iter()
            .filter(|(_, res)| res.iter().any(|re| re.is_match(&lower)))
            .map(|(id, _)| id.as_str())
            .collect()
    }

    /// What a specialist states that the text doesn't, as labels ("target frame rate").
    pub fn unstated(&self, text: &str) -> Vec<&str> {
        let present = self.present(text);
        self.specify.iter().filter(|s| !present.contains(&s.id.as_str())).map(|s| s.label.as_str()).collect()
    }
}

pub struct Catalog {
    pub harnesses: Vec<Harness>,
    pub deliverables: Vec<Deliverable>,
    pub providers: Vec<Provider>,
    pub clauses: Vec<Clause>,
    pub models: Vec<Model>,
    pub work_types: Vec<WorkType>,
    read_only: Vec<Regex>,
}

#[derive(Deserialize)]
struct TargetsFile {
    deliverables: Vec<Deliverable>,
    targets: Vec<Harness>,
}
#[derive(Deserialize)]
struct ProvidersFile {
    providers: Vec<Provider>,
}
#[derive(Deserialize)]
struct ModelsFile {
    clauses: Vec<Clause>,
    models: Vec<Model>,
}
#[derive(Deserialize)]
struct ReadOnlyCues {
    cues: Vec<String>,
}
#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct WorkTypesFile {
    read_only: ReadOnlyCues,
    work_types: Vec<WorkType>,
}

fn res(patterns: &[String]) -> Vec<Regex> {
    patterns.iter().map(|p| js::re(p)).collect()
}

static CATALOG: LazyLock<Catalog> = LazyLock::new(|| {
    let targets: TargetsFile = serde_json::from_str(TARGETS).expect("catalog/targets.json parses");
    let providers: ProvidersFile = serde_json::from_str(PROVIDERS).expect("catalog/providers.json parses");
    let mut models: ModelsFile = serde_json::from_str(MODELS).expect("catalog/models.json parses");
    let mut work: WorkTypesFile = serde_json::from_str(WORK_TYPES).expect("catalog/work-types.json parses");
    for m in &mut models.models {
        m.re = Some(js::re(&m.pattern));
    }
    models.clauses.sort_by_key(|c| c.order);
    for c in &mut models.clauses {
        c.drops_re = c.drops.as_deref().map(js::re);
    }
    for w in &mut work.work_types {
        w.compiled = Compiled {
            strong: res(&w.cues.strong),
            weak: res(&w.cues.weak),
            specify: w.specify.iter().map(|s| (s.id.clone(), res(&s.detect))).collect(),
        };
    }
    Catalog {
        harnesses: targets.targets,
        deliverables: targets.deliverables,
        providers: providers.providers,
        clauses: models.clauses,
        models: models.models,
        read_only: res(&work.read_only.cues),
        work_types: work.work_types,
    }
});

impl Catalog {
    /// Whether a rendered model clause contradicts this specialist suggestion, so it is left out.
    pub fn contradicts(&self, rendered: &[&str], suggestion: &str) -> bool {
        let lower = suggestion.to_lowercase();
        self.clauses
            .iter()
            .filter(|c| rendered.contains(&c.text.as_str()))
            .any(|c| c.drops_re.as_ref().is_some_and(|re| re.is_match(&lower)))
    }
}

pub fn catalog() -> &'static Catalog {
    &CATALOG
}

/// "anthropic/claude-sonnet-5.5[1m]" → "claude-sonnet-5-5".
pub fn normalise_model(model: &str) -> String {
    let lower = model.to_lowercase();
    let bare = lower.rsplit('/').next().unwrap_or("");
    let s = crate::js_re!(r"\[.*?\]").replace_all(bare, "");
    let s = crate::js_re!(r"[._:\s]+").replace_all(&s, "-");
    crate::js_re!(r"-+$").replace(&s, "").into_owned()
}

impl Catalog {
    pub fn harness(&self, id: &str) -> Option<&Harness> {
        self.harnesses.iter().find(|h| h.id == id)
    }

    /// The request asks for no code change ("tell me what you find before fixing anything").
    pub fn read_only(&self, text: &str) -> bool {
        let lower = text.to_lowercase();
        self.read_only.iter().any(|re| re.is_match(&lower))
    }

    pub fn work_type(&self, id: &str) -> Option<&WorkType> {
        self.work_types.iter().find(|w| w.id == id)
    }

    fn deliverable(&self, id: &str) -> Option<&Deliverable> {
        self.deliverables.iter().find(|d| d.id == id)
    }

    pub fn provider(&self, id: &str) -> Option<&Provider> {
        self.providers.iter().find(|p| p.id == id)
    }

    fn unknown_model(&self) -> &Model {
        self.models.iter().find(|m| m.id == "unknown").expect("catalog has an unknown model")
    }

    /// The first model whose pattern finds the normalised id.
    pub fn model(&self, id: &str) -> &Model {
        let m = normalise_model(id);
        self.models
            .iter()
            .find(|x| x.re.as_ref().is_some_and(|re| re.is_match(&m)))
            .unwrap_or_else(|| self.unknown_model())
    }

    /// The model a harness runs under a name it was given: an alias the harness documents ("opusplan" in Claude
    /// Code), `default` or `auto` (the harness default), else the id or label as named.
    pub fn model_in(&self, harness: &Harness, name: &str) -> &Model {
        let n = normalise_model(name);
        if n.is_empty() || n == "default" || n == "auto" {
            return self.default_model(harness);
        }
        match harness.model_aliases.as_ref().and_then(|a| a.aliases.get(&n)) {
            Some(id) => self.model(id),
            None => self.model(name),
        }
    }

    /// The model a harness runs when the request names none: its default, else its provider's family entry.
    pub fn default_model(&self, harness: &Harness) -> &Model {
        if let Some(id) = &harness.default_model {
            return self.model(id);
        }
        harness
            .provider
            .as_deref()
            .and_then(|p| self.models.iter().find(|m| m.fallback && m.provider == p))
            .unwrap_or_else(|| self.unknown_model())
    }
}

/// The target for a catalog harness id (`sotto --target grok-build-cli`): its five-id agent on the wire, the
/// harness beside it. The five original ids come back as plain agent targets.
pub fn target_for(id: &str) -> Option<Target> {
    if let Some(agent) = AgentKind::parse(id) {
        return Some(Target::agent(agent));
    }
    let h = catalog().harness(id)?;
    let agent = h.legacy_agent.as_deref().and_then(AgentKind::parse).unwrap_or(AgentKind::Other);
    Some(Target { harness: Some(h.id.clone()), ..Target::agent(agent) })
}

/// A request's target, resolved against the catalog.
pub struct Resolved {
    pub harness: &'static Harness,
    pub model: &'static Model,
    pub layout: Layout,
}

/// Harness: `target.harness` when the catalog knows it, else the five-id `agent` (each is a catalog id).
/// Model: the one named, else the harness default. Layout: the harness's own, or for a model-led harness
/// (an editor or app that runs whatever model the user picks) the model provider's.
pub fn resolve(target: &Target) -> Resolved {
    let c = catalog();
    let harness = target
        .harness
        .as_deref()
        .and_then(|h| c.harness(h))
        .or_else(|| c.harness(target.agent.as_str()))
        .expect("every AgentKind is a catalog target");
    let model = match target.model.as_deref().filter(|m| !m.is_empty()) {
        Some(m) => c.model_in(harness, m),
        None => c.default_model(harness),
    };
    let layout = match harness.profile_source {
        ProfileSource::Model if model.id != "unknown" => c.provider(&model.provider).map(|p| p.layout),
        _ => None,
    }
    .unwrap_or(harness.profile);
    Resolved { harness, model, layout }
}

impl Resolved {
    /// The model's scope, continuation and evidence clauses for this intent, in catalog order. Clauses that
    /// ask for command runs are left out where the harness can't run commands (a chat tab), and clauses about
    /// code changes where the work changes none (research, writing).
    pub fn clauses(
        &self,
        intent: &Intent,
        mode: CompileMode,
        changes_code: bool,
        work_type: Option<&str>,
    ) -> Vec<&'static str> {
        let c = catalog();
        let provider = c.provider(&self.model.provider).map(|p| p.clauses.as_slice()).unwrap_or_default();
        let mode = match mode {
            CompileMode::Followup => "followup",
            _ => "compile",
        };
        c.clauses
            .iter()
            .filter(|x| provider.contains(&x.id) || self.model.clauses.contains(&x.id))
            .filter(|x| {
                let w = &x.when;
                w.modes.as_ref().is_none_or(|m| m.iter().any(|m| m == mode))
                    && w.scopes.as_ref().is_none_or(|s| s.contains(&intent.scope))
                    && (!w.needs_done_when || !intent.done_when.is_empty())
                    && (!w.needs_runs_commands || self.harness.surface.runs_commands)
                    && (!w.changes_code || changes_code)
                    && (!w.read_only || !changes_code)
                    && w.work_types.as_ref().is_none_or(|ids| work_type.is_some_and(|t| ids.iter().any(|i| i == t)))
            })
            .map(|x| x.text.as_str())
            .collect()
    }

    /// What to hand back, given what the harness can do: the change made and checked in place, a pull request from
    /// an unattended run, everything in the reply for a chat, or the change built in an app builder. `None` when
    /// nothing needs saying (unclassified or read-only work in a tool that edits files) or a model clause already
    /// says it.
    pub fn deliverable(&self, work: &WorkGuidance, model_clauses: &[&str]) -> Option<&'static str> {
        let c = catalog();
        let id = match self.harness.capability.deliverable {
            DeliverableKind::Reply => {
                if let Some(reply) = work.reply {
                    return Some(reply);
                }
                // Code work gets the code deliverable; anything unclassified a neutral one that also fits prose.
                if work.work_type.is_some() && work.changes_code { "reply" } else { "reply-any" }
            }
            // A tool that edits files needs telling only for classified work that changes code: "make the change"
            // would be wrong for a question or a review.
            _ if !work.changes_code || work.work_type.is_none() => return None,
            DeliverableKind::Repo => "repo",
            DeliverableKind::PullRequest => "pull-request",
            DeliverableKind::Builder => "builder",
        };
        let d = c.deliverable(id)?;
        let covered = d
            .covered_by
            .iter()
            .filter_map(|id| c.clauses.iter().find(|x| x.id == *id))
            .any(|x| model_clauses.contains(&x.text.as_str()));
        (!covered).then_some(d.text.as_str())
    }
}

/// A work type needs one strong cue, or three weak ones.
pub const WORK_TYPE_THRESHOLD: usize = 3;

/// Scores every work type by its cues: a strong cue in the request adds 3, a weak one 1; a strong cue the repo's
/// stack matches adds 2 (its own tools say what the work is), a weak one 1. Highest first; on a tie the one with
/// more evidence in the request, then catalog order. The same scoring as catalog/catalog.ts.
pub fn score_work_types(text: &str, stack: &str) -> Vec<(&'static WorkType, usize)> {
    let lower = text.to_lowercase();
    let stack = stack.to_lowercase();
    let hits = |res: &[Regex], s: &str| if s.is_empty() { 0 } else { res.iter().filter(|re| re.is_match(s)).count() };
    let mut scored: Vec<(&WorkType, usize, usize)> = catalog()
        .work_types
        .iter()
        .map(|w| {
            let c = &w.compiled;
            let said = hits(&c.strong, &lower) * 3 + hits(&c.weak, &lower);
            (w, said + hits(&c.strong, &stack) * 2 + hits(&c.weak, &stack), said)
        })
        .filter(|(_, s, _)| *s >= WORK_TYPE_THRESHOLD)
        .collect();
    // On a tie, what the person said beats what the repo's stack suggests.
    scored.sort_by_key(|&(_, s, said)| std::cmp::Reverse((s, said)));
    scored.into_iter().map(|(w, s, _)| (w, s)).collect()
}

/// A second work type (the other axis) needs a strong cue and a weak one; a context modifier (production,
/// security) needs two strong cues. Lone cues add clauses that don't fit as often as ones that do. The exception
/// is a task said outright on a domain ("crashes" in an iOS app): a strong cue in the request is enough.
const SECOND_THRESHOLD: usize = 4;
const CONTEXT_THRESHOLD: usize = 6;

/// The work types a request is: the best match, the best of the other axis (a domain for a task, a task for a
/// domain), and any context modifier (production, security) with clear evidence.
pub fn work_types(text: &str, stack: &str, pinned: Option<&str>) -> Vec<&'static WorkType> {
    let scored = score_work_types(text, stack);
    let mut out: Vec<&WorkType> = Vec::new();
    let pinned = pinned.and_then(|id| catalog().work_types.iter().find(|w| w.id == id));
    let Some(first) = pinned.or_else(|| scored.first().map(|(w, _)| *w)) else { return out };
    out.push(first);
    // The other of domain and task: a game's bug fix gets both the game's and the bug fix's clauses.
    let said: Vec<_> = score_work_types(text, "").into_iter().map(|(w, _)| w.id.as_str()).collect();
    let strong_task =
        |w: &WorkType| first.axis == Axis::Domain && w.axis == Axis::Task && said.contains(&w.id.as_str());
    let second = scored.iter().find(|(w, s)| {
        (*s >= SECOND_THRESHOLD || strong_task(w))
            && w.axis != Axis::Context
            && w.axis != first.axis
            && w.id != first.id
    });
    if let Some((w, _)) = second {
        out.push(w);
    }
    for (w, _) in scored.iter().filter(|(w, s)| w.axis == Axis::Context && *s >= CONTEXT_THRESHOLD) {
        if !out.iter().any(|o| o.id == w.id) {
            out.push(w);
        }
    }
    out
}

/// What the renderer adds for the work types: clauses for specifics nobody stated, and checks that apply.
#[derive(Clone, Debug, PartialEq)]
pub struct WorkGuidance {
    pub work_type: Option<String>,
    /// false when the main work type changes no code (research, writing).
    pub changes_code: bool,
    pub clauses: Vec<String>,
    pub done_when: Vec<String>,
    /// The main work type's deliverable line for a tool without file tools, when the work isn't code.
    pub reply: Option<&'static str>,
}

impl Default for WorkGuidance {
    fn default() -> Self {
        WorkGuidance { work_type: None, changes_code: true, clauses: Vec::new(), done_when: Vec::new(), reply: None }
    }
}

/// `said` is what the person said plus what the intent wrote: a specific stated anywhere there needs no clause.
/// `view` is what the tool can see of the project, which picks each clause's phrasing.
pub fn work_guidance(types: &[&'static WorkType], said: &str, view: ProjectView) -> WorkGuidance {
    let mut g = WorkGuidance {
        work_type: types.first().map(|w| w.id.clone()),
        changes_code: types.first().is_none_or(|w| w.changes_code),
        reply: types.first().and_then(|w| w.reply.as_deref()),
        ..Default::default()
    };
    for w in types {
        let present = w.present(said);
        for x in w.clauses.iter().filter(|x| x.when.holds(&present)) {
            let text = x.for_view(view);
            if !text.is_empty() && !g.clauses.iter().any(|c| c == text) {
                g.clauses.push(text.to_string());
            }
        }
        for d in w.done_when.iter().filter(|d| d.when.holds(&present)) {
            g.done_when.push(d.text.clone());
        }
    }
    g
}

#[cfg(test)]
mod tests {
    use super::*;

    fn target(harness: Option<&str>, agent: AgentKind, model: Option<&str>) -> Target {
        Target { agent, model: model.map(String::from), harness: harness.map(String::from), work_type: None }
    }

    #[test]
    fn the_catalog_parses_and_every_agent_kind_is_a_target() {
        let c = catalog();
        assert!(c.harnesses.len() >= 70);
        for a in AgentKind::ALL {
            assert!(c.harness(a.as_str()).is_some(), "{}", a.as_str());
        }
        for h in &c.harnesses {
            if let Some(m) = &h.default_model {
                assert_eq!(c.model(m).id, *m, "{}", h.id);
            }
        }
    }

    #[test]
    fn models_resolve_like_the_typescript_catalog() {
        let c = catalog();
        for (id, want) in [
            ("anthropic/claude-sonnet-5.5[1m]", "claude-sonnet-5-5"),
            ("gpt-6", "gpt-6-astra"),
            ("gpt-6.2-astra", "gpt-6.2-astra"),
            ("deepseek/deepseek-v4.1-flash-1214", "deepseek-flash"),
            ("qwen/qwen3-coder", "qwen3-coder-plus"),
            ("kimi-for-coding", "kimi-k2.7-code"),
            ("llama3.3:70b", "llama"),
            ("something-new", "unknown"),
        ] {
            assert_eq!(c.model(id).id, want, "{id}");
        }
    }

    /// The same strings the TypeScript test checks: raw ids from sessions and configs, labels from model pickers.
    #[test]
    fn raw_ids_and_picker_labels_resolve_to_the_right_model() {
        let c = catalog();
        for (label, want) in [
            ("claude-opus-5-5-20261101", "claude-opus-5-5"),
            ("Opus 5.5", "claude-opus-5-5"),
            ("Claude Sonnet 5.5", "claude-sonnet-5-5"),
            ("us.anthropic.claude-haiku-5-5-v1:0", "claude-haiku-5-5"),
            ("Haiku 5.5", "claude-haiku-5-5"),
            ("Fable 5.2", "claude-fable-5-2"),
            ("gpt-6.3-codex", "gpt-6.3-astra"),
            ("GPT-6.3 Thinking", "gpt-6.3-astra"),
            ("GPT-6.2 Instant", "gpt-6.2-sol"),
            ("DeepSeek-V4", "deepseek-v4-pro"),
            ("deepseek-v4-flash", "deepseek-flash"),
            ("DeepSeek-V4.1-Flash", "deepseek-flash"),
            ("deepseek-reasoner", "deepseek-r"),
            ("DeepSeek R2", "deepseek-r"),
            ("Qwen3-Max", "qwen3.8-max"),
            ("qwen3-coder-480b-a35b-instruct", "qwen3-coder-plus"),
            ("Kimi K2.7", "kimi-k2.7-code"),
            ("GLM-5.4", "glm-5.4"),
            ("MiniMax-M4", "minimax-m4"),
            ("Grok 4.7", "grok-4.7"),
            ("Grok 4.6", "grok-4.6"),
            ("grok-4.5", "grok-4.5"),
            ("Grok 5", "grok"),
            ("Gemini 4 Carbon", "gemini-4-carbon"),
            ("SWE-1.6", "swe-1.6"),
        ] {
            assert_eq!(c.model(label).id, want, "{label}");
        }
    }

    /// Claude Code's documented aliases, Gemini CLI's tiers, Kimi Code's `kimi-code/` aliases; `default` and
    /// `auto` mean the harness default; an alias means nothing in a harness that doesn't document it.
    #[test]
    fn harness_aliases_resolve_in_their_own_harness() {
        let c = catalog();
        let on = |h: &str, m: &str| c.model_in(c.harness(h).unwrap(), m).id.as_str();
        for (alias, want) in [
            ("opus", "claude-opus-5-5"),
            ("opus[1m]", "claude-opus-5-5"),
            ("best", "claude-opus-5-5"),
            ("opusplan", "claude-opus-5-5"),
            ("opusplan[1m]", "claude-opus-5-5"),
            ("sonnet", "claude-sonnet-5-5"),
            ("sonnet[1m]", "claude-sonnet-5-5"),
            ("Haiku", "claude-haiku-5-5"),
            ("fable", "claude-fable-5-2"),
            ("default", "claude-opus-5-5"),
            ("claude-sonnet-5-5-20261001", "claude-sonnet-5-5"),
        ] {
            assert_eq!(on("claude-code", alias), want, "{alias}");
        }
        assert_eq!(on("gemini-cli", "pro"), "gemini");
        assert_eq!(on("gemini-cli", "flash-lite"), "gemini");
        assert_eq!(on("gemini-cli", "auto"), "gemini");
        assert_eq!(on("gemini-cli", "gemini-4-carbon"), "gemini-4-carbon");
        assert_eq!(on("kimi-code", "kimi-code/kimi-for-coding"), "kimi-k2.7-code");
        assert_eq!(on("grok-build-cli", "grok-build"), "grok-build");
        assert_eq!(on("codex", "default"), "gpt-6.2-sol");
        // Outside Claude Code "opus" is only the Claude family, and "pro" nothing at all.
        assert_eq!(on("opencode", "opus"), "claude");
        assert_eq!(on("codex", "pro"), "unknown");
        // Through resolve, as a request or the pack's model arrives.
        let r = resolve(&Target { model: Some("haiku".into()), ..target_for("claude-code").unwrap() });
        assert_eq!(r.model.id, "claude-haiku-5-5");
    }

    #[test]
    fn harness_ids_win_over_the_agent_and_old_ids_still_resolve() {
        let r = resolve(&target(Some("grok-build-cli"), AgentKind::Other, None));
        assert_eq!(r.harness.id, "grok-build-cli");
        assert_eq!(r.harness.surface.file_refs, FileRefs::AtMention);
        let r = resolve(&target(Some("no-such-tool"), AgentKind::Codex, None));
        assert_eq!((r.harness.id.as_str(), r.model.id.as_str()), ("codex", "gpt-6.2-sol"));
        let r = resolve(&target(None, AgentKind::GeminiCli, None));
        assert_eq!(r.model.id, "gemini");
        // A model-led editor takes its layout from the model's provider.
        let r = resolve(&target(Some("vscode"), AgentKind::Other, Some("claude-sonnet-5-5")));
        assert_eq!(r.layout, Layout::ClaudeXml);
        let r = resolve(&target(Some("vscode"), AgentKind::Other, None));
        assert_eq!(r.layout, Layout::GenericMd);
    }

    #[test]
    fn harness_ids_become_targets_with_their_wire_agent() {
        assert_eq!(target_for("codex"), Some(Target::agent(AgentKind::Codex)));
        let t = target_for("grok-build-web").unwrap();
        assert_eq!((t.agent, t.harness.as_deref()), (AgentKind::Cursor, Some("grok-build-web")));
        assert_eq!(target_for("deepseek-web").unwrap().agent, AgentKind::Other);
        assert_eq!(target_for("nope"), None);
    }

    #[test]
    fn work_types_follow_the_cues() {
        let ids = |t: &str, s: &str| work_types(t, s, None).iter().map(|w| w.id.as_str()).collect::<Vec<_>>();
        assert_eq!(ids("the player's jump feels floaty in the godot platformer", "")[0], "game");
        assert_eq!(ids("the notes app should work offline", "kotlin, android, jetpack compose")[0], "android-app");
        let prod = ids("rename the column in production, the app is live with customers", "rails, postgres");
        assert!(prod.contains(&"production-change"), "{prod:?}");
        assert!(ids("ok so", "").is_empty());
        assert_eq!(work_types("ok so", "", Some("cad"))[0].id, "cad");
    }

    #[test]
    fn work_clauses_only_cover_what_was_not_said() {
        let cad = catalog().work_types.iter().find(|w| w.id == "cad").unwrap();
        let said = work_guidance(&[cad], "a bracket in mm, 0.2 mm clearance, 3d printed", ProjectView::NoRepo);
        assert!(!said.clauses.iter().any(|c| c.contains("If units or tolerances")));
        let unsaid = work_guidance(&[cad], "a bracket for the shelf", ProjectView::NoRepo);
        assert!(unsaid.clauses.iter().any(|c| c.contains("If units or tolerances")));
    }
}

#[cfg(test)]
mod timing {
    /// `cargo test --release catalog_cost -- --ignored --nocapture`: what the catalog adds to a compile.
    #[test]
    #[ignore]
    fn catalog_cost() {
        use super::*;
        let t = std::time::Instant::now();
        let _ = catalog();
        println!("first use (parse and compile regexes): {:?}", t.elapsed());
        let target = Target { harness: Some("grok-build-cli".into()), ..Target::agent(AgentKind::Other) };
        let said =
            "the jump in the platformer feels floaty, make it snappier and add coyote time, it's in src/player.ts";
        let n = 1000;
        let t = std::time::Instant::now();
        for _ in 0..n {
            let r = resolve(&target);
            let types = work_types(said, "typescript, phaser", None);
            let g = work_guidance(&types, said, ProjectView::KnownStack);
            std::hint::black_box((r.layout, g));
        }
        println!("per compile (resolve, classify, guidance): {:?}", t.elapsed() / n);
    }
}
