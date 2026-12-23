//! The eval fixtures with a fake model (packages/core/evals) and the preference tests whose output is
//! pinned by Bun's snapshot (packages/core/test/__snapshots__/prefs.test.ts.snap): same fixtures, same text.

use super::builtin_lexicons;
use super::compile::{CompileOptions, RetargetOptions, compile, retarget};
use super::lexicon::Lexicon;
use super::mode::infer_mode;
use super::retrieve::retrieve;
use super::test_helpers::{FakeLlm, intent_reply};
use super::text::{content_stems, coverage, fold};
use crate::contracts::{
    AgentKind, AgentPrefs, CompileMode, CompileRequest, CompileResult, ContextPack, Scope, Target, UserTerm,
};
use crate::js;
use serde::Deserialize;
use serde_json::{Value, json};
use std::collections::{BTreeMap, HashSet};

const ROOT: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../..");
const AGENTS: [AgentKind; 5] =
    [AgentKind::ClaudeCode, AgentKind::Codex, AgentKind::Cursor, AgentKind::GeminiCli, AgentKind::Other];

#[derive(Deserialize)]
struct Fixture {
    id: String,
    field: String,
    kind: String,
    request: CompileRequest,
    fake: Value,
    expect: Expect,
    answer: Option<Answer>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Expect {
    mode: CompileMode,
    kind: String,
    candidates: Vec<String>,
    keep_verbatim: Option<Vec<String>>,
    scope: Option<Scope>,
    terms: Option<Vec<String>>,
    paths: Option<Vec<String>>,
    contains: Option<Vec<String>>,
}

#[derive(Deserialize)]
struct Answer {
    answer: String,
    fake: Value,
}

fn fake_text(v: &Value) -> String {
    match v {
        Value::String(s) => s.clone(),
        other => other.to_string(),
    }
}

fn load_fixtures() -> Vec<Fixture> {
    let dir = format!("{ROOT}/packages/core/evals/fixtures");
    let mut files: Vec<String> = std::fs::read_dir(&dir)
        .unwrap()
        .filter_map(|e| e.ok()?.file_name().into_string().ok())
        .filter(|f| f.ends_with(".json"))
        .collect();
    files.sort();
    files
        .iter()
        .map(|f| {
            let fx: Fixture = serde_json::from_str(&std::fs::read_to_string(format!("{dir}/{f}")).unwrap())
                .unwrap_or_else(|e| panic!("{f}: {e}"));
            assert_eq!(format!("{}.json", fx.id), *f);
            fx
        })
        .collect()
}

fn options<'a>(llm: &'a FakeLlm, prefs: AgentPrefs, user_terms: &'a [UserTerm]) -> CompileOptions<'a> {
    CompileOptions { llm, lexicons: builtin_lexicons(), cancel: None, prefs, user_terms, on_stage: None }
}

fn retarget_to(
    result: &crate::contracts::CompiledPrompt,
    req: &CompileRequest,
    agent: AgentKind,
    prefs: AgentPrefs,
    user_terms: &[UserTerm],
) -> crate::contracts::CompiledPrompt {
    let req = CompileRequest { target: Target::agent(agent), ..req.clone() };
    retarget(result, &req, &RetargetOptions { lexicons: builtin_lexicons(), prefs, user_terms }).unwrap()
}

// ── score.ts ────────────────────────────────────────────────────────────────

/// The user's words survive: verbatim, or every content word of the phrase woven into the prompt.
fn lost_words(phrases: &[String], prompt: &str) -> Vec<String> {
    let folded = fold(prompt);
    let stems: HashSet<String> = content_stems(prompt).into_iter().collect();
    phrases.iter().filter(|p| !folded.contains(&fold(p)) && coverage(p, &stems) < 1.0).cloned().collect()
}

/// `line.split(/(?<=[.!?])\s+(?=[A-Z"])/)`.
fn split_sentences(line: &str) -> Vec<String> {
    let chars: Vec<char> = line.chars().collect();
    let mut out = Vec::new();
    let mut current = String::new();
    let mut i = 0;
    while i < chars.len() {
        if js::is_space(chars[i]) && i > 0 && matches!(chars[i - 1], '.' | '!' | '?') {
            let mut j = i;
            while j < chars.len() && js::is_space(chars[j]) {
                j += 1;
            }
            if j < chars.len() && (chars[j].is_ascii_uppercase() || chars[j] == '"') {
                out.push(std::mem::take(&mut current));
                i = j;
                continue;
            }
        }
        current.push(chars[i]);
        i += 1;
    }
    out.push(current);
    out
}

/// Sentences and bullets of a rendered prompt, without tags, headings or the suggestions label.
fn units(prompt: &str) -> Vec<String> {
    let mut out = Vec::new();
    for raw in prompt.split('\n') {
        let line = js::trim(raw);
        if line.is_empty() || js::re(r"^</?[a-z_]+>$").is_match(line) || line.starts_with('#') || line.ends_with(':') {
            continue;
        }
        match line.strip_prefix("- ") {
            Some(rest) => out.push(rest.to_string()),
            None => out.extend(split_sentences(line)),
        }
    }
    out.iter().map(|u| js::trim(u).to_string()).filter(|u| !u.is_empty()).collect()
}

/// "Realistic." or "So we can kill the dead ones.": pieces of speech pasted as sentences.
fn fragments(prompt: &str) -> Vec<String> {
    let opener = js::re(r"(?i)^(so|which|because|and|but|or|like|plus|since)\b");
    units(prompt)
        .into_iter()
        .filter(|u| js::re(r"[.!?]$").is_match(u) && (js::re(r"\s+").split(u).count() <= 2 || opener.is_match(u)))
        .collect()
}

/// Sentences another sentence already says (most of its content words, at least three of them).
fn duplicates(prompt: &str) -> Vec<String> {
    let all = units(prompt);
    let mut out: Vec<String> = Vec::new();
    for (i, u) in all.iter().enumerate() {
        if content_stems(u).len() < 3 {
            continue;
        }
        let twin = all.iter().enumerate().find(|(j, o)| {
            *j != i
                && js::len16(o) >= js::len16(u)
                && coverage(u, &content_stems(o).into_iter().collect::<HashSet<_>>()) >= 0.8
        });
        if let Some((_, twin)) = twin
            && !out.contains(twin)
        {
            out.push(u.clone());
        }
    }
    out
}

/// Checks that hold for any model: mode, retrieval, kind, the user's words, fidelity, hygiene, scope.
fn failed_checks(fx: &Fixture, result: &CompileResult, lexicons: &[Lexicon]) -> Vec<String> {
    let mut failed = Vec::new();
    let mut check = |name: &str, pass: bool, detail: String| {
        if !pass {
            failed.push(format!("{name}: {detail}"));
        }
    };
    let mode = fx.request.mode.unwrap_or_else(|| infer_mode(&fx.request));
    check("mode", mode == fx.expect.mode, mode.as_str().into());
    let offered: HashSet<String> =
        retrieve(&fx.request.utterance, &fx.request.context, lexicons).iter().map(|c| c.entry.id.clone()).collect();
    let missing: Vec<&String> = fx.expect.candidates.iter().filter(|id| !offered.contains(*id)).collect();
    check("retrieval", missing.is_empty(), format!("{missing:?}"));
    let kind = match result {
        CompileResult::Prompt(_) => "prompt",
        CompileResult::Question(_) => "question",
    };
    check("kind", kind == fx.expect.kind, kind.into());
    let CompileResult::Prompt(result) = result else { return failed };

    let lost = lost_words(fx.expect.keep_verbatim.as_deref().unwrap_or_default(), &result.prompt);
    check("verbatim", lost.is_empty(), format!("{lost:?}"));
    check("specifics", result.fidelity.specifics_preserved, String::new());
    check("untraced", result.fidelity.untraced_claims.is_empty(), result.fidelity.untraced_claims.join(" | "));
    check("grounded", result.fidelity.ungrounded_terms.is_empty(), result.fidelity.ungrounded_terms.join(", "));
    let hygiene = [
        js::re(r"(?i)\byou are an? (expert|world-class|senior|seasoned|professional)\b"),
        js::re(r"(?i)\bthink (step by step|hard|carefully)\b"),
        js::re(r"\b(IMPORTANT|CRITICAL|MUST|NEVER|ALWAYS)\b"),
    ];
    check("hygiene", !hygiene.iter().any(|re| re.is_match(&result.prompt)), String::new());
    if mode != CompileMode::Verbatim {
        let broken = fragments(&result.prompt);
        check("fragments", broken.is_empty(), broken.join(" | "));
        let twice = duplicates(&result.prompt);
        check("dupes", twice.is_empty(), twice.join(" | "));
        let folded = fold(&result.prompt);
        let pasted: Vec<String> = result
            .terms
            .iter()
            .filter_map(|t| lexicons.iter().flat_map(|l| &l.entries).find(|e| e.id == t.entry_id))
            .map(|e| e.implies.clone())
            .filter(|implies| !implies.is_empty() && folded.contains(js::slice16(&fold(implies), 0, 40)))
            .collect();
        check("term-prose", pasted.is_empty(), pasted.join(" | "));
    }
    if let Some(terms) = &fx.expect.terms {
        let chosen: HashSet<&str> = result.terms.iter().map(|t| t.entry_id.as_str()).collect();
        let missed: Vec<&String> = terms.iter().filter(|id| !chosen.contains(id.as_str())).collect();
        check("terms", missed.is_empty(), format!("{missed:?}"));
    }
    if let Some(paths) = &fx.expect.paths {
        let missing: Vec<&String> = paths.iter().filter(|p| !result.prompt.contains(p.as_str())).collect();
        check("paths", missing.is_empty(), format!("{missing:?}"));
    }
    if let Some(scope) = fx.expect.scope
        && mode != CompileMode::Verbatim
    {
        check("scope", result.intent.scope == scope, format!("{:?}", result.intent.scope));
    }
    failed
}

// ── deterministic.test.ts ───────────────────────────────────────────────────

#[test]
fn there_are_enough_fixtures_across_every_kind_and_field() {
    let fixtures = load_fixtures();
    assert!(fixtures.len() >= 30);
    let mut kinds: Vec<&str> = fixtures.iter().map(|f| f.kind.as_str()).collect::<HashSet<_>>().into_iter().collect();
    kinds.sort();
    assert_eq!(kinds, ["ambiguous", "followup", "fresh", "minimal", "verbatim"]);
    let fields: HashSet<&str> = fixtures.iter().map(|f| f.field.as_str()).collect();
    for lex in builtin_lexicons() {
        assert!(fields.contains(lex.field.as_str()), "{}", lex.field);
    }
}

#[test]
fn eval_fixtures_with_a_fake_model() {
    let lexicons = builtin_lexicons();
    for fx in load_fixtures() {
        let llm = FakeLlm::replies(&[fake_text(&fx.fake)]);
        let result = compile(&fx.request, &options(&llm, AgentPrefs::default(), &[])).unwrap();
        assert_eq!(failed_checks(&fx, &result, lexicons), Vec::<String>::new(), "{}", fx.id);
        assert_eq!(llm.requests().len(), 1, "{}", fx.id);

        let result = match result {
            CompileResult::Question(q) => {
                let Some(answer) = &fx.answer else { continue };
                let after = FakeLlm::replies(&[fake_text(&answer.fake)]);
                let mut req = fx.request.clone();
                req.answers = Some([(q.id.clone(), answer.answer.clone())].into_iter().collect());
                let answered = compile(&req, &options(&after, AgentPrefs::default(), &[])).unwrap();
                assert!(matches!(answered, CompileResult::Prompt(_)), "{}", fx.id);
                continue;
            }
            CompileResult::Prompt(p) => p,
        };
        for snippet in fx.expect.contains.iter().flatten() {
            assert!(result.prompt.contains(snippet.as_str()), "{}: {snippet}", fx.id);
        }
        for agent in AGENTS {
            let other = retarget_to(&result, &fx.request, agent, AgentPrefs::default(), &[]);
            let id = format!("{} → {}", fx.id, agent.as_str());
            assert_eq!(
                lost_words(fx.expect.keep_verbatim.as_deref().unwrap_or_default(), &other.prompt),
                Vec::<String>::new(),
                "{id}"
            );
            assert_eq!(fragments(&other.prompt), Vec::<String>::new(), "{id}");
            assert_eq!(duplicates(&other.prompt), Vec::<String>::new(), "{id}");
            assert!(other.fidelity.ungrounded_terms.is_empty(), "{id}");
        }
    }
}

// ── prefs.test.ts ───────────────────────────────────────────────────────────

/// Every fixture's prompt (or question) for every agent: the text the user would see.
fn outputs(prefs: AgentPrefs) -> BTreeMap<String, String> {
    let mut out = BTreeMap::new();
    for fx in load_fixtures() {
        let llm = FakeLlm::replies(&[fake_text(&fx.fake)]);
        match compile(&fx.request, &options(&llm, prefs.clone(), &[])).unwrap() {
            CompileResult::Question(q) => {
                out.insert(fx.id.clone(), json!({ "q": q.question, "o": q.options }).to_string());
            }
            CompileResult::Prompt(result) => {
                for agent in AGENTS {
                    let other = retarget_to(&result, &fx.request, agent, prefs.clone(), &[]);
                    let fidelity = serde_json::to_string(&other.fidelity).unwrap();
                    out.insert(format!("{} → {}", fx.id, agent.as_str()), format!("{}\n{fidelity}", other.prompt));
                }
            }
        }
    }
    out
}

/// Bun's snapshot of a string-valued object.
fn bun_snapshot(values: &BTreeMap<String, String>) -> String {
    let escape = |s: &str| s.replace('\\', "\\\\").replace('`', "\\`").replace("${", "\\${");
    let mut out = String::from("\n{\n");
    for (k, v) in values {
        // Multi-line strings start on their own line; single-line ones sit inline.
        if v.contains('\n') {
            out.push_str(&format!("  \"{}\": \n\"{}\"\n,\n", escape(k), escape(v)));
        } else {
            out.push_str(&format!("  \"{}\": \"{}\",\n", escape(k), escape(v)));
        }
    }
    out.push_str("}\n");
    out
}

/// Every fixture's prompt for every agent, pinned. It began as Bun's snapshot of the TypeScript compiler
/// (packages/core/test/__snapshots__/prefs.test.ts.snap); since the catalog, the engine's output is its own.
/// After a deliberate change: `SOTTO_UPDATE_SNAPSHOTS=1 cargo test defaults_reproduce`.
#[test]
fn defaults_reproduce_the_shipped_output_byte_for_byte() {
    let path = format!("{ROOT}/apps/engine/src/core/snapshots/defaults.snap");
    let got = bun_snapshot(&outputs(AgentPrefs::default()));
    if std::env::var("SOTTO_UPDATE_SNAPSHOTS").is_ok_and(|v| v == "1") {
        std::fs::write(&path, &got).unwrap();
        return;
    }
    let expected = std::fs::read_to_string(&path).unwrap();
    if got != expected {
        let (g, e): (Vec<&str>, Vec<&str>) = (got.lines().collect(), expected.lines().collect());
        let at = g.iter().zip(&e).position(|(a, b)| a != b).unwrap_or(g.len().min(e.len()));
        panic!("snapshot differs at line {at}:\n  got:      {:?}\n  expected: {:?}", g.get(at), e.get(at));
    }
}

#[test]
fn default_prefs_and_an_empty_user_lexicon_change_nothing() {
    let prefs = AgentPrefs {
        ask_question: Some(true),
        done_when: Some(true),
        keep_verbatim: Some(true),
        model: None,
        vocabulary: Some(crate::contracts::Vocabulary::Upgrade),
    };
    assert_eq!(outputs(prefs), outputs(AgentPrefs::default()));
}

fn fixture(id: &str) -> Fixture {
    load_fixtures().into_iter().find(|f| f.id == id).unwrap()
}

fn last_message(llm: &FakeLlm) -> String {
    llm.requests()[0].messages.last().unwrap().content.clone()
}

fn prompt(result: CompileResult) -> crate::contracts::CompiledPrompt {
    match result {
        CompileResult::Prompt(p) => p,
        CompileResult::Question(_) => panic!("expected a prompt"),
    }
}

#[test]
fn ask_question_false_compiles_instead_of_asking() {
    let fx = fixture("web-dashboard-ambiguous");
    let llm = FakeLlm::replies(&[fake_text(&fx.fake)]);
    assert!(matches!(
        compile(&fx.request, &options(&llm, AgentPrefs::default(), &[])).unwrap(),
        CompileResult::Question(_)
    ));
    let llm = FakeLlm::replies(&[fake_text(&fx.fake)]);
    let prefs = AgentPrefs { ask_question: Some(false), ..Default::default() };
    assert!(matches!(compile(&fx.request, &options(&llm, prefs, &[])).unwrap(), CompileResult::Prompt(_)));
    assert!(last_message(&llm).contains("Never ask"));
}

#[test]
fn done_when_false_leaves_out_the_check_for_every_layout() {
    let fx = fixture("graphics-pool-fresh");
    let prefs = AgentPrefs { done_when: Some(false), ..Default::default() };
    let llm = FakeLlm::replies(&[fake_text(&fx.fake)]);
    let result = prompt(compile(&fx.request, &options(&llm, prefs.clone(), &[])).unwrap());
    assert!(!result.intent.done_when.is_empty());
    for agent in AGENTS {
        let other = retarget_to(&result, &fx.request, agent, prefs.clone(), &[]);
        assert!(!js::re("(?i)done when|done_when|checks you ran").is_match(&other.prompt));
        assert!(other.fidelity.untraced_claims.is_empty());
    }
    let codex = retarget_to(&result, &fx.request, AgentKind::Codex, AgentPrefs::default(), &[]);
    assert!(codex.prompt.contains("## Done when"));
}

#[test]
fn keep_verbatim_false_drops_phrasing_but_keeps_names_numbers_files() {
    let fx = fixture("graphics-pool-fresh");
    // keepVerbatim applies under vocabulary "keep"; "upgrade" asks for the field's terms instead.
    let prefs = AgentPrefs {
        keep_verbatim: Some(false),
        vocabulary: Some(crate::contracts::Vocabulary::Keep),
        ..Default::default()
    };
    let llm = FakeLlm::replies(&[fake_text(&fx.fake)]);
    let result = prompt(compile(&fx.request, &options(&llm, prefs.clone(), &[])).unwrap());
    // The model writes in its own words whatever the preference; under "keep" it is asked to keep the speaker's.
    assert!(last_message(&llm).contains("Vocabulary: keep the speaker's own wording"));
    assert!(!js::re("(?i)in my words|in_my_words").is_match(&result.prompt));
    assert!(result.fidelity.specifics_preserved);

    let reply =
        intent_reply(json!({ "outcome": "Speed up the list.", "specifics": ["it takes 300ms", "kind of sluggish"] }));
    let req = CompileRequest {
        utterance: "the list is kind of sluggish, it takes 300ms".into(),
        target: Target::agent(AgentKind::Codex),
        context: fx.request.context.clone(),
        mode: None,
        learn: None,
        answers: None,
    };
    let llm = FakeLlm::replies(&[reply]);
    let fast = prompt(compile(&req, &options(&llm, prefs, &[])).unwrap());
    assert!(fast.prompt.contains("300ms"));
    assert!(!fast.prompt.contains("sluggish"));
}

#[test]
fn model_pref_tunes_the_render_as_if_the_target_named_it() {
    let fx = fixture("graphics-pool-fresh");
    let fable = CompileRequest {
        target: Target { model: Some("claude-fable-5-2".into()), ..Target::agent(AgentKind::ClaudeCode) },
        ..fx.request.clone()
    };
    let run = |req: &CompileRequest, prefs: AgentPrefs| {
        let llm = FakeLlm::replies(&[fake_text(&fx.fake)]);
        prompt(compile(req, &options(&llm, prefs, &[])).unwrap()).prompt
    };
    let expected = run(&fable, AgentPrefs::default());
    let via_prefs = run(&fx.request, AgentPrefs { model: Some("claude-fable-5-2".into()), ..Default::default() });
    assert_eq!(via_prefs, expected);
    assert_ne!(run(&fx.request, AgentPrefs::default()), via_prefs);
}

fn user_terms() -> Vec<UserTerm> {
    vec![
        UserTerm { term: "moss-runner".into(), definition: Some("the platformer this repo builds".into()) },
        UserTerm { term: "SottoKit".into(), definition: None },
    ]
}

fn bare_context() -> ContextPack {
    ContextPack { gathered_at: "2026-12-16T10:00:00Z".into(), ..Default::default() }
}

#[test]
fn heard_user_terms_reach_the_model_and_come_back_spelled_their_way() {
    let terms = user_terms();
    let reply = intent_reply(json!({
        "outcome": "Make the jump in moss runner feel snappy.",
        "specifics": ["the jump in moss runner feels floaty"],
        "doneWhen": ["Jumping in moss runner feels snappy."]
    }));
    let llm = FakeLlm::replies(&[reply]);
    let req = CompileRequest {
        utterance: "the jump in moss runner feels floaty, make it snappy".into(),
        target: Target::agent(AgentKind::Cursor),
        context: bare_context(),
        mode: None,
        learn: None,
        answers: None,
    };
    let result = prompt(compile(&req, &options(&llm, AgentPrefs::default(), &terms)).unwrap());
    assert!(last_message(&llm).contains("- moss-runner: the platformer this repo builds"));
    assert!(!last_message(&llm).contains("SottoKit"));
    assert!(result.prompt.contains("moss-runner"));
    assert!(!js::re("(?i)moss runner").is_match(&result.prompt));
    assert_eq!(result.fidelity, crate::contracts::FidelityReport { specifics_preserved: true, ..Default::default() });
    let other = retarget_to(&result, &req, AgentKind::ClaudeCode, AgentPrefs::default(), &terms);
    assert!(!js::re("(?i)moss runner").is_match(&other.prompt));
}

#[test]
fn verbatim_keeps_the_users_spelling() {
    let terms = user_terms();
    let req = CompileRequest {
        utterance: "tell sam the sotto kit build is green".into(),
        target: Target::agent(AgentKind::Other),
        context: bare_context(),
        mode: Some(CompileMode::Verbatim),
        learn: None,
        answers: None,
    };
    let llm = FakeLlm::replies(&["Tell Sam the Sotto Kit build is green.".to_string()]);
    let result = prompt(compile(&req, &options(&llm, AgentPrefs::default(), &terms)).unwrap());
    assert_eq!(result.prompt, "Tell Sam the SottoKit build is green.");
}
