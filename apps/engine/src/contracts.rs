//! The shapes shared by every part of the engine and by the Mac app (packages/contracts, mirrored in
//! apps/mac/Sources/SottoKit/RPC). Field order follows the order the TypeScript engine wrote them in.

use crate::cancel::Cancel;
use crate::error::Error;
use indexmap::IndexMap;
use serde::{Deserialize, Serialize};
use serde_json::Value;

#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq, Hash)]
#[serde(rename_all = "kebab-case")]
pub enum AgentKind {
    ClaudeCode,
    Codex,
    Cursor,
    GeminiCli,
    Other,
}

impl AgentKind {
    pub const ALL: [AgentKind; 5] = [Self::ClaudeCode, Self::Codex, Self::Cursor, Self::GeminiCli, Self::Other];

    pub fn as_str(self) -> &'static str {
        match self {
            Self::ClaudeCode => "claude-code",
            Self::Codex => "codex",
            Self::Cursor => "cursor",
            Self::GeminiCli => "gemini-cli",
            Self::Other => "other",
        }
    }

    pub fn parse(s: &str) -> Option<Self> {
        Self::ALL.into_iter().find(|a| a.as_str() == s)
    }
}

#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct ContextPack {
    #[serde(default)]
    pub gathered_at: String,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub app: Option<AppContext>,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub selection: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub repo: Option<RepoContext>,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub session: Option<SessionContext>,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub issues: Option<Vec<IssueRef>>,
    // ── Pack v2 (rich context). Absent unless rich context is on; the TypeScript engine never wrote them. ──
    /// 2 when the fields below were gathered.
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub version: Option<u32>,
    /// Which project the pack is about, how it was identified and how sure we are.
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub project: Option<ProjectPick>,
    /// The browser tab the user is speaking into, kept so the ramble can settle the project at compile time.
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub page: Option<PageRef>,
    /// Code tied to what the user said: the best files, each with its relevant definitions.
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub code: Option<Vec<CodeRef>>,
    /// Files changed recently (uncommitted first, then recent commits), newest first.
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub changes: Option<Vec<ChangeRef>>,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub github: Option<GitHubContext>,
    /// What was left out and why, in plain words ("No repo context: the tab didn't say which project.").
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub notes: Option<Vec<String>>,
    /// The model the user's agent is running, read from its own local files. The compiler tunes the prompt for
    /// it when the request names no model.
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub model: Option<ModelPick>,
    // ── Project brain (see the block after IssueKind). ──
    /// What the project is, its parts, its real check commands and its conventions; built without a model call
    /// and cached per repo.
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub brief: Option<ProjectBrief>,
    /// The user's earlier requests in this project and what came of them, newest first (at most 8).
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub memory: Option<Vec<MemoryItem>>,
    /// Definitions and call sites of what the ramble names, found at compile time (`context::research`).
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub research: Option<Vec<CodeHit>>,
    /// Fields from a newer gatherer this build doesn't model yet, kept so the compiler
    /// can read them by name and a round trip loses nothing.
    #[serde(flatten, default, skip_serializing_if = "serde_json::Map::is_empty")]
    pub newer: serde_json::Map<String, serde_json::Value>,
}

#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum ModelSource {
    /// The agent's latest reply in this project's session transcript.
    Session,
    /// Claude Code's status line, captured when the user routed it through Sotto.
    Statusline,
    /// The agent's settings or config file.
    Config,
    /// Nothing local said: the harness's default from the catalog.
    Default,
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct ModelPick {
    /// The model id as the agent wrote it ("claude-opus-5-5", "gpt-6.2-sol", "anthropic/claude-sonnet-5-5").
    pub id: String,
    pub source: ModelSource,
    /// The catalog harness the model was read for; the compiler uses it only for that harness.
    pub harness: String,
    /// When the signal was written (the reply, the status line, the file's mtime), ISO 8601.
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub observed_at: Option<String>,
}

