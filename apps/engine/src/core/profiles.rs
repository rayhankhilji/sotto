//! A render profile: the target resolved against the catalog (catalog/*.json). The harness decides what the agent
//! can do and how it reads file names; the model decides the layout of a model-led harness and its scope,
//! continuation and evidence clauses. See research/targets/README.md.

pub use super::catalog::Layout;
use super::catalog::{DeliverableKind, FileRefs, Harness, Model, Resolved, WorkGuidance, resolve};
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
    pub fn clauses(&self, intent: &Intent, mode: CompileMode, work: &WorkGuidance) -> Vec<&'static str> {
        self.resolved().clauses(intent, mode, work.changes_code, work.work_type.as_deref())
    }

    /// What to hand back, then the model's clauses: the closing paragraph of every prompt. A follow-up names the
    /// deliverable only where it changes what comes back (a chat or an app builder), to stay short.
    /// `today` (YYYY-MM-DD, from the context pack) fills clauses that give the date; without it they are left out.
    pub fn closing(&self, intent: &Intent, mode: CompileMode, work: &WorkGuidance, today: Option<&str>) -> Vec<String> {
        let clauses = self.clauses(intent, mode, work);
        let deliverable = match (mode, self.harness.capability.deliverable) {
            (CompileMode::Followup, DeliverableKind::Repo | DeliverableKind::PullRequest) => None,
            _ => self.resolved().deliverable(work, &clauses),
        };
        deliverable
            .into_iter()
            .chain(clauses)
            .filter_map(|c| match (c.contains("{today}"), today) {
                (false, _) => Some(c.to_string()),
                (true, Some(d)) => Some(c.replace("{today}", d)),
                (true, None) => None,
            })
            .collect()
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

#[cfg(test)]
mod tests {
    use super::*;
    use crate::contracts::{CompileMode, Intent, Scope};
    use crate::core::catalog::{WorkGuidance, target_for};

    /// One request, rendered for a model-led coding agent running each model: the layout and closing lines.
    fn closing_for(model: &str, scope: Scope, work: &WorkGuidance) -> (String, Vec<String>) {
        let target = Target { model: Some(model.to_string()), ..target_for("opencode").unwrap() };
        let p = resolve_profile(&target);
        let intent = Intent { scope, done_when: vec!["The jump feels snappy.".into()], ..Default::default() };
        (p.layout.as_str().to_string(), p.closing(&intent, CompileMode::Compile, work, Some("2026-12-17")))
    }

    fn game() -> WorkGuidance {
        WorkGuidance { work_type: Some("game".into()), ..Default::default() }
    }

    const FAMILIES: [&str; 16] = [
        "claude-opus-5-5",
        "claude-sonnet-5-5",
        "claude-haiku-5-5",
        "claude-fable-5-2",
        "gpt-6.3-astra",
        "gpt-6.2-sol",
        "gemini-4-carbon",
        "grok-4.7",
        "deepseek-r",
        "deepseek-v4-pro",
        "qwen3.8-max",
        "kimi-k2.7-code",
        "glm-5.4",
        "minimax-m4",
        "llama",
        "unknown",
    ];

    fn has(lines: &[String], start: &str) -> bool {
        lines.iter().any(|l| l.starts_with(start))
    }

    /// The differences each family's cited guidance calls for, within a provider as well as across them.
    #[test]
    fn the_closing_differs_by_model_where_the_guidance_does() {
        const KEEP_GOING: &str = "Keep going until";
        const VERIFY: &str = "Before you call a code change done";
        const CHECKLIST: &str = "Keep a checklist of the done-when items";
        const STOP: &str = "When the work I asked for is done and checked, stop";
        const REPORT: &str = "When you finish, tell me what you changed";
        let at = |m, scope| closing_for(m, scope, &game());
        // Claude: Haiku gets explicit keep-going and verify scaffolding at normal scope, Opus and Sonnet don't.
        let (layout, haiku) = at("claude-haiku-5-5", Scope::Normal);
        assert_eq!(layout, "claude-xml");
        assert!(has(&haiku, KEEP_GOING) && has(&haiku, VERIFY), "{haiku:?}");
        for m in ["claude-opus-5-5", "claude-sonnet-5-5", "claude-fable-5-2"] {
            let (_, lines) = at(m, Scope::Normal);
            assert!(!has(&lines, KEEP_GOING) && !has(&lines, VERIFY), "{m}: {lines:?}");
        }
        // Opus keeps a done-when checklist on ambitious work; Sonnet alone gets the stop line on minimal work;
        // Fable alone is told it owns the code.
        assert!(has(&at("claude-opus-5-5", Scope::Ambitious).1, CHECKLIST));
        assert!(!has(&at("claude-sonnet-5-5", Scope::Ambitious).1, CHECKLIST));
        assert!(has(&at("claude-sonnet-5-5", Scope::Minimal).1, STOP));
        assert!(!has(&at("claude-opus-5-5", Scope::Minimal).1, STOP));
        assert!(has(&at("claude-fable-5-2", Scope::Ambitious).1, "You are the owner"));
        // OpenAI: GPT-6.3 finishes the unblocked part on ambitious work; GPT-6.2 gets the reuse-and-skip-tests line
        // on minimal work. Both read Markdown.
        let (layout, g63) = at("gpt-6.3-astra", Scope::Ambitious);
        assert_eq!(layout, "codex-md");
        assert!(
            has(&g63, "If something blocks part of this")
                && !has(&at("gpt-6.2-sol", Scope::Ambitious).1, "If something blocks")
        );
        assert!(
            has(&at("gpt-6.2-sol", Scope::Minimal).1, "Reuse the existing logic")
                && !has(&at("gpt-6.3-astra", Scope::Minimal).1, "Reuse")
        );
        // Reasoning models get the result's shape, never steps: Grok 4.7, the R series and open-weight models get
        // one report line. DeepSeek V4, Qwen, Kimi, GLM and MiniMax document no prompt-text guidance, so nothing
        // is added beyond the deliverable.
        for m in ["grok-4.7", "deepseek-r", "llama"] {
            assert!(has(&at(m, Scope::Normal).1, REPORT), "{m}");
        }
        for m in [
            "deepseek-v4-pro",
            "deepseek-flash",
            "qwen3.8-max",
            "qwen3-coder-plus",
            "kimi-k2.7-code",
            "glm-5.4",
            "minimax-m4",
        ] {
            let (layout, lines) = at(m, Scope::Ambitious);
            assert_eq!((layout.as_str(), lines.len()), ("generic-md", 1), "{m}: {lines:?}");
        }
        // No model is micromanaged with step-by-step instructions or asked to write out its reasoning.
        for m in FAMILIES {
            for scope in [Scope::Minimal, Scope::Normal, Scope::Ambitious] {
                for l in at(m, scope).1 {
                    let l = l.to_lowercase();
                    assert!(
                        !l.contains("step by step") && !l.contains("reasoning") && !l.contains("think"),
                        "{m}: {l}"
                    );
                }
            }
        }
        // Research: Haiku is given the date, Gemini asked for full detail; nobody is told to change code.
        let research = WorkGuidance { work_type: Some("research".into()), changes_code: false, ..Default::default() };
        let (_, haiku) = closing_for("claude-haiku-5-5", Scope::Normal, &research);
        assert_eq!(haiku[0], "The current date is 2026-12-17.");
        assert!(has(&closing_for("gemini-4-carbon", Scope::Normal, &research).1, "Give the full detail"));
        for m in FAMILIES {
            let (_, lines) = closing_for(m, Scope::Normal, &research);
            assert!(!has(&lines, "Make the change") && !has(&lines, REPORT) && !has(&lines, VERIFY), "{m}: {lines:?}");
        }
    }

    /// `cargo test print_family_table -- --ignored --nocapture` prints the table in docs/status/profiles.md.
    #[test]
    #[ignore]
    fn print_family_table() {
        for scope in [Scope::Minimal, Scope::Normal, Scope::Ambitious] {
            println!("\n## {scope:?}");
            for m in FAMILIES {
                let (layout, lines) = closing_for(m, scope, &game());
                println!("| {m} | {layout} | {} |", lines.join(" / "));
            }
        }
        let research = WorkGuidance { work_type: Some("research".into()), changes_code: false, ..Default::default() };
        println!("\n## research");
        for m in FAMILIES {
            let (layout, lines) = closing_for(m, Scope::Normal, &research);
            println!("| {m} | {layout} | {} |", lines.join(" / "));
        }
    }
}
