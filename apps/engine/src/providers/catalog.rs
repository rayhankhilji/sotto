//! Every provider Sotto can call: how to reach it, which wire format it speaks, and the models we suggest.

use crate::contracts::{ModelInfo, ProviderKind, Tier};
use regex::Regex;
use std::sync::LazyLock;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Wire {
    OpenaiChat,
    OpenaiResponses,
    Anthropic,
    Gemini,
    Ollama,
}

pub struct ProviderSpec {
    pub kind: ProviderKind,
    pub label: &'static str,
    pub local: bool,
    pub wire: Wire,
    /// Default base URL; users can override it (and must, for openai-compatible).
    pub base_url: Option<&'static str>,
    /// Env var holding the key. Local providers take none.
    pub env_key: Option<&'static str>,
    /// Where a user gets or manages a key.
    pub keys_url: Option<&'static str>,
    /// Model used when the user picks this provider without naming one.
    pub default_model: Option<&'static str>,
    /// Models we suggest for this provider, best known first.
    pub models: &'static [Model],
}

pub struct Model {
    pub id: &'static str,
    pub label: &'static str,
    pub context_window: Option<u64>,
    pub tier: Tier,
}

impl Model {
    pub fn info(&self) -> ModelInfo {
        ModelInfo {
            id: self.id.into(),
            label: Some(self.label.into()),
            context_window: self.context_window,
            tier: Some(self.tier),
        }
    }
}

const fn m(id: &'static str, label: &'static str, context_window: u64, tier: Tier) -> Model {
    Model { id, label, context_window: if context_window == 0 { None } else { Some(context_window) }, tier }
}

/// Sotto Cloud's address once it is deployed under a chosen domain. Until then it is unset, and Sotto Cloud
/// needs SOTTO_CLOUD_URL or `endpoints["sotto-cloud"]`.
pub const SOTTO_CLOUD_DEFAULT_URL: Option<&str> = None;

// Hosted model ids and context windows were checked against each vendor's model list on 2026-12-15.
static SPECS: [ProviderSpec; 9] = [
    ProviderSpec {
        kind: ProviderKind::SottoCloud,
        label: "Sotto Cloud",
        local: false,
        wire: Wire::OpenaiChat,
        base_url: SOTTO_CLOUD_DEFAULT_URL,
        env_key: Some("SOTTO_CLOUD_KEY"),
        keys_url: None,
        default_model: Some("auto"),
        models: &[m("auto", "Sotto Cloud", 0, Tier::Balanced)],
    },
    ProviderSpec {
        kind: ProviderKind::Openrouter,
        label: "OpenRouter",
        local: false,
        wire: Wire::OpenaiChat,
        base_url: Some("https://openrouter.ai/api/v1"),
        env_key: Some("OPENROUTER_API_KEY"),
        keys_url: Some("https://openrouter.ai/settings/keys"),
        // Chosen on the first-prompt eval (packages/core/evals/firstprompt): the strongest writer whose first
        // preview lands under ~1.8 s p50. See docs/status/profiles.md.
        default_model: Some("openai/gpt-6.2-sol"),
        models: &[
            m("anthropic/claude-haiku-5.5", "Claude Haiku 5.5", 1_000_000, Tier::Fast),
            m("anthropic/claude-sonnet-5.5", "Claude Sonnet 5.5", 1_000_000, Tier::Best),
            m("openai/gpt-6.2-sol", "GPT-6.2 Sol", 1_050_000, Tier::Balanced),
            m("google/gemini-3.8-flash", "Gemini 3.8 Flash", 1_048_576, Tier::Fast),
            m("google/gemini-4-hydrogen", "Gemini 4 Hydrogen", 1_048_576, Tier::Balanced),
        ],
    },
    ProviderSpec {
        kind: ProviderKind::Anthropic,
        label: "Anthropic",
        local: false,
        wire: Wire::Anthropic,
        base_url: Some("https://api.anthropic.com/v1"),
        env_key: Some("ANTHROPIC_API_KEY"),
        keys_url: Some("https://platform.claude.com/keys/api-keys"),
        default_model: Some("claude-haiku-5-5"),
        models: &[
            m("claude-haiku-5-5", "Claude Haiku 5.5", 1_000_000, Tier::Fast),
            m("claude-sonnet-5-5", "Claude Sonnet 5.5", 1_000_000, Tier::Best),
            m("claude-opus-5-5", "Claude Opus 5.5", 1_000_000, Tier::Best),
        ],
    },
    ProviderSpec {
        kind: ProviderKind::Openai,
        label: "OpenAI",
        local: false,
        wire: Wire::OpenaiResponses,
        base_url: Some("https://api.openai.com/v1"),
        env_key: Some("OPENAI_API_KEY"),
        keys_url: Some("https://platform.openai.com/api-keys"),
        default_model: Some("gpt-6.2-sol"),
        models: &[
            m("gpt-6.2-sol", "GPT-6.2 Sol", 1_050_000, Tier::Balanced),
            m("gpt-6-luna", "GPT-6 Luna", 1_050_000, Tier::Fast),
            m("gpt-6.3-astra", "GPT-6.3 Astra", 1_050_000, Tier::Best),
        ],
    },
    ProviderSpec {
        kind: ProviderKind::Groq,
        label: "Groq",
        local: false,
        wire: Wire::OpenaiChat,
        base_url: Some("https://api.groq.com/openai/v1"),
        env_key: Some("GROQ_API_KEY"),
        keys_url: Some("https://console.groq.com/keys"),
        default_model: Some("openai/gpt-oss-120b"),
        models: &[
            m("openai/gpt-oss-120b", "GPT OSS 120B", 131_072, Tier::Balanced),
            m("openai/gpt-oss-20b", "GPT OSS 20B", 131_072, Tier::Fast),
        ],
    },
    ProviderSpec {
        kind: ProviderKind::Gemini,
        label: "Google Gemini",
        local: false,
        wire: Wire::Gemini,
        base_url: Some("https://generativelanguage.googleapis.com/v1beta"),
        env_key: Some("GEMINI_API_KEY"),
        keys_url: Some("https://aistudio.google.com/apikey"),
        default_model: Some("gemini-3.8-flash"),
        models: &[
            m("gemini-3.8-flash", "Gemini 3.8 Flash", 1_048_576, Tier::Fast),
            m("gemini-4-hydrogen", "Gemini 4 Hydrogen", 1_048_576, Tier::Balanced),
            m("gemini-4-carbon", "Gemini 4 Carbon", 1_048_576, Tier::Best),
        ],
    },
    ProviderSpec {
        kind: ProviderKind::Ollama,
        label: "Ollama",
        local: true,
        wire: Wire::Ollama,
        base_url: Some("http://127.0.0.1:11434"),
        env_key: None,
        keys_url: None,
        default_model: None,
        models: &[],
    },
    ProviderSpec {
        kind: ProviderKind::Lmstudio,
        label: "LM Studio",
        local: true,
        wire: Wire::OpenaiChat,
        base_url: Some("http://127.0.0.1:1234/v1"),
        env_key: None,
        keys_url: None,
        default_model: None,
        models: &[],
    },
    ProviderSpec {
        kind: ProviderKind::OpenaiCompatible,
        label: "OpenAI-compatible server",
        local: false,
        wire: Wire::OpenaiChat,
        base_url: None,
        env_key: Some("OPENAI_COMPATIBLE_API_KEY"),
        keys_url: None,
        default_model: None,
        models: &[],
    },
];

