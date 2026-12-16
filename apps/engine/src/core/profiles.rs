//! A render profile: the target resolved against the catalog (catalog/*.json). The harness decides what the agent
//! can do and how it reads file names; the model decides the layout of a model-led harness and its scope,
//! continuation and evidence clauses. See research/targets/README.md.

pub use super::catalog::Layout;
use super::catalog::{FileRefs, Harness, Model, Resolved, resolve};
use crate::contracts::{CompileMode, Intent, Target};

#[derive(Debug)]
pub struct Profile {
    /// Stable id reported in CompiledPrompt.profile, e.g. "claude-code/xml@1" or "grok-build-cli/md@1".
    pub id: String,
    /// Layout used once a brief is long enough to need structure.
    pub layout: Layout,
    pub harness: &'static Harness,
    pub model: &'static Model,
}

impl Profile {
    fn resolved(&self) -> Resolved {
        Resolved { harness: self.harness, model: self.model, layout: self.layout }
    }

    /// The model's clauses for this intent, filtered by what the harness can do and whether the work changes code.
    pub fn clauses(&self, intent: &Intent, mode: CompileMode, changes_code: bool) -> Vec<&'static str> {
        self.resolved().clauses(intent, mode, changes_code)
    }

    /// The harness reads `@path` mentions (Cursor and Grok Build) rather than backticked paths.
    pub fn at_mentions(&self) -> bool {
        self.harness.surface.file_refs == FileRefs::AtMention
    }

    /// Fable 5.2 reads "never" as absolute: its constraints are phrased "ask before".
    pub fn asks_before(&self) -> bool {
        self.model.asks_before()
    }
}

pub fn resolve_profile(target: &Target) -> Profile {
    let r = resolve(target);
    let format = r.layout.as_str().split('-').nth(1).unwrap_or("");
    Profile { id: format!("{}/{format}@1", r.harness.id), layout: r.layout, harness: r.harness, model: r.model }
}
