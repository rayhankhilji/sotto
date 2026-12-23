//! The matrix eval (packages/core/evals/matrix): every case compiled for every harness and model it lists, with
//! a fake model returning the case's intent. The outputs are pinned in `outputs.json`, which the Bun scorer
//! reads; regenerate it with `SOTTO_UPDATE_MATRIX=1 cargo test matrix` after a deliberate change.
//!
//! The fixed intents are hand-written; what the extraction model adds on top (specialist suggestions, and its
//! work-type pick when the cues find none) comes from one real run pinned in `specialist.json`
//! (`live.ts --extract`), so the rest of the extraction stays fixed between runs.

use super::builtin_lexicons;
use super::compile::{CompileOptions, compile};
use super::test_helpers::FakeLlm;
use crate::contracts::{AgentKind, AgentPrefs, CompileRequest, CompileResult, ContextPack, Target};
use serde::Deserialize;
use serde_json::{Value, json};

const ROOT: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../..");

#[derive(Deserialize)]
struct Cases {
    cases: Vec<Case>,
}

#[derive(Deserialize)]
struct Case {
    id: String,
    utterance: String,
    context: ContextPack,
    intent: Value,
    targets: Vec<CaseTarget>,
}

#[derive(Deserialize)]
struct CaseTarget {
    harness: String,
    model: Option<String>,
}

/// What the catalog says about a harness, as far as building the request goes.
struct Harness {
    agent: AgentKind,
    repo_access: bool,
}

fn harness(targets: &Value, id: &str) -> Harness {
    let t = targets["targets"]
        .as_array()
        .and_then(|all| all.iter().find(|t| t["id"] == id))
        .unwrap_or_else(|| panic!("matrix case names unknown harness {id}"));
    Harness {
        agent: t["legacyAgent"].as_str().and_then(AgentKind::parse).unwrap_or(AgentKind::Other),
        repo_access: t["surface"]["repoAccess"].as_bool().unwrap_or(false),
    }
}

fn run_matrix() -> Value {
    let cases: Cases = serde_json::from_str(
        &std::fs::read_to_string(format!("{ROOT}/packages/core/evals/matrix/cases.json")).unwrap(),
    )
    .unwrap();
    let targets: Value =
        serde_json::from_str(&std::fs::read_to_string(format!("{ROOT}/catalog/targets.json")).unwrap()).unwrap();
    let pinned: Value = std::fs::read_to_string(format!("{ROOT}/packages/core/evals/matrix/specialist.json"))
        .ok()
        .and_then(|s| serde_json::from_str(&s).ok())
        .unwrap_or(Value::Null);
    let mut out = Vec::new();
    for case in &cases.cases {
        let mut intent = case.intent.clone();
        if let Some(extra) = pinned["cases"].get(&case.id) {
            intent["specialist"] = extra["specialist"].clone();
            intent["workType"] = extra["workType"].as_str().map(Value::from).unwrap_or_else(|| Value::from(""));
        }
        for t in &case.targets {
            let h = harness(&targets, &t.harness);
            // A browser tab or chat app has no repo: Sotto gathers none for it.
            let mut context = case.context.clone();
            if !h.repo_access {
                context.repo = None;
            }
            let req = CompileRequest {
                utterance: case.utterance.clone(),
                target: Target { model: t.model.clone(), harness: Some(t.harness.clone()), ..Target::agent(h.agent) },
                context,
                mode: None,
                learn: None,
                answers: None,
            };
            let llm = FakeLlm::replies(&[intent.to_string()]);
            let options = CompileOptions {
                llm: &llm,
                lexicons: builtin_lexicons(),
                cancel: None,
                prefs: AgentPrefs::default(),
                user_terms: &[],
                on_stage: None,
            };
            let result = compile(&req, &options).unwrap_or_else(|e| panic!("{} {}: {e:?}", case.id, t.harness));
            let (kind, text, profile, untraced) = match result {
                CompileResult::Prompt(p) => ("prompt", p.prompt, p.profile, p.fidelity.untraced_claims),
                CompileResult::Question(q) => ("question", q.question, String::new(), Vec::new()),
            };
            out.push(json!({
                "case": case.id,
                "harness": t.harness,
                "model": t.model,
                "agent": h.agent.as_str(),
                "profile": profile,
                "kind": kind,
                "untraced": untraced,
                "prompt": text,
            }));
        }
    }
    json!({ "version": 1, "outputs": out })
}