#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
pub struct PageRef {
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub url: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub title: Option<String>,
    /// "owner/repo" as the page itself shows it (the repo button beside an agent's composer on claude.ai/code,
    /// chatgpt.com/codex, Devin or Jules), when the app could read it. Those addresses and titles don't name it.
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub repo: Option<String>,
}

#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum ProjectSource {
    /// The terminal's (or integrated terminal's) working directory.
    Cwd,
    /// The editor's window title, matched to a workspace it has open.
    Editor,
    /// A browser tab: its address, title and the ramble, matched to the user's recent projects.
    Browser,
    /// The user chose it.
    User,
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct ProjectPick {
    pub name: String,
    /// The local clone; absent for a GitHub repo with no clone on this Mac.
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub root: Option<String>,
    /// "owner/repo" when the project lives on GitHub.
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub github: Option<String>,
    pub source: ProjectSource,
    /// 0 to 1. Below the threshold the pack carries no repo context (`used` is false).
    pub confidence: f64,
    /// Whether the pack's repo context is this project.
    pub used: bool,
    /// Why, in a few words: "cwd", "tab title names sotto-app", "most recent project (2 h ago)".
    pub reason: String,
    /// The next best candidates, for a "Not this project?" menu.
    #[serde(skip_serializing_if = "Vec::is_empty", default)]
    pub alternatives: Vec<ProjectAlt>,
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct ProjectAlt {
    pub name: String,
    pub root: String,
    pub confidence: f64,
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct CodeRef {
    /// Relative to the repo root.
    pub path: String,
    /// Why it was picked: "named", "defines AuthMiddleware", "failing check", "changed (uncommitted)".
    pub why: Vec<String>,
    /// The definitions and lines that matched, redacted and trimmed.
    #[serde(skip_serializing_if = "Vec::is_empty", default)]
    pub lines: Vec<CodeLine>,
    /// The user named the file or one of its definitions outright.
    #[serde(skip_serializing_if = "std::ops::Not::not", default)]
    pub explicit: bool,
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct CodeLine {
    pub line: u32,
    pub text: String,
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct ChangeRef {
    pub path: String,
    /// The commit that changed it ("a1b2c3d fix auth redirect"), or absent when uncommitted.
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub commit: Option<String>,
}

#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct GitHubContext {
    /// "owner/repo".
    pub repo: String,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub default_branch: Option<String>,
    /// The current branch's open pull request.
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub pr: Option<PullContext>,
    /// CI on the current branch when it has no PR, else on the default branch.
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub ci: Option<CiState>,
    /// Issues and PRs the user referred to, by number or by title words.
    #[serde(skip_serializing_if = "Vec::is_empty", default)]
    pub referenced: Vec<IssueDetail>,
    /// Every open pull request, newest first (at most 10), each with its checks. Needs a token.
    #[serde(skip_serializing_if = "Vec::is_empty", default)]
    pub prs: Vec<OpenPull>,
    /// CI on the default branch's head.
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub default_branch_ci: Option<CiState>,
    /// ISO time of the data; older than a few minutes means GitHub could not be reached since.
    pub fetched_at: String,
}

#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct PullContext {
    pub number: i64,
    pub title: String,
    pub url: String,
    pub draft: bool,
    /// The description, first lines only.
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub summary: Option<String>,
    /// "approved", "changes-requested", "commented" or "none".
    pub review: String,
    pub checks: CiState,
    /// Review comments still open: not outdated and not answered by the author.
    #[serde(skip_serializing_if = "Vec::is_empty", default)]
    pub comments: Vec<ReviewComment>,
    /// Files the PR changes.
    #[serde(skip_serializing_if = "Vec::is_empty", default)]
    pub files: Vec<String>,
}

#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct CiState {
    /// The branch or ref the checks ran on.
    #[serde(rename = "ref")]
    pub git_ref: String,
    /// "failing", "pending", "passing" or "none".
    pub state: String,
    pub passed: u32,
    pub pending: u32,
    #[serde(skip_serializing_if = "Vec::is_empty", default)]
    pub failing: Vec<FailingCheck>,
}

#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
pub struct FailingCheck {
    pub name: String,
    /// The check's own one-line summary.
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub summary: Option<String>,
    /// Failure annotations: "src/auth.test.ts:42 expected 401, received 200".
    #[serde(skip_serializing_if = "Vec::is_empty", default)]
    pub annotations: Vec<String>,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub url: Option<String>,
}

#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
pub struct ReviewComment {
    pub author: String,
    /// The file it's on; absent for a review's overall comment.
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub path: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub line: Option<u32>,
    pub text: String,
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct IssueDetail {
    pub kind: IssueKind,
    pub number: i64,
    pub title: String,
    /// "open" or "closed".
    pub state: String,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub summary: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub url: Option<String>,
}

#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct AppContext {
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub bundle_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub name: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub agent: Option<AgentKind>,
}

#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct RepoContext {
    #[serde(default)]
    pub root: String,
    #[serde(default)]
    pub name: String,
    #[serde(default)]
    pub stack: Vec<String>,
    #[serde(default)]
    pub tree: Vec<String>,
    #[serde(default)]
    pub recent_commits: Vec<CommitRef>,
    #[serde(default)]
    pub dirty: Vec<String>,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub remote: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub branch: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub readme: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub agent_instructions: Option<IndexMap<String, String>>,
}