pub fn spec(kind: ProviderKind) -> &'static ProviderSpec {
    SPECS.iter().find(|s| s.kind == kind).expect("every kind has a spec")
}

pub fn specs() -> &'static [ProviderSpec] {
    &SPECS
}

/// Hosted providers need a key; local ones and plain OpenAI-compatible servers may not.
pub fn needs_key(kind: ProviderKind) -> bool {
    !spec(kind).local && kind != ProviderKind::OpenaiCompatible
}

/// Rough compile suitability for models we only know by name (local servers, OpenRouter ids).
pub fn tier_for(model_id: &str) -> Option<Tier> {
    static BEST: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"opus|sonnet|fable|mythos|astra|carbon|neon|-pro(?-u:\b)|max").unwrap());
    static FAST: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"haiku|flash|luna|mini|nano|lite|instant").unwrap());
    let id = model_id.to_lowercase();
    if let Some(known) = SPECS.iter().flat_map(|p| p.models).find(|m| m.id.to_lowercase() == id) {
        return Some(known.tier);
    }
    if BEST.is_match(&id) {
        return Some(Tier::Best);
    }
    if FAST.is_match(&id) {
        return Some(Tier::Fast);
    }
    let size = parameter_billions(&id)?;
    Some(if size >= 25.0 {
        Tier::Best
    } else if size >= 7.0 {
        Tier::Balanced
    } else {
        Tier::Fast
    })
}

/// "qwen3:8b" → 8, "llama-3.3-70b-versatile" → 70, "qwen4-35b-a3b" → 35.
pub fn parameter_billions(model_id: &str) -> Option<f64> {
    static SIZE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?i)(?:^|[^a-z0-9.])(\d+(?:\.\d+)?)b").unwrap());
    let id = model_id.replace(':', "-");
    // JS: `b(?![a-z0-9])`, case-insensitive. Try each start so a rejected lookahead moves on as backtracking would.
    let mut from = 0;
    while let Some(caps) = SIZE.captures_at(&id, from) {
        let whole = caps.get(0).unwrap();
        let next = id[whole.end()..].chars().next();
        if !next.is_some_and(|c| c.is_ascii_alphanumeric()) {
            return caps[1].parse().ok();
        }
        // The digits could also end earlier ("1.5b" can't, but "12b3" backtracks to nothing better); restart past the start.
        from = whole.start() + id[whole.start()..].chars().next().map_or(1, char::len_utf8);
    }
    None
}

/// Models a local server lists that cannot chat: embeddings, rerankers, speech, image.
pub fn is_chat_model(model_id: &str) -> bool {
    static NOT_CHAT: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r"(?i)embed|rerank|whisper|tts|bge-|nomic-|clip|vision-encoder|stable-diffusion|flux").unwrap()
    });
    !NOT_CHAT.is_match(model_id)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sizes_and_tiers() {
        assert_eq!(parameter_billions("qwen3:8b"), Some(8.0));
        assert_eq!(parameter_billions("llama-3.3-70b-versatile"), Some(70.0));
        assert_eq!(parameter_billions("qwen4-35b-a3b"), Some(35.0));
        assert_eq!(parameter_billions("phi-1.5b"), Some(1.5));
        assert_eq!(parameter_billions("model-7bx-3b"), Some(3.0));
        assert_eq!(parameter_billions("gpt"), None);
        assert_eq!(tier_for("claude-opus-5-5"), Some(Tier::Best));
        assert_eq!(tier_for("gemini-2.5-pro"), Some(Tier::Best));
        assert_eq!(tier_for("some-mini"), Some(Tier::Fast));
        assert_eq!(tier_for("qwen3:8b"), Some(Tier::Balanced));
        assert_eq!(tier_for("llama3"), None);
        assert!(!is_chat_model("nomic-embed-text"));
        assert!(is_chat_model("qwen3:8b"));
    }
}