#[test]
fn matrix_outputs_are_pinned() {
    let path = format!("{ROOT}/packages/core/evals/matrix/outputs.json");
    if std::env::var("SOTTO_UPDATE_MATRIX").is_ok_and(|v| v == "1") {
        std::fs::write(&path, format!("{}\n", serde_json::to_string_pretty(&run_matrix()).unwrap())).unwrap();
        return;
    }
    // Compared as JSON, not text: the file is formatted by Biome with the rest of the repo.
    let pinned: Value =
        serde_json::from_str(&std::fs::read_to_string(&path).unwrap_or_default()).unwrap_or(Value::Null);
    assert!(
        pinned == run_matrix(),
        "packages/core/evals/matrix/outputs.json is stale: run SOTTO_UPDATE_MATRIX=1 cargo test matrix in apps/engine"
    );
}

#[derive(Deserialize)]
struct VocabCases {
    cases: Vec<VocabCase>,
}

#[derive(Deserialize)]
struct VocabCase {
    id: String,
    utterance: String,
    context: ContextPack,
    intent: Value,
    rubric: VocabRubric,
    vocab: Vocab,
}

#[derive(Deserialize)]
struct VocabRubric {
    keep: Vec<String>,
    files: Vec<String>,
}

#[derive(Deserialize)]
struct Vocab {
    lay: Vec<String>,
    accept: Vec<String>,
}

/// vocabulary.json: lay wording in, the field's term out. With the case's upgrade-mode reply, the prompt uses an
/// accepted term and drops the lay phrase, every recorded upgrade quotes the speaker and is written in the
/// prompt, names survive, and the declared terms raise no fidelity flags. Under "keep" nothing is recorded.
#[test]
fn vocabulary_cases_say_lay_wording_in_the_fields_terms() {
    use crate::contracts::Vocabulary;
    use crate::core::text::fold;
    let cases: VocabCases = serde_json::from_str(
        &std::fs::read_to_string(format!("{ROOT}/packages/core/evals/matrix/vocabulary.json")).unwrap(),
    )
    .unwrap();
    assert!(cases.cases.len() >= 12);
    for case in &cases.cases {
        let req = CompileRequest {
            utterance: case.utterance.clone(),
            target: Target { harness: Some("claude-code".into()), ..Target::agent(AgentKind::ClaudeCode) },
            context: case.context.clone(),
            mode: None,
            learn: None,
            answers: None,
        };
        let run = |vocabulary: Vocabulary| {
            let llm = FakeLlm::replies(&[case.intent.to_string()]);
            let options = CompileOptions {
                llm: &llm,
                lexicons: builtin_lexicons(),
                cancel: None,
                prefs: AgentPrefs { vocabulary: Some(vocabulary), ..Default::default() },
                user_terms: &[],
                on_stage: None,
            };
            match compile(&req, &options).unwrap_or_else(|e| panic!("{}: {e:?}", case.id)) {
                CompileResult::Prompt(p) => p,
                CompileResult::Question(_) => panic!("{}: asked instead of compiling", case.id),
            }
        };
        let p = run(Vocabulary::Upgrade);
        let id = &case.id;
        let prompt = fold(&p.prompt);
        assert!(case.vocab.accept.iter().any(|t| prompt.contains(&fold(t))), "{id}: no accepted term\n{}", p.prompt);
        for lay in &case.vocab.lay {
            assert!(!prompt.contains(&fold(lay)), "{id}: still says {lay:?}\n{}", p.prompt);
        }
        assert!(!p.upgrades.is_empty(), "{id}: nothing recorded");
        for u in &p.upgrades {
            assert!(fold(&case.utterance).contains(&fold(&u.said)), "{id}: {u:?}");
            assert!(prompt.contains(&fold(&u.term)), "{id}: {u:?}");
            assert!(!u.why.is_empty(), "{id}: {u:?}");
        }
        for name in case.rubric.keep.iter().chain(&case.rubric.files) {
            let short = name.rsplit('/').next().unwrap_or(name);
            assert!(prompt.contains(&fold(short)), "{id}: lost {name:?}\n{}", p.prompt);
        }
        assert!(p.fidelity.ungrounded_terms.is_empty(), "{id}: {:?}", p.fidelity.ungrounded_terms);
        assert!(p.fidelity.untraced_claims.is_empty(), "{id}: {:?}", p.fidelity.untraced_claims);
        assert!(run(Vocabulary::Keep).upgrades.is_empty(), "{id}");
    }
}