#[derive(Serialize, Clone, Debug, Default, PartialEq)]
pub struct CommitRef {
    pub sha: String,
    pub subject: String,
    pub date: String,
}

/// Lenient, as the TypeScript engine was: a commit that isn't an object reads as an empty one.
impl<'de> Deserialize<'de> for CommitRef {
    fn deserialize<D: serde::Deserializer<'de>>(d: D) -> Result<Self, D::Error> {
        let field = |v: &Value, k: &str| v.get(k).and_then(Value::as_str).unwrap_or_default().to_string();
        let v = Value::deserialize(d)?;
        Ok(CommitRef { sha: field(&v, "sha"), subject: field(&v, "subject"), date: field(&v, "date") })
    }
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct SessionContext {
    pub agent: AgentKind,
    #[serde(default)]
    pub recent_turns: Vec<SessionTurn>,
}

#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum Role {
    User,
    Assistant,
    Tool,
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct SessionTurn {
    pub role: Role,
    #[serde(default)]
    pub text: String,
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct IssueRef {
    pub kind: IssueKind,
    pub number: i64,
    pub title: String,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub url: Option<String>,
}

#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum IssueKind {
    Issue,
    Pr,
}

// ── Project brain: the brief, memory, research hits and open pull requests. ──

/// What the project is, built deterministically from its README, agent instructions, manifests, CI
/// workflows and git history. Mirrors `ProjectBrief` in packages/contracts/src/context.ts.
#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct ProjectBrief {
    /// Two to four sentences: what the project is, its parts, its main tech.
    pub summary: String,
    /// The meaningful directories, packages and apps, each with a one-line role (at most 20).
    #[serde(default)]
    pub layout: Vec<LayoutEntry>,
    /// The real check commands: CI steps, package scripts, make targets, the ecosystem's test command.
    #[serde(default)]
    pub gates: Vec<Gate>,
    /// Branch, commit, PR and code rules, one line each (at most 15).
    #[serde(default)]
    pub conventions: Vec<String>,
    /// "Now" and "Next" excerpts from status and TODO files, newest file first.
    #[serde(skip_serializing_if = "Vec::is_empty", default)]
    pub status: Vec<StatusExcerpt>,
}

#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
pub struct LayoutEntry {
    /// Relative to the repo root, without a trailing slash.
    pub path: String,
    pub role: String,
}

#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
pub struct Gate {
    /// Where it comes from and what it checks: "Engine (Rust): Lint", "package.json check".
    pub name: String,
    pub command: String,
    /// Relative to the repo root; absent for the root.
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub cwd: Option<String>,
}

#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
pub struct StatusExcerpt {
    pub file: String,
    pub excerpt: String,
}

