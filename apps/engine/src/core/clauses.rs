//! Per-model scope and continuation clauses. Each one is there because a vendor doc says that model
//! misbehaves without it; the link sits next to the clause. See research/model-profiles.md.

use super::profiles::{ModelFamily, Profile};
use crate::contracts::{CompileMode, Intent, Scope};
use crate::js_re;

pub fn model_clauses(profile: &Profile, intent: &Intent, mode: CompileMode) -> Vec<&'static str> {
    let mut out = Vec::new();
    let model = profile.model;
    let claude = model.is_claude();
    let gpt6 = matches!(model, ModelFamily::Gpt6 | ModelFamily::Gpt62 | ModelFamily::Gpt63);
    let compile = mode == CompileMode::Compile;
    let scope = intent.scope;
    let has_checks = !intent.done_when.is_empty();

    if claude && scope == Scope::Ambitious && compile {
        // https://code.claude.com/docs/en/best-practices#write-a-specific-prompt
        out.push(
            "Be ambitious: handle the edge cases and natural follow-ons, not just the smallest version that works.",
        );
    }
    if model == ModelFamily::ClaudeFable52 && scope == Scope::Ambitious {
        // https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-fable-5-2#say-who-owns-the-code
        out.push("You are the owner and long-term maintainer of this codebase.");
    }
    if model == ModelFamily::ClaudeSonnet55 && scope == Scope::Minimal {
        // https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-sonnet-5-5#steer-initiative-and-scope
        out.push(
            "When the work I asked for is done and checked, stop and report. Don't add features, tests, files, docs, or refactors that weren't asked for.",
        );
    }
    if model == ModelFamily::ClaudeOpus55 && scope == Scope::Ambitious && has_checks {
        // https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-opus-5-5#unattended-agentic-runs
        out.push(
            "Keep a checklist of the done-when items and work through all of them before you end your turn. If you stop with any open, list exactly which.",
        );
    }
    if claude && compile && has_checks {
        // https://code.claude.com/docs/en/best-practices#give-claude-a-check-to-run
        out.push("When you report back, show the checks you ran and what they returned.");
    }

    if model == ModelFamily::Gpt6 && scope != Scope::Ambitious {
        // https://developers.openai.com/api/docs/guides/latest-model/gpt-6-astra#testing-and-verification
        out.push("Do not write tests for reversible, low-impact changes that mirror the implementation.");
    }
    if model == ModelFamily::Gpt62 && scope == Scope::Minimal {
        // https://developers.openai.com/api/docs/guides/latest-model/gpt-6.2-astra#coding-style
        out.push("Reuse the existing logic, skip new tests unless I asked for them, and avoid new abstractions.");
    }
    if model == ModelFamily::Gpt6 {
        // https://developers.openai.com/api/docs/guides/latest-model/gpt-6-astra#initiative-and-follow-through
        out.push(
            "Treat this as an instruction to act. Ask for approval only once you have a concrete, reviewable result.",
        );
    }
    if model == ModelFamily::Gpt63 && scope == Scope::Ambitious {
        // https://developers.openai.com/api/docs/guides/latest-model/gpt-6.3-astra#task-completion
        out.push("If something blocks part of this, finish the rest and tell me what's blocked and why.");
    }
    if gpt6 && scope != Scope::Minimal && compile {
        // https://developers.openai.com/api/docs/guides/prompt-engineering#prompting-current-models
        out.push("Implementation details I haven't specified are your call.");
    }

    if model == ModelFamily::Gemini && scope == Scope::Ambitious {
        // https://aistudio.google.com/learn/gemini-4-carbon-developer-guide#1-align-on-intent-before-long-runs
        out.push(
            "Before you start, list any questions about edge cases or success criteria that would change the build. Then run to completion, pausing only before irreversible steps.",
        );
    }
    out
}

fn gerund(verb: &str) -> Option<&'static str> {
    Some(match verb {
        "delete" => "deleting",
        "remove" => "removing",
        "drop" => "dropping",
        "rewrite" => "rewriting",
        "migrate" => "migrating",
        "push" => "pushing",
        "rename" => "renaming",
        "reset" => "resetting",
        "overwrite" => "overwriting",
        "replace" => "replacing",
        "change" => "changing",
        "touch" => "touching",
        "install" => "installing",
        "add" => "adding",
        "upgrade" => "upgrading",
        "modify" => "modifying",
        "edit" => "editing",
        _ => return None,
    })
}

/// Fable 5.2 treats "never" as absolute and caution piles up; the doc's fix is "ask before X".
/// https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-fable-5-2#keep-caution-from-piling-up
/// Only rewrites clear "never/don't <verb> …" lines with a known verb; anything else is left as said.
pub fn ask_before(line: &str) -> String {
    let trimmed = crate::js::trim(line);
    let Some(m) = js_re!(r"(?i)^(?:never|don't|do not|dont)\s+([a-z]+)\b(.*)$").captures(trimmed) else {
        return line.to_string();
    };
    match gerund(&m[1].to_lowercase()) {
        Some(g) => format!("Ask before {g}{}", &m[2]),
        None => line.to_string(),
    }
}