/// The clauses the compiler hard-coded before the catalog (one family switch, one if per clause), kept here so
/// the move to catalog data is checked to change nothing it shouldn't. The changes it should make are below.
mod legacy {
    use crate::contracts::{CompileMode, Intent, Scope};

    #[derive(Clone, Copy, PartialEq)]
    enum Family {
        Sonnet55,
        Opus55,
        Fable52,
        Claude,
        Gpt6,
        Gpt62,
        Gpt63,
        Gpt,
        Gemini,
        Unknown,
    }

    fn family(model: &str) -> Family {
        let m = super::super::catalog::normalise_model(model);
        let re = |p: &str| crate::js::re(p).is_match(&m);
        if m.contains("sonnet-5-5") {
            Family::Sonnet55
        } else if m.contains("opus-5-5") {
            Family::Opus55
        } else if m.contains("fable-5-2") {
            Family::Fable52
        } else if re("claude|opus|sonnet|haiku|fable|mythos") {
            Family::Claude
        } else if m.starts_with("gpt-6-3") {
            Family::Gpt63
        } else if m.starts_with("gpt-6-2") {
            Family::Gpt62
        } else if re("^gpt-6(-[a-z]|$)") {
            Family::Gpt6
        } else if re(r"^(gpt|o\d|codex)") {
            Family::Gpt
        } else if m.contains("gemini") {
            Family::Gemini
        } else {
            Family::Unknown
        }
    }

    pub fn clauses(model: &str, intent: &Intent, mode: CompileMode) -> Vec<&'static str> {
        use Family::*;
        let f = family(model);
        let claude = matches!(f, Sonnet55 | Opus55 | Fable52 | Claude);
        let gpt6 = matches!(f, Gpt6 | Gpt62 | Gpt63);
        let compile = mode == CompileMode::Compile;
        let (scope, checks) = (intent.scope, !intent.done_when.is_empty());
        let mut out = Vec::new();
        let mut add = |cond: bool, text: &'static str| {
            if cond {
                out.push(text)
            }
        };
        add(
            claude && scope == Scope::Ambitious && compile,
            "Be ambitious: handle the edge cases and natural follow-ons, not just the smallest version that works.",
        );
        add(f == Fable52 && scope == Scope::Ambitious, "You are the owner and long-term maintainer of this codebase.");
        add(
            f == Sonnet55 && scope == Scope::Minimal,
            "When the work I asked for is done and checked, stop and report. Don't add features, tests, files, docs, or refactors that weren't asked for.",
        );
        add(
            f == Opus55 && scope == Scope::Ambitious && checks,
            "Keep a checklist of the done-when items and work through all of them before you end your turn. If you stop with any open, list exactly which.",
        );
        add(claude && compile && checks, "When you report back, show the checks you ran and what they returned.");
        add(
            f == Gpt6 && scope != Scope::Ambitious,
            "Do not write tests for reversible, low-impact changes that mirror the implementation.",
        );
        add(
            f == Gpt62 && scope == Scope::Minimal,
            "Reuse the existing logic, skip new tests unless I asked for them, and avoid new abstractions.",
        );
        add(
            f == Gpt6,
            "Treat this as an instruction to act. Ask for approval only once you have a concrete, reviewable result.",
        );
        add(
            f == Gpt63 && scope == Scope::Ambitious,
            "If something blocks part of this, finish the rest and tell me what's blocked and why.",
        );
        add(gpt6 && scope != Scope::Minimal && compile, "Implementation details I haven't specified are your call.");
        add(
            f == Gemini && scope == Scope::Ambitious,
            "Before you start, list any questions about edge cases or success criteria that would change the build. Then run to completion, pausing only before irreversible steps.",
        );
        out
    }
}