/// One earlier request in this project. Local only: kept in the engine's data dir, never logged.
#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
pub struct MemoryItem {
    /// ISO time of the compile.
    pub at: String,
    /// What was asked, one line.
    pub ask: String,
    /// What came of it, when there is evidence: a commit, a PR, the agent's report, a follow-up's problem.
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub outcome: Option<String>,
    /// Stated but unresolved: "undecided, ask first" items.
    #[serde(skip_serializing_if = "Vec::is_empty", default)]
    pub open: Vec<String>,
}

/// A definition or call site of something the ramble names, with its code.
#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
pub struct CodeHit {
    /// Relative to the repo root.
    pub path: String,
    /// 1-based line of the definition or call.
    pub line: u32,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub symbol: Option<String>,
    /// The definition head and a few lines (at most 12), or the lines around a call; redacted.
    pub excerpt: String,
    /// "defines INTENT_SYSTEM (you said \"intent system\")", "uses INTENT_SYSTEM", "named file".
    pub why: String,
}

/// An open pull request in the repo's list.
#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
pub struct OpenPull {
    pub number: i64,
    pub title: String,
    /// The head branch.
    pub branch: String,
    pub draft: bool,
    pub checks: CiState,
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct Target {
    /// One of the five original ids, so older clients keep decoding it.
    pub agent: AgentKind,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub model: Option<String>,
    /// The catalog harness id (catalog/targets.json), e.g. "grok-build-cli" or "deepseek-web". Wins over `agent`
    /// when the catalog knows it; older clients don't send it.
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub harness: Option<String>,
    /// A catalog work type ("game", "cad", ...) to use instead of the one inferred from the request.
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub work_type: Option<String>,
}

impl Target {
    pub fn agent(agent: AgentKind) -> Self {
        Self { agent, model: None, harness: None, work_type: None }
    }
}

#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct AgentPrefs {
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub ask_question: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub done_when: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub keep_verbatim: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub model: Option<String>,
    /// Write the prompt in the field's precise vocabulary ("upgrade", the default) or keep the speaker's wording
    /// ("keep"). Filled from the `vocabulary` setting; absent means upgrade.
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub vocabulary: Option<Vocabulary>,
}

/// Whether a compile replaces the speaker's lay wording with the field's precise terms.
#[derive(Serialize, Deserialize, Clone, Copy, Debug, Default, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum Vocabulary {
    /// Write outcome, limits and checks in the terms a specialist would use, and record each replacement.
    #[default]
    Upgrade,
    /// Keep the speaker's wording where possible (the behaviour before vocabulary upgrades).
    Keep,
}

impl Vocabulary {
    pub fn parse(s: &str) -> Option<Self> {
        match s {
            "upgrade" => Some(Self::Upgrade),
            "keep" => Some(Self::Keep),
            _ => None,
        }
    }
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct UserTerm {
    pub term: String,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub definition: Option<String>,
}

#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum CompileMode {
    Compile,
    Followup,
    Verbatim,
}

impl CompileMode {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Compile => "compile",
            Self::Followup => "followup",
            Self::Verbatim => "verbatim",
        }
    }
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct CompileRequest {
    pub utterance: String,
    pub target: Target,
    pub context: ContextPack,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub mode: Option<CompileMode>,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub learn: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub answers: Option<IndexMap<String, String>>,
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(tag = "kind", rename_all = "lowercase")]
#[allow(clippy::large_enum_variant)]
pub enum CompileResult {
    Prompt(CompiledPrompt),
    Question(ClarifyingQuestion),
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct CompiledPrompt {
    pub prompt: String,
    pub fidelity: FidelityReport,
    pub profile: String,
    pub intent: Intent,
    #[serde(default)]
    pub terms: Vec<TermUse>,
    #[serde(default)]
    pub timings: Timings,
    /// The catalog work type the prompt was written for, when one was recognised.
    #[serde(rename = "workType", skip_serializing_if = "Option::is_none", default)]
    pub work_type: Option<String>,
    /// Each place the prompt says the speaker's lay wording in the field's precise term, so the user can learn it.
    /// Empty when the vocabulary setting is "keep" or nothing was replaced.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub upgrades: Vec<VocabularyUpgrade>,
    /// How much prompt the request got: "quick", "task" or "kickoff". Absent for verbatim and rendered briefs.
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub depth: Option<String>,
}

/// "you said X → Y": one lay phrase from the utterance and the precise term the prompt uses instead.
#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct VocabularyUpgrade {
    /// The speaker's words, exactly as they appear in the utterance.
    pub said: String,
    /// The term the prompt uses instead, as written in the prompt.
    pub term: String,
    /// One plain line on what the term means here.
    pub why: String,
    /// The lexicon entry the term comes from, when it is in one.
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub entry_id: Option<String>,
}

