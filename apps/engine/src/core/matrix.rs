//! The matrix eval (packages/core/evals/matrix): every case compiled for every harness and model it lists, with
//! a fake model returning the case's intent. The outputs are pinned in `outputs.json`, which the Bun scorer
//! reads; regenerate it with `SOTTO_UPDATE_MATRIX=1 cargo test matrix` after a deliberate change.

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
    let mut out = Vec::new();
    for case in &cases.cases {
        for t in &case.targets {
            let h = harness(&targets, &t.harness);
            // A browser tab or chat app has no repo: Sotto gathers none for it.
            let mut context = case.context.clone();
            if !h.repo_access {
                context.repo = None;
            }
            let req = CompileRequest {
                utterance: case.utterance.clone(),
                target: Target { agent: h.agent, model: t.model.clone() },
                context,
                mode: None,
                learn: None,
                answers: None,
            };
            let llm = FakeLlm::replies(&[case.intent.to_string()]);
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

/// Each catalog model's `legacyFamily` is what the model switch in profiles.rs returns for its id.
#[test]
fn catalog_legacy_families_match_the_model_switch() {
    use super::profiles::{ModelFamily, model_family};
    let models: Value =
        serde_json::from_str(&std::fs::read_to_string(format!("{ROOT}/catalog/models.json")).unwrap()).unwrap();
    for m in models["models"].as_array().unwrap() {
        let id = m["id"].as_str().unwrap();
        if id == "unknown" {
            continue;
        }
        let family = match model_family(Some(id), AgentKind::Other) {
            ModelFamily::ClaudeSonnet55 => "claude-sonnet-5.5",
            ModelFamily::ClaudeOpus55 => "claude-opus-5.5",
            ModelFamily::ClaudeFable52 => "claude-fable-5.2",
            ModelFamily::Claude => "claude",
            ModelFamily::Gpt6 => "gpt-6",
            ModelFamily::Gpt62 => "gpt-6.2",
            ModelFamily::Gpt63 => "gpt-6.3",
            ModelFamily::Gpt => "gpt",
            ModelFamily::Gemini => "gemini",
            ModelFamily::Unknown => "unknown",
        };
        assert_eq!(family, m["legacyFamily"].as_str().unwrap(), "{id}");
    }
}
