//! A render profile: how the prompt is laid out for the agent, and which model family's scope and
//! continuation clauses apply. See research/model-profiles.md.

use crate::contracts::{AgentKind, Target};
use crate::js_re;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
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

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ModelFamily {
    ClaudeSonnet55,
    ClaudeOpus55,
    ClaudeFable52,
    Claude,
    Gpt6,
    Gpt62,
    Gpt63,
    Gpt,
    Gemini,
    Unknown,
}

impl ModelFamily {
    pub fn is_claude(self) -> bool {
        matches!(self, Self::ClaudeSonnet55 | Self::ClaudeOpus55 | Self::ClaudeFable52 | Self::Claude)
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Profile {
    /// Stable id reported in CompiledPrompt.profile, e.g. "claude-code/xml@1".
    pub id: String,
    pub agent: AgentKind,
    /// Layout used once a brief is long enough to need structure.
    pub layout: Layout,
    pub model: ModelFamily,
}

/// "anthropic/claude-sonnet-5.5[1m]" → "claude-sonnet-5-5".
fn normalise_model(model: &str) -> String {
    let lower = model.to_lowercase();
    let bare = lower.rsplit('/').next().unwrap_or("");
    let s = js_re!(r"\[.*?\]").replace_all(bare, "");
    let s = js_re!(r"[._:\s]+").replace_all(&s, "-");
    js_re!(r"-+$").replace(&s, "").into_owned()
}

pub fn model_family(model: Option<&str>, agent: AgentKind) -> ModelFamily {
    if let Some(model) = model.filter(|m| !m.is_empty()) {
        let m = normalise_model(model);
        return if m.contains("sonnet-5-5") {
            ModelFamily::ClaudeSonnet55
        } else if m.contains("opus-5-5") {
            ModelFamily::ClaudeOpus55
        } else if m.contains("fable-5-2") {
            ModelFamily::ClaudeFable52
        } else if js_re!("claude|opus|sonnet|haiku|fable|mythos").is_match(&m) {
            ModelFamily::Claude
        } else if m.starts_with("gpt-6-3") {
            ModelFamily::Gpt63
        } else if m.starts_with("gpt-6-2") {
            ModelFamily::Gpt62
        } else if js_re!("^gpt-6(-[a-z]|$)").is_match(&m) {
            ModelFamily::Gpt6
        } else if js_re!(r"^(gpt|o\d|codex)").is_match(&m) {
            ModelFamily::Gpt
        } else if m.contains("gemini") {
            ModelFamily::Gemini
        } else {
            ModelFamily::Unknown
        };
    }
    // No model named: fall back to what the agent ships with by default.
    match agent {
        AgentKind::ClaudeCode => ModelFamily::Claude,
        // Codex docs: "start most tasks on GPT-6.2 Sol" — https://learn.chatgpt.com/guides/best-practices
        AgentKind::Codex => ModelFamily::Gpt62,
        AgentKind::GeminiCli => ModelFamily::Gemini,
        _ => ModelFamily::Unknown,
    }
}

pub fn resolve_profile(target: &Target) -> Profile {
    let layout = match target.agent {
        AgentKind::ClaudeCode => Layout::ClaudeXml,
        AgentKind::Codex => Layout::CodexMd,
        AgentKind::Cursor => Layout::CursorMd,
        AgentKind::GeminiCli => Layout::GeminiMd,
        AgentKind::Other => Layout::GenericMd,
    };
    let format = layout.as_str().split('-').nth(1).unwrap_or("");
    Profile {
        id: format!("{}/{format}@1", target.agent.as_str()),
        agent: target.agent,
        layout,
        model: model_family(target.model.as_deref(), target.agent),
    }
}