/// prompt.suggest: an expert rewrite of a draft typed into an agent's input box, for the app to offer as a swap.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(tag = "kind", rename = "suggestion", rename_all = "camelCase")]
pub struct PromptSuggestion {
    /// false: nothing worth offering (prompt "" and upgrades []), and the app shows nothing.
    pub worth: bool,
    /// The rewritten prompt, ready to swap into the field.
    pub prompt: String,
    #[serde(default)]
    pub upgrades: Vec<VocabularyUpgrade>,
    /// What changes, under 70 characters.
    pub gist: String,
    #[serde(default)]
    pub timings: Timings,
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct ClarifyingQuestion {
    pub id: String,
    pub question: String,
    pub options: Vec<String>,
    pub why: String,
    pub timings: Timings,
}

#[derive(Serialize, Deserialize, Clone, Copy, Debug, Default, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum Scope {
    Minimal,
    #[default]
    Normal,
    Ambitious,
}

/// The intent as core produces it: the contract's Intent plus the follow-up symptom.
#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct Intent {
    #[serde(default)]
    pub outcome: String,
    #[serde(default)]
    pub specifics: Vec<String>,
    #[serde(default)]
    pub constraints: Vec<String>,
    #[serde(default)]
    pub avoid: Vec<String>,
    #[serde(default)]
    pub done_when: Vec<String>,
    #[serde(default)]
    pub keep: Vec<String>,
    #[serde(default)]
    pub suggestions: Vec<String>,
    /// Suggestions a specialist in the request's kind of work would make, rendered labelled as suggestions and
    /// never as the user's requirements. Absent when there are none.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub specialist: Vec<String>,
    #[serde(default)]
    pub scope: Scope,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub symptom: Option<String>,
}

#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct TermUse {
    pub term: String,
    pub entry_id: String,
    #[serde(default)]
    pub settles: String,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub replaces: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub gloss: Option<String>,
    #[serde(rename = "use", skip_serializing_if = "Option::is_none", default)]
    pub use_: Option<String>,
}

#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct FidelityReport {
    pub specifics_preserved: bool,
    pub untraced_claims: Vec<String>,
    pub ungrounded_terms: Vec<String>,
}

#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct Timings {
    #[serde(default)]
    pub total_ms: u64,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub llm_ms: Option<u64>,
    /// Where a compile's time went, for diagnosing slowness. Absent on retarget.
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub stages: Option<StageTimings>,
}

/// compile.run's time, stage by stage. Each stage runs from its start to the next one's.
#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct StageTimings {
    /// Choosing the model, focusing the context pack, reading the user's terms.
    pub prepare_ms: u64,
    /// Lexicon retrieval, up to the model call.
    pub lexicon_ms: u64,
    /// The model call: retries, a repair turn and a fallback provider included.
    pub intent_ms: u64,
    pub render_ms: u64,
    pub fidelity_ms: u64,
    /// One per HTTP exchange, in order.
    pub calls: Vec<CallTiming>,
}

