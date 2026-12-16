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

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Target {
    pub agent: AgentKind,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub model: Option<String>,
}

impl Target {
    pub fn agent(agent: AgentKind) -> Self {
        Self { agent, model: None }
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
    #[allow(dead_code)] // Read by Sotto's own usage log, wired next.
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