/// On the five original agents, with a model named, the catalog gives every model the clauses the old switch did;
/// the deliberate differences are Haiku 5.5's keep-going and verify clauses and the round-two report and detail lines.
#[test]
fn catalog_clauses_match_the_old_switch_except_where_research_added_one() {
    use super::profiles::resolve_profile;
    use crate::contracts::{CompileMode, Intent, Scope};
    let models: Value =
        serde_json::from_str(&std::fs::read_to_string(format!("{ROOT}/catalog/models.json")).unwrap()).unwrap();
    for m in models["models"].as_array().unwrap() {
        let id = m["id"].as_str().unwrap();
        for agent in AgentKind::ALL {
            for scope in [Scope::Minimal, Scope::Normal, Scope::Ambitious] {
                for done_when in [vec![], vec!["It works.".to_string()]] {
                    for mode in [CompileMode::Compile, CompileMode::Followup] {
                        let intent = Intent { scope, done_when: done_when.clone(), ..Default::default() };
                        let profile = resolve_profile(&Target { model: Some(id.to_string()), ..Target::agent(agent) });
                        let mut new = profile.clauses(&intent, mode, &Default::default());
                        // Added in round two from vendor guidance: the report line for Grok, the R series and
                        // open-weight models, and Gemini's full-detail line on read-only work.
                        new.retain(|c| {
                            !c.starts_with("When you finish, tell me") && !c.starts_with("Give the full detail")
                        });
                        if id == "claude-haiku-5-5" {
                            new.retain(|c| !c.starts_with("Keep going until") && !c.starts_with("Before you call"));
                        }
                        assert_eq!(new, legacy::clauses(id, &intent, mode), "{id} {agent:?} {scope:?} {mode:?}");
                    }
                }
            }
        }
    }
}

/// The deliberate changes: a request with no model gets its harness's default model, and a chat harness is never
/// asked to run or show checks.
#[test]
fn catalog_defaults_and_chat_fit() {
    use super::profiles::resolve_profile;
    use crate::contracts::{CompileMode, Intent, Scope};
    let ambitious = Intent { scope: Scope::Ambitious, done_when: vec!["It works.".into()], ..Default::default() };
    let claude_code = resolve_profile(&Target::agent(AgentKind::ClaudeCode));
    assert_eq!(claude_code.model.id, "claude-opus-5-5");
    assert!(
        claude_code
            .clauses(&ambitious, CompileMode::Compile, &Default::default())
            .iter()
            .any(|c| c.contains("checklist"))
    );
    let chat = resolve_profile(&Target {
        harness: Some("claude-web".into()),
        model: Some("claude-opus-5-5".into()),
        ..Target::agent(AgentKind::ClaudeCode)
    });
    let clauses = chat.clauses(&ambitious, CompileMode::Compile, &Default::default());
    assert!(!clauses.iter().any(|c| c.contains("checklist") || c.contains("checks you ran")), "{clauses:?}");
}