#[derive(Serialize, Deserialize, Clone, Copy, Debug, Default, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct CallTiming {
    /// Opening the connection; 0 when a kept-alive (warmed) connection served it.
    pub connect_ms: u64,
    /// From the start of the exchange to the reply's first byte.
    pub ttfb_ms: u64,
    pub ms: u64,
    pub status: u16,
}

// ── Models ──────────────────────────────────────────────────────────────────

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct LlmMessage {
    pub role: &'static str,
    pub content: String,
}

impl LlmMessage {
    pub fn user(content: impl Into<String>) -> Self {
        Self { role: "user", content: content.into() }
    }
    pub fn assistant(content: impl Into<String>) -> Self {
        Self { role: "assistant", content: content.into() }
    }
}

#[derive(Clone, Debug)]
pub struct JsonSchemaSpec {
    pub name: String,
    pub schema: Value,
    /// Keys the reply may leave out, with the value to use instead. The schema sent to the provider still lists
    /// them as required (strict modes want every key); local validation fills them first, so a model that
    /// predates a newer key (an older local model, a test fake) still answers in shape.
    pub defaults: Option<Value>,
}

#[derive(Clone, Debug, Default)]
pub struct LlmRequest {
    pub system: String,
    pub messages: Vec<LlmMessage>,
    pub json_schema: Option<JsonSchemaSpec>,
    pub max_tokens: Option<u32>,
    pub temperature: Option<f64>,
    pub cancel: Option<Cancel>,
    /// How many leading messages are, with the system prompt, byte-identical on every call.
    pub cache_prefix: Option<usize>,
    /// Called with the reply so far as it streams in, on wires that stream. A preview only: the result is
    /// still the validated reply that `complete` returns.
    pub on_text: Option<TextSink>,
}

/// Where a streaming reply goes as it arrives: the whole text so far, each time more comes.
#[derive(Clone)]
pub struct TextSink(pub std::sync::Arc<dyn Fn(&str) + Send + Sync>);

impl std::fmt::Debug for TextSink {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("TextSink")
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Usage {
    pub input_tokens: u64,
    pub output_tokens: u64,
}

#[derive(Clone, Debug)]
pub struct LlmResponse {
    pub text: String,
    pub usage: Option<Usage>,
    pub ms: u64,
}

/// The only way core talks to a model.
pub trait Llm: Send + Sync {
    /// "<provider>/<model>".
    fn id(&self) -> String;
    fn complete(&self, request: &LlmRequest) -> Result<LlmResponse, Error>;
}

#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq, Hash)]
#[serde(rename_all = "kebab-case")]
pub enum ProviderKind {
    SottoCloud,
    Openrouter,
    Anthropic,
    Openai,
    Groq,
    Gemini,
    Ollama,
    Lmstudio,
    OpenaiCompatible,
}

impl ProviderKind {
    pub const ALL: [ProviderKind; 9] = [
        Self::SottoCloud,
        Self::Openrouter,
        Self::Anthropic,
        Self::Openai,
        Self::Groq,
        Self::Gemini,
        Self::Ollama,
        Self::Lmstudio,
        Self::OpenaiCompatible,
    ];

    pub fn as_str(self) -> &'static str {
        match self {
            Self::SottoCloud => "sotto-cloud",
            Self::Openrouter => "openrouter",
            Self::Anthropic => "anthropic",
            Self::Openai => "openai",
            Self::Groq => "groq",
            Self::Gemini => "gemini",
            Self::Ollama => "ollama",
            Self::Lmstudio => "lmstudio",
            Self::OpenaiCompatible => "openai-compatible",
        }
    }

    pub fn parse(s: &str) -> Option<Self> {
        Self::ALL.into_iter().find(|k| k.as_str() == s)
    }
}

#[derive(Serialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct ProviderInfo {
    pub kind: ProviderKind,
    pub label: String,
    pub local: bool,
    pub available: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub base_url: Option<String>,
    pub models: Vec<ModelInfo>,
}

#[derive(Serialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum Tier {
    Fast,
    Balanced,
    Best,
}

#[derive(Serialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct ModelInfo {
    pub id: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub label: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub context_window: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub tier: Option<Tier>,
}
