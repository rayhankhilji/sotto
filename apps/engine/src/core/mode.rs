//! Infer the mode when the caller didn't set one.

use super::text::{content_stems, tokens};
use crate::contracts::{AgentKind, CompileMode, CompileRequest, Role};
use crate::js;
use regex::Regex;
use std::collections::HashSet;
use std::sync::LazyLock;

/// Words that only make sense as a reaction to something already on screen.
const REACTION_OPENERS: [&str; 43] = [
    "no", "nope", "still", "again", "that", "that's", "thats", "it", "it's", "its", "now", "better", "worse", "close",
    "almost", "nice", "great", "good", "perfect", "ok", "okay", "hmm", "why", "wait", "instead", "revert", "undo",
    "also", "same", "this", "those", "these", "they", "they're", "he", "he's", "his", "she", "she's", "her", "their",
    "keep", "but",
];

static REACTION_PHRASES: LazyLock<Vec<Regex>> = LazyLock::new(|| {
    [
        r"\bstill\b",
        r"\bagain\b",
        r"\binstead\b",
        r"\bnot quite\b",
        r"\b(broke|broken|regress|revert|undo)\w*",
        r"\b(you|it) (just )?(made|did|changed|added|removed|broke)\b",
        r"\bdoesn'?t (work|look|feel|sound)\b",
        r"\b(too|way too) (dark|bright|slow|fast|loud|quiet|big|small|much|flat)\b",
        r"\bthe (one|thing) you\b",
        r"\b(looks|sounds|feels) like\b",
        r"\bwhat you (just )?(did|made|built)\b",
    ]
    .iter()
    .map(|p| js::re(p))
    .collect()
});

/// - verbatim: nothing suggests an AI tool (generic target, no catalog harness, no repo, no session): clean dictation.
/// - followup: the session's latest turn is the agent's, and the utterance reacts to it.
/// - compile: everything else.
pub fn infer_mode(req: &CompileRequest) -> CompileMode {
    let context = &req.context;
    let agentish = context.repo.is_some()
        || context.session.is_some()
        || context.app.as_ref().and_then(|a| a.agent).is_some_and(|a| a != AgentKind::Other);
    // A catalog harness other than the generic one (a web chat, an app builder, an orchestrator) is an AI tool
    // even without a repo: speech to it compiles.
    let ai_harness = req
        .target
        .harness
        .as_deref()
        .is_some_and(|h| h != AgentKind::Other.as_str() && super::catalog::catalog().harness(h).is_some());
    if req.target.agent == AgentKind::Other && !agentish && !ai_harness {
        return CompileMode::Verbatim;
    }
    let turns = context.session.as_ref().map(|s| s.recent_turns.as_slice()).unwrap_or_default();
    match turns.last() {
        None => return CompileMode::Compile,
        Some(t) if t.role == Role::User => return CompileMode::Compile,
        _ => {}
    }
    let said = js::trim(&req.utterance.to_lowercase()).to_string();
    let fresh = js_re_fresh();
    if fresh.is_match(&said) {
        return CompileMode::Compile;
    }
    let first = tokens(&said).into_iter().next().unwrap_or_default();
    if REACTION_OPENERS.contains(&first.as_str()) {
        return CompileMode::Followup;
    }
    if REACTION_PHRASES.iter().any(|re| re.is_match(&said)) {
        return CompileMode::Followup;
    }
    // Talks about the same things the agent just did: at least two shared content words.
    let mut agent_text = String::new();
    for t in turns.iter().rev().take(3) {
        if t.role != Role::User {
            agent_text.push(' ');
            agent_text.push_str(&t.text);
        }
    }
    let agent_words: HashSet<String> = content_stems(&agent_text).into_iter().collect();
    let shared: HashSet<String> = content_stems(&said).into_iter().filter(|w| agent_words.contains(w)).collect();
    if shared.len() >= 2 { CompileMode::Followup } else { CompileMode::Compile }
}

/// A fresh request reads like one, even mid-session.
fn js_re_fresh() -> &'static Regex {
    crate::js_re!(
        r"^(new (task|project|thing)|let'?s (start|build|make) (a|an|something) new|start over|from scratch)\b"
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::contracts::{AppContext, Target};
    use crate::core::test_helpers::{pack, repo, session};

    fn req(utterance: &str) -> CompileRequest {
        let mut context = pack();
        context.repo = Some(repo(&["three.js"]));
        CompileRequest {
            utterance: utterance.into(),
            target: Target::agent(AgentKind::ClaudeCode),
            context,
            mode: None,
            learn: None,
            answers: None,
        }
    }

    #[test]
    fn no_session_is_a_compile() {
        assert_eq!(infer_mode(&req("build a forest at sunset")), CompileMode::Compile);
    }

    #[test]
    fn reacting_to_the_agent_is_a_followup() {
        let mut r = req("no, it's still way too dark");
        r.context.session =
            Some(session(&[(Role::User, "add fog"), (Role::Assistant, "Added exponential fog to the forest scene.")]));
        assert_eq!(infer_mode(&r), CompileMode::Followup);
        r.utterance = "the fog in the forest scene hides the campfire".into();
        assert_eq!(infer_mode(&r), CompileMode::Followup);
    }

    #[test]
    fn a_fresh_request_mid_session_stays_a_compile() {
        let mut r = req("new project: a synth with four oscillators");
        r.context = pack();
        r.context.session = Some(session(&[(Role::Assistant, "Added fog.")]));
        assert_eq!(infer_mode(&r), CompileMode::Compile);
        r.utterance = "build a synth with four oscillators".into();
        assert_eq!(infer_mode(&r), CompileMode::Compile);
    }

    #[test]
    fn when_the_user_spoke_last_nothing_to_react_to() {
        let mut r = req("still too dark");
        r.context = pack();
        r.context.session = Some(session(&[(Role::Assistant, "Done."), (Role::User, "thanks")]));
        assert_eq!(infer_mode(&r), CompileMode::Compile);
    }

    #[test]
    fn outside_any_agent_context_it_is_dictation() {
        let mut r = req("tell sam I'm running late");
        r.target = Target::agent(AgentKind::Other);
        r.context = pack();
        r.context.app = Some(AppContext { name: Some("Messages".into()), ..Default::default() });
        assert_eq!(infer_mode(&r), CompileMode::Verbatim);
    }
}
