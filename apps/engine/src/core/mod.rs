//! The compiler: lexicons, retrieval, the one model call, the deterministic renderer and fidelity checks.

pub mod author;
pub mod catalog;
pub mod clauses;
pub mod compile;
pub mod fidelity;
pub mod intent;
pub mod lexicon;
pub mod mode;
pub mod names;
pub mod preview;
pub mod profiles;
pub mod render;
pub mod retrieve;
pub mod stage;
pub mod surface;
pub mod text;
pub mod verbatim;

#[cfg(test)]
mod evals;
#[cfg(test)]
mod matrix;

use lexicon::{Lexicon, validate_lexicon};
use std::sync::LazyLock;

/// The lexicons that ship with Sotto, embedded so the binary carries them. Validated once, on first use.
const RAW: [(&str, &str); 8] = [
    ("graphics", include_str!("../../../../lexicons/graphics.json")),
    ("web", include_str!("../../../../lexicons/web.json")),
    ("audio", include_str!("../../../../lexicons/audio.json")),
    ("3d", include_str!("../../../../lexicons/3d.json")),
    ("motion", include_str!("../../../../lexicons/motion.json")),
    ("dataviz", include_str!("../../../../lexicons/dataviz.json")),
    ("backend", include_str!("../../../../lexicons/backend.json")),
    ("mobile", include_str!("../../../../lexicons/mobile.json")),
];

static BUILTIN: LazyLock<Vec<Lexicon>> = LazyLock::new(|| {
    RAW.iter()
        .map(|(name, json)| {
            let value = serde_json::from_str(json).expect("bundled lexicon is JSON");
            validate_lexicon(&value, &format!("lexicons/{name}.json")).expect("bundled lexicon is valid")
        })
        .collect()
});

pub fn builtin_lexicons() -> &'static [Lexicon] {
    &BUILTIN
}

#[cfg(test)]
pub mod test_helpers {
    use crate::contracts::{
        AgentKind, ContextPack, Llm, LlmRequest, LlmResponse, RepoContext, Role, SessionContext, SessionTurn,
    };
    use crate::error::Error;
    use serde_json::Value;
    use std::sync::Mutex;

    pub fn pack() -> ContextPack {
        ContextPack { gathered_at: "2026-12-15T10:00:00.000Z".into(), ..Default::default() }
    }

    pub fn repo(stack: &[&str]) -> RepoContext {
        RepoContext {
            root: "/Users/me/code/game".into(),
            name: "game".into(),
            stack: stack.iter().map(|s| s.to_string()).collect(),
            tree: vec!["src/ (12 files)".into(), "package.json".into(), "index.html".into()],
            ..Default::default()
        }
    }

    pub fn session(turns: &[(Role, &str)]) -> SessionContext {
        SessionContext {
            agent: AgentKind::ClaudeCode,
            recent_turns: turns
                .iter()
                .map(|(role, text)| SessionTurn { role: *role, text: text.to_string() })
                .collect(),
        }
    }

    /// A scripted model: returns the queued replies in order and records every request.
    pub struct FakeLlm {
        id: String,
        replies: Mutex<Vec<Result<String, Error>>>,
        requests: Mutex<Vec<LlmRequest>>,
    }

    impl FakeLlm {
        pub fn new(replies: Vec<Result<String, Error>>) -> Self {
            let mut replies = replies;
            replies.reverse();
            FakeLlm { id: "fake/model".into(), replies: Mutex::new(replies), requests: Mutex::new(Vec::new()) }
        }
        pub fn replies(replies: &[String]) -> Self {
            Self::new(replies.iter().cloned().map(Ok).collect())
        }
        pub fn requests(&self) -> Vec<LlmRequest> {
            self.requests.lock().unwrap().clone()
        }
    }

    impl Llm for FakeLlm {
        fn id(&self) -> String {
            self.id.clone()
        }
        fn complete(&self, request: &LlmRequest) -> Result<LlmResponse, Error> {
            self.requests.lock().unwrap().push(request.clone());
            match self.replies.lock().unwrap().pop() {
                None => Err(Error::Other("FakeLLM: no reply queued".into())),
                Some(Err(e)) => Err(e),
                Some(Ok(text)) => Ok(LlmResponse { text, usage: None, ms: 5 }),
            }
        }
    }

    /// A complete intent reply with sensible empties; override what the test cares about.
    pub fn intent_reply(overrides: Value) -> String {
        let mut base = serde_json::json!({
            "outcome": "Build it.", "symptom": "", "specifics": [], "constraints": [], "avoid": [], "doneWhen": [],
            "keep": [], "suggestions": [], "scope": "normal", "terms": [], "question": "", "options": [], "why": ""
        });
        if let (Some(b), Value::Object(o)) = (base.as_object_mut(), overrides) {
            for (k, v) in o {
                b.insert(k, v);
            }
        }
        base.to_string()
    }
}
