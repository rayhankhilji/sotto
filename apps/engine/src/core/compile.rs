//! Compile a rambled utterance into the prompt a specialist would write for the target agent.
//! One model call (intent); everything else is deterministic.

use super::author::{AuthorInput, Authored, Purpose, Reply, author, partial_prompt};
use super::catalog::{
    DeliverableKind, Harness, ProjectView, WorkGuidance, WorkType, catalog, work_guidance, work_types,
};
use super::fidelity::{FidelityInput, check_fidelity, context_text, hard_specifics, traced};
use super::intent::{RawIntent, RawUpgrade, parse_intent};
use super::lexicon::{Entries, Lexicon, LexiconEntry, index_entries};
use super::mode::infer_mode;
use super::names::{heard_terms, protect_spellings};
use super::profiles::resolve_profile;
use super::render::{Brief, SUGGESTIONS_LABEL, render};
use super::retrieve::{Candidate, retrieve};
use super::surface;
use super::text::{content_stems, coverage, fold, has_phrase, hash, is_stopword, numbers_in, stem, tokens};
use super::verbatim::{clean_dictation, polish_dictation};
use crate::cancel::Cancel;
use crate::contracts::{
    AgentPrefs, ClarifyingQuestion, CompileMode, CompileRequest, CompileResult, CompiledPrompt, ContextPack,
    FidelityReport, Intent, IssueKind, Llm, PromptSuggestion, Scope, Target, TermUse, Timings, UserTerm, Vocabulary,
    VocabularyUpgrade,
};
use crate::error::{CompileCode, Error};
use crate::{js, js_re};
use std::collections::HashSet;
use std::time::Instant;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Stage {
    Lexicon,
    Intent,
    Question,
    Render,
    Fidelity,
}

impl Stage {
    pub fn as_str(self) -> &'static str {
        match self {
            Stage::Lexicon => "lexicon",
            Stage::Intent => "intent",
            Stage::Question => "question",
            Stage::Render => "render",
            Stage::Fidelity => "fidelity",
        }
    }
}

pub type OnStage<'a> = &'a (dyn Fn(Stage, Option<&str>) + Sync);

pub struct CompileOptions<'a> {
    pub llm: &'a dyn Llm,
    pub lexicons: &'a [Lexicon],
    pub cancel: Option<&'a Cancel>,
    /// The target agent's prompt preferences. Default: Sotto's defaults.
    pub prefs: AgentPrefs,
    /// The user's own words: given to the model when heard, spelled their way everywhere, never jargon.
    pub user_terms: &'a [UserTerm],
    /// Called as each stage starts, for progress UI.
    pub on_stage: Option<OnStage<'a>>,
}

fn elapsed(start: Instant) -> u64 {
    (start.elapsed().as_secs_f64() * 1000.0).round() as u64
}

/// Stable across calls for the same utterance, so an answer on the next call finds its question.
pub fn question_id(utterance: &str) -> String {
    format!("q-{}", hash(&fold(utterance)))
}

fn set(stems: Vec<String>) -> HashSet<String> {
    stems.into_iter().collect()
}

fn squash(s: &str) -> String {
    js_re!(r"\s+").replace_all(js::trim(s), " ").into_owned()
}

/// Keep only what the model was allowed to choose, and only the user's exact words as `replaces`.
fn ground_terms(raw: &RawIntent, candidates: &[Candidate], req: &CompileRequest, max: usize) -> Vec<TermUse> {
    let said = fold(&req.utterance);
    let source = set(content_stems(&format!("{}\n{}", req.utterance, context_text(&req.context))));
    let mut out: Vec<TermUse> = Vec::new();
    for t in &raw.terms {
        if out.len() == max {
            break;
        }
        let Some(entry) = candidates.iter().map(|c| c.entry).find(|e| e.id == t.id) else { continue };
        if out.iter().any(|u| u.entry_id == entry.id) {
            continue;
        }
        let mut term = TermUse {
            term: entry.term.clone(),
            entry_id: entry.id.clone(),
            settles: entry.settles.clone(),
            ..Default::default()
        };
        let replaces = js::trim(&t.replaces);
        if !replaces.is_empty() && said.contains(&fold(replaces)) {
            term.replaces = Some(replaces.to_string());
        }
        if req.learn == Some(true) {
            term.gloss = Some(entry.definition.clone());
        }
        let written = squash(&t.use_);
        // Traced on the model's own words, before the term's name is added.
        if usable_term_line(&written, entry, &source) {
            term.use_ = Some(shape_term_line(&written, &entry.term, &format!("{}\n{}", raw.outcome, raw.symptom)));
        }
        out.push(term);
    }
    out
}

/// At most this many replacements are recorded per structured brief; more would read as a glossary, not a prompt.
const MAX_UPGRADES: usize = 6;

/// An authored prompt uses as many terms as its content needs; the card lists them all, within reason.
const MAX_AUTHORED_UPGRADES: usize = 16;

/// Words in `said` that must survive into the term: names, numbers, file names, identifiers, quotes and any
/// capitalised word ("Stripe", "M1"), so an upgrade never renames something the speaker named.
fn protected_words(said: &str, user_terms: &[UserTerm]) -> Vec<String> {
    let mut out: Vec<String> = hard_specifics(said);
    out.extend(numbers_in(said));
    out.extend(user_terms.iter().filter(|t| said.contains(t.term.as_str())).map(|t| t.term.clone()));
    out.extend(
        js_re!(r"\b[A-Za-z]*[A-Z][A-Za-z0-9]*\b").find_iter(said).map(|m| m.as_str().to_string()).filter(|w| w != "I"),
    );
    out
}

/// The lexicon entry an upgrade's term is, when it is one: the same term, else one whose name and the upgrade's
/// share a form of two or more words ("layout shift (CLS)" is "cumulative layout shift").
fn entry_for<'a>(term: &str, entries: &Entries<'a>) -> Option<&'a LexiconEntry> {
    let folded = fold(term);
    let long_forms = |t: &str| -> Vec<String> {
        term_forms(t).into_iter().filter(|f| content_stems(f).len() >= 2).map(|f| f.replace('-', " ")).collect()
    };
    let mine = long_forms(term);
    let hay = folded.replace('-', " ");
    entries
        .list
        .iter()
        .find(|e| fold(&e.term) == folded)
        .or_else(|| {
            entries.list.iter().find(|e| {
                let theirs = fold(&e.term).replace('-', " ");
                long_forms(&e.term).iter().any(|f| hay.contains(f.as_str()))
                    || mine.iter().any(|f| theirs.contains(f.as_str()))
            })
        })
        .copied()
}

/// The replacements of the speaker's lay wording with the field's terms, for the user to learn ("you said X → Y").
/// Kept only when the speaker said the words (exactly, ignoring case), the term is new to the utterance, and every
/// name and number in the words survives into the term. The chosen lexicon terms' `replaces` count too. Empty
/// under vocabulary "keep".
fn ground_upgrades(
    raw: &[RawUpgrade],
    terms: &[TermUse],
    spoken: &str,
    entries: &Entries,
    prefs: &AgentPrefs,
    user_terms: &[UserTerm],
    max: usize,
) -> Vec<VocabularyUpgrade> {
    if prefs.vocabulary.unwrap_or_default() == Vocabulary::Keep {
        return Vec::new();
    }
    let mut offered: Vec<VocabularyUpgrade> = raw
        .iter()
        .map(|u| {
            let entry = entry_for(&u.term, entries);
            let why = Some(squash(&u.why))
                .filter(|w| !w.is_empty() && js::len16(w) <= 240)
                .or_else(|| entry.map(|e| e.definition.clone()))
                .unwrap_or_default();
            VocabularyUpgrade {
                said: squash(&u.said),
                term: squash(&u.term),
                why,
                entry_id: entry.map(|e| e.id.clone()),
            }
        })
        .collect();
    for t in terms {
        let Some(said) = t.replaces.as_deref() else { continue };
        if offered.iter().any(|o| o.entry_id.as_deref() == Some(t.entry_id.as_str())) {
            continue;
        }
        offered.push(VocabularyUpgrade {
            said: said.to_string(),
            term: t.term.clone(),
            why: entries.get(&t.entry_id).map(|e| e.definition.clone()).unwrap_or_default(),
            entry_id: Some(t.entry_id.clone()),
        });
    }
    let heard = fold(spoken);
    let mut out: Vec<VocabularyUpgrade> = Vec::new();
    for up in offered {
        let (said, term) = (fold(&up.said), fold(&up.term));
        // One replacement per phrase and per term: "wait till I stop typing" and "make it wait till I stop typing",
        // or "debounce" and "debouncing", are the same lesson.
        let stems = set(content_stems(&up.term));
        let fresh = !out.iter().any(|o| {
            let o_said = fold(&o.said);
            o_said.contains(&said) || said.contains(&o_said) || set(content_stems(&o.term)) == stems
        });
        let kept = protected_words(&up.said, user_terms).iter().all(|w| has_phrase(&term, &fold(w), true));
        if out.len() < max
            && fresh
            && kept
            && said != term
            && has_phrase(&heard, &said, false)
            && !names(spoken, &up.term)
            && js::len16(&up.term) <= 80
        {
            out.push(up);
        }
    }
    out
}

/// "beat (onset) detection" is named by "beat detection" or "onset detection".
fn term_forms(term: &str) -> Vec<String> {
    let Some(m) = js_re!(r"^(.*?)\s*\((.+)\)\s*(.*)$").captures(term) else {
        return vec![fold(term)];
    };
    let (before, inner, after) = (&m[1], &m[2], &m[3]);
    [format!("{before} {after}"), inner.to_string(), format!("{inner} {after}"), before.to_string()]
        .iter()
        .map(|f| fold(f))
        .filter(|f| f.len() > 2)
        .collect()
}

fn names(text: &str, term: &str) -> bool {
    let hay = fold(text).replace('-', " ");
    term_forms(term).iter().any(|f| has_phrase(&hay, &f.replace('-', " "), true))
}

/// Shape the model's term sentence. A head before a colon that only restates the outcome or symptom is
/// dropped. A sentence that applies the term without naming it is led by the term, because the name is the point.
fn shape_term_line(written: &str, term: &str, stated: &str) -> String {
    let mut line = written;
    if let Some(colon) = line.find(": ") {
        let colon16 = js::units_before(line, colon) as f64;
        if colon16 > 0.0 && colon16 < js::len16(line) as f64 * 0.7 {
            let head = &line[..colon];
            if !names(head, term) && coverage(head, &set(content_stems(stated))) >= 0.6 {
                line = &line[colon + 2..];
            }
        }
    }
    if names(line, term) {
        return js::upper_first(line);
    }
    let first = line.split(' ').next().unwrap_or("");
    let lowered = if first != "I" && js_re!(r"^[A-Z][a-z']*$").is_match(first) {
        js::lower_first(line)
    } else {
        line.to_string()
    };
    format!("{}: {lowered}", js::upper_first(term))
}

/// The model's sentence is used only if it stays one short sentence and every idea in it traces to what
/// the user said, the repo, or the lexicon entry. Otherwise the term's own words are used.
fn usable_term_line(line: &str, entry: &LexiconEntry, source: &HashSet<String>) -> bool {
    if line.is_empty() || js::len16(line) > 280 || line.contains('\n') {
        return false;
    }
    let mut grounded = source.clone();
    grounded.extend(content_stems(&format!(
        "{} {} {} {} {}",
        entry.term,
        entry.aliases.join(" "),
        entry.definition,
        entry.settles,
        entry.implies
    )));
    traced(line, &grounded) >= 0.6
}

/// Words a model pads a stack restatement with ("Use Next.js and Stripe as currently configured").
const RESTATING: &str = "use using uses stack current currently configured existing already set built build with for app project framework library libraries rendering render 3d 2d frontend backend database styling must keep stay";

/// True when a constraint only repeats the repo's stack, which the agent can already see.
pub fn restates_stack(line: &str, stack: &[String], utterance: &str) -> bool {
    let mut rest = format!(" {} ", fold(line));
    let said = format!(" {} ", fold(utterance));
    let mut mentioned = false;
    // Longest first, so "react-native" is removed before "react" can split it.
    let mut sorted: Vec<&String> = stack.iter().collect();
    sorted.sort_by_key(|s| std::cmp::Reverse(js::len16(s)));
    for name in sorted {
        let folded = fold(name);
        let parts: Vec<&str> = js_re!("[^a-z0-9]+").split(&folded).filter(|p| !p.is_empty()).collect();
        if parts.is_empty() {
            continue;
        }
        let re = js::re(&format!(r"\b{}(?:[\s.]*js)?\b", parts.join(r"[\s.\-]*")));
        if re.is_match(&rest) {
            if re.is_match(&said) {
                return false; // the speaker named it: their constraint
            }
            mentioned = true;
            rest = re.replace_all(&rest, " ").into_owned();
        }
    }
    mentioned && tokens(&rest).iter().all(|w| is_stopword(w) || RESTATING.split(' ').any(|r| r == w))
}

/// What the user said, including any answer to Sotto's question.
fn spoken(req: &CompileRequest) -> String {
    let answers = req.answers.as_ref().map(|a| a.values().cloned().collect::<Vec<_>>().join("\n")).unwrap_or_default();
    if answers.is_empty() { req.utterance.clone() } else { format!("{}\n{answers}", req.utterance) }
}

fn stem_set(lines: &[&str]) -> HashSet<String> {
    lines.iter().flat_map(|l| content_stems(l)).collect()
}

/// Drop lines another line already says (normalised wording, earlier lines, wins).
fn dedupe(lines: &[String], against: &[String]) -> Vec<String> {
    let mut out: Vec<String> = Vec::new();
    for line in lines {
        let repeated = against.iter().chain(&out).any(|o| coverage(line, &set(content_stems(o))) >= 0.8);
        if !repeated {
            out.push(line.clone());
        }
    }
    out
}

/// Specifics are the user's vivid phrases, said once.
fn tidy_specifics(
    raw: &RawIntent,
    followup: bool,
    constraints: &[String],
    terms: &[String],
    utterance: &str,
) -> Vec<String> {
    let said = set(content_stems(utterance));
    let mut elsewhere: Vec<&str> = vec![&raw.outcome];
    elsewhere.extend(constraints.iter().map(String::as_str));
    elsewhere.extend(raw.done_when.iter().map(String::as_str));
    elsewhere.extend(raw.avoid.iter().map(String::as_str));
    elsewhere.extend(terms.iter().map(String::as_str));
    if followup {
        elsewhere.push(&raw.symptom);
        elsewhere.extend(raw.keep.iter().map(String::as_str));
    }
    let covered = stem_set(&elsewhere);
    let constraint_stems = stem_set(&constraints.iter().map(String::as_str).collect::<Vec<_>>());
    let mut out = Vec::new();
    for spec in &raw.specifics {
        // Specifics are quoted as the user's words: words they didn't say can't be quoted as theirs.
        if coverage(spec, &said) < 0.75 {
            continue;
        }
        let hard = !hard_specifics(spec).is_empty() || !numbers_in(spec).is_empty();
        if !hard && content_stems(spec).len() < 2 {
            continue; // "realistic"
        }
        let share = coverage(spec, &covered);
        // A limit the constraints already state, in the user's raw words: the normalised one wins.
        let limit =
            js_re!(r"(?i)\b(can'?t|cannot|mustn'?t|shouldn'?t|don'?t|doesn'?t|without|never|no more than|at most)\b");
        if limit.is_match(spec) && coverage(spec, &constraint_stems) > 0.0 {
            continue;
        }
        if share >= 0.9 {
            continue;
        }
        let fragment = js_re!(r"(?i)^(so|which|because|and|but|or|like|then|plus|since)\b");
        if fragment.is_match(js::trim(spec)) && !hard && share >= 0.5 {
            continue;
        }
        out.push(spec.clone());
    }
    dedupe(&out, &[])
}

fn to_intent(raw: &RawIntent, mode: CompileMode, req: &CompileRequest, terms: &[TermUse]) -> Intent {
    let followup = mode == CompileMode::Followup;
    let stack = req.context.repo.as_ref().map(|r| r.stack.as_slice()).unwrap_or_default();
    let lines = term_lines(terms);
    let mut stated: Vec<&str> = vec![&raw.outcome, &raw.symptom];
    stated.extend(raw.done_when.iter().map(String::as_str));
    stated.extend(lines.iter().map(String::as_str));
    let stated = stem_set(&stated);
    let outcome = set(content_stems(&raw.outcome));
    let kept: Vec<String> = raw
        .constraints
        .iter()
        .filter(|c| {
            !restates_stack(c, stack, &req.utterance)
                // Said already by the outcome (small models echo the ramble into both).
                && coverage(c, &outcome) < 0.8
                // "Target iPhone.": a two-word label the outcome already carries.
                && !(js_re!(r"\s+").split(js::trim(c)).count() <= 2 && coverage(c, &stated) >= 0.8)
        })
        .cloned()
        .collect();
    let constraints = dedupe(&kept, &lines);
    let mut avoid_against = lines.clone();
    avoid_against.extend(constraints.iter().cloned());
    let mut suggestions = dedupe(&raw.suggestions, &[]);
    suggestions.truncate(3);
    // Specialist suggestions: compile mode only, never a repeat of what was said or suggested, never a link.
    let mut specialist = if followup {
        Vec::new()
    } else {
        let mut against = suggestions.clone();
        against.extend(raw.specifics.iter().cloned());
        against.extend(constraints.iter().cloned());
        dedupe(&raw.specialist, &against).into_iter().filter(|s| !js_re!(r"(?i)https?://|www\.").is_match(s)).collect()
    };
    specialist.truncate(4);
    Intent {
        outcome: raw.outcome.clone(),
        specifics: tidy_specifics(raw, followup, &constraints, &lines, &spoken(req)),
        avoid: dedupe(&raw.avoid, &avoid_against),
        done_when: dedupe(&raw.done_when, &[]),
        keep: if followup { dedupe(&raw.keep, &constraints) } else { Vec::new() },
        constraints,
        suggestions,
        specialist,
        scope: raw.scope,
        symptom: (followup && !raw.symptom.is_empty()).then(|| raw.symptom.clone()),
    }
}

/// Issues the user referred to by number ("issue 12", "#12", "PR 7").
fn referenced_issues(utterance: &str, context: &ContextPack) -> Vec<String> {
    let re = js_re!(r"(?i)(?:#|\b(?:issue|pr|pull request|ticket)\s*(?:number\s*)?#?)(\d+)\b");
    let nums: HashSet<i64> = re.captures_iter(utterance).filter_map(|c| c[1].parse().ok()).collect();
    context
        .issues
        .iter()
        .flatten()
        .filter(|i| nums.contains(&i.number))
        .map(|i| {
            let kind = if i.kind == IssueKind::Pr { "PR" } else { "Issue" };
            let url = i.url.as_deref().filter(|u| !u.is_empty()).map(|u| format!(" ({u})")).unwrap_or_default();
            format!("{kind} #{}: {}{url}", i.number, i.title)
        })
        .collect()
}

/// Folders too generic to point at from a word ("the source").
const GENERIC_DIRS: [&str; 9] = ["src", "lib", "packages", "apps", "dist", "build", "node_modules", "public", "vendor"];

/// Repo paths the user referred to: files named by basename, and folders whose name they said.
fn referenced_files(utterance: &str, context: &ContextPack) -> Vec<String> {
    let Some(repo) = &context.repo else { return Vec::new() };
    let paths: Vec<&str> = repo
        .dirty
        .iter()
        .map(String::as_str)
        .chain(repo.tree.iter().map(|t| t.split(' ').next().unwrap_or("")))
        .filter(|p| !p.is_empty())
        .collect();
    let mut out: Vec<String> = Vec::new();
    for name in hard_specifics(utterance) {
        if !js_re!(r"\.\w+$").is_match(&name) {
            continue;
        }
        let suffix = format!("/{name}");
        let hit = paths.iter().find(|p| **p == name || p.ends_with(&suffix));
        if let Some(hit) = hit
            && !out.iter().any(|o| o == hit)
        {
            out.push(hit.to_string());
        }
    }
    let said = set(content_stems(utterance));
    for p in &paths {
        let Some(dir) = p.strip_suffix('/') else { continue };
        let last = dir.rsplit('/').next().unwrap_or("");
        if js::len16(last) < 4 || GENERIC_DIRS.contains(&last.to_lowercase().as_str()) {
            continue;
        }
        if said.contains(&stem(&fold(last))) && !out.iter().any(|o| o == p) {
            out.push(p.to_string());
        }
        if out.len() >= 4 {
            break;
        }
    }
    out
}

/// "Global illumination" + its `settles` when the model gave no usable sentence.
fn term_fallback(t: &TermUse) -> String {
    let settles = js_re!(r"\.$").replace(js::trim(&t.settles), "").into_owned();
    let lowered = if js_re!("^[A-Z][a-z]").is_match(&settles) { js::lower_first(&settles) } else { settles };
    format!("{}: {lowered}.", js::upper_first(&t.term))
}

pub fn term_lines(terms: &[TermUse]) -> Vec<String> {
    terms.iter().map(|t| t.use_.clone().unwrap_or_else(|| term_fallback(t))).collect()
}

pub fn build_brief(
    intent: &Intent,
    terms: &[TermUse],
    mode: CompileMode,
    utterance: &str,
    context: &ContextPack,
    work: WorkGuidance,
) -> Brief {
    let mut written: Vec<&str> = vec![&intent.outcome];
    written.extend(intent.constraints.iter().map(String::as_str));
    written.extend(intent.done_when.iter().map(String::as_str));
    let written = fold(&written.join(" "));
    let selection = context.selection.as_ref().filter(|s| !js::trim(s).is_empty()).cloned();
    Brief {
        mode,
        intent: intent.clone(),
        symptom: intent.symptom.clone().unwrap_or_default(),
        terms: term_lines(terms),
        selection,
        references: {
            // Pack v2 adds the failing check, open review comments and matched issues; nothing for v1.
            let mut refs = referenced_issues(utterance, context);
            let rich = crate::context::cite::references(utterance, context, &refs);
            refs.extend(rich);
            refs
        },
        // A path the outcome already names isn't repeated on a Files line.
        files: {
            let mut files = referenced_files(utterance, context);
            for f in crate::context::cite::files(utterance, context) {
                if !files.contains(&f) {
                    files.push(f);
                }
            }
            files
        }
        .into_iter()
        .filter(|f| !written.contains(js_re!("/$").replace(&fold(f), "").as_ref()))
        .collect(),
        work,
        today: Some(context.gathered_at.get(..10).unwrap_or_default().to_string())
            .filter(|d| crate::js_re!(r"^\d{4}-\d{2}-\d{2}$").is_match(d)),
    }
}

/// The work types the cues find in what was said and the repo's stack, unless the target pins one.
fn cued_types(req: &CompileRequest) -> Vec<&'static WorkType> {
    let stack = req.context.repo.as_ref().map(|r| r.stack.join(", ")).unwrap_or_default();
    work_types(&req.utterance, &stack, req.target.work_type.as_deref())
}

/// The work types the request is and what they add. The cues decide; when they find nothing, the type the
/// extraction model picked (or the previous compile's, on a retarget) stands in. Clauses are phrased for what the
/// harness can see of the project. Follow-ups keep their short shape: they report the work type but add no clauses.
fn work_for(
    req: &CompileRequest,
    intent: &Intent,
    mode: CompileMode,
    picked: Option<&str>,
    profile: &super::profiles::Profile,
) -> WorkGuidance {
    let mut types = cued_types(req);
    if types.is_empty()
        && let Some(w) = picked.and_then(|id| catalog().work_type(id))
    {
        types.push(w);
    }
    // "Tell me what you find before fixing anything": whatever the work, nothing is changed yet.
    let read_only = catalog().read_only(&req.utterance);
    if mode != CompileMode::Compile {
        return WorkGuidance {
            work_type: types.first().map(|w| w.id.clone()),
            changes_code: types.first().is_none_or(|w| w.changes_code) && !read_only,
            ..Default::default()
        };
    }
    // The repo's stack states things too (Phaser is the engine; SwiftUI the UI framework).
    let stack = req.context.repo.as_ref().map(|r| r.stack.join(", ")).unwrap_or_default();
    let mut said = vec![req.utterance.as_str(), intent.outcome.as_str(), stack.as_str()];
    for list in [&intent.specifics, &intent.constraints, &intent.avoid, &intent.done_when] {
        said.extend(list.iter().map(String::as_str));
    }
    let view = ProjectView::of(profile.harness, req.context.repo.as_ref().map(|r| r.stack.as_slice()));
    let mut g = work_guidance(&types, &said.join("\n"), view);
    g.changes_code &= !read_only;
    g
}

/// A question is worth asking only if it offers at least two genuinely different readings.
fn gate(raw: &RawIntent, id: &str, answered: bool) -> Option<(String, String, Vec<String>, String)> {
    gate_on(&raw.question, &raw.options, &raw.why, id, answered)
}

fn gate_on(
    question: &str,
    raw_options: &[String],
    why: &str,
    id: &str,
    answered: bool,
) -> Option<(String, String, Vec<String>, String)> {
    if answered || question.is_empty() {
        return None;
    }
    let keys: Vec<String> = raw_options.iter().map(|o| content_stems(o).join(" ")).collect();
    let options: Vec<String> = raw_options
        .iter()
        .enumerate()
        .filter(|(i, _)| keys.iter().position(|k| *k == keys[*i]) == Some(*i))
        .map(|(_, o)| o.clone())
        .collect();
    if options.len() < 2 {
        return None;
    }
    let why = if why.is_empty() { "Each reading leads to a different build.".to_string() } else { why.to_string() };
    Some((id.to_string(), question.to_string(), options.into_iter().take(3).collect(), why))
}

/// The user's spelling of their own words, in every field the model wrote.
fn spell_intent(intent: Intent, user_terms: &[UserTerm]) -> Intent {
    if user_terms.is_empty() {
        return intent;
    }
    let fix = |s: &String| protect_spellings(s, user_terms);
    let all = |v: &Vec<String>| v.iter().map(fix).collect::<Vec<_>>();
    Intent {
        outcome: fix(&intent.outcome),
        specifics: all(&intent.specifics),
        constraints: all(&intent.constraints),
        avoid: all(&intent.avoid),
        done_when: all(&intent.done_when),
        keep: all(&intent.keep),
        suggestions: all(&intent.suggestions),
        specialist: all(&intent.specialist),
        scope: intent.scope,
        symptom: intent.symptom.as_ref().map(|s| if s.is_empty() { s.clone() } else { fix(s) }),
    }
}

fn spell_terms(terms: Vec<TermUse>, user_terms: &[UserTerm]) -> Vec<TermUse> {
    if user_terms.is_empty() {
        return terms;
    }
    terms
        .into_iter()
        .map(|mut t| {
            if let Some(u) = t.use_.as_ref().filter(|u| !u.is_empty()) {
                t.use_ = Some(protect_spellings(u, user_terms));
            }
            t
        })
        .collect()
}

/// What the preferences leave in the rendered prompt. The intent itself keeps everything.
fn shown(intent: &Intent, prefs: &AgentPrefs) -> Intent {
    let mut out = intent.clone();
    if prefs.done_when == Some(false) {
        out.done_when = Vec::new();
    }
    if prefs.keep_verbatim == Some(false) {
        out.specifics.retain(|s| hard_specifics(s).len() + numbers_in(s).len() > 0);
    }
    out
}

/// What the target tool can do, for the extraction call: specialist suggestions should be ones it can act on.
fn tool_line(harness: &Harness) -> &'static str {
    match harness.capability.deliverable {
        DeliverableKind::Reply => {
            "A chat tab: it can't open the speaker's files or run code, so everything comes back in its reply."
        }
        DeliverableKind::Builder => "An app builder: it builds in its own project and live preview.",
        _ if harness.surface.runs_commands => "A coding agent: it edits the repo and can run commands and tests.",
        _ => "A coding agent: it edits the repo but can't run commands.",
    }
}

/// The model the render is tuned for: the user's preference, else the one the target names (the Mac app sends the
/// tool's model picker), else the one the context gatherer saw locally, else the harness default (in `resolve`).
fn target_for(req: &CompileRequest, prefs: &AgentPrefs) -> Target {
    let named = |m: &Option<String>| m.as_deref().map(str::trim).filter(|m| !m.is_empty()).map(str::to_string);
    let model = named(&prefs.model)
        .or_else(|| named(&req.target.model))
        .or_else(|| named(&crate::context::model::for_target(&req.context, &req.target)));
    Target { model, ..req.target.clone() }
}

/// A rendered prompt and what was checked about it.
struct Finished {
    prompt: String,
    fidelity: FidelityReport,
    profile: String,
    work_type: Option<String>,
    /// The upgrades whose term the prompt actually says.
    upgrades: Vec<VocabularyUpgrade>,
}

#[allow(clippy::too_many_arguments)]
fn finish(
    req: &CompileRequest,
    mode: CompileMode,
    intent: &Intent,
    terms: &[TermUse],
    upgrades: &[VocabularyUpgrade],
    entries: &Entries,
    on_stage: Option<OnStage>,
    prefs: &AgentPrefs,
    user_terms: &[UserTerm],
    picked: Option<&str>,
) -> Finished {
    let profile = resolve_profile(&target_for(req, prefs));
    if let Some(f) = on_stage {
        f(Stage::Render, None);
    }
    let mut visible = shown(intent, prefs);
    let work = work_for(req, &visible, mode, picked, &profile);
    // A suggestion the model's own guidance contradicts ("keep a regression test" beside "skip new tests") is left out.
    let model_clauses = profile.clauses(&visible, mode, &work);
    visible.specialist.retain(|s| !catalog().contradicts(&model_clauses, s));
    let work_type = work.work_type.clone();
    let brief = build_brief(&visible, terms, mode, &req.utterance, &req.context, work);
    let prompt = render(&brief, &profile);
    if let Some(f) = on_stage {
        f(Stage::Fidelity, None);
    }
    let upgrades: Vec<VocabularyUpgrade> = upgrades.iter().filter(|u| names(&prompt, &u.term)).cloned().collect();
    let said = if user_terms.is_empty() { spoken(req) } else { protect_spellings(&spoken(req), user_terms) };
    let user_words: Vec<String> = user_terms.iter().map(|t| t.term.clone()).collect();
    let fidelity = check_fidelity(&FidelityInput {
        utterance: &said,
        context: &req.context,
        intent: &visible,
        symptom: visible.symptom.as_deref(),
        terms,
        term_lines: &brief.terms,
        prompt: &prompt,
        entries,
        suggestions_label: SUGGESTIONS_LABEL,
        user_terms: &user_words,
        upgrades: &upgrades,
    });
    Finished { prompt, fidelity, profile: profile.id, work_type, upgrades }
}

fn compile_verbatim(req: &CompileRequest, options: &CompileOptions, start: Instant) -> Result<CompiledPrompt, Error> {
    let raw = polish_dictation(options.llm, &req.utterance, options.cancel)?;
    let text = protect_spellings(&raw.text, options.user_terms);
    let folded = fold(&text);
    let missing = hard_specifics(&req.utterance).iter().filter(|h| !folded.contains(&fold(h))).count();
    Ok(CompiledPrompt {
        prompt: text.clone(),
        intent: Intent { outcome: text, ..Default::default() },
        terms: Vec::new(),
        fidelity: FidelityReport {
            specifics_preserved: missing == 0,
            untraced_claims: if raw.fell_back {
                vec!["The model changed your words; used a plain clean-up instead.".to_string()]
            } else {
                Vec::new()
            },
            ungrounded_terms: Vec::new(),
        },
        profile: format!("{}/verbatim@1", req.target.agent.as_str()),
        timings: Timings { total_ms: elapsed(start), llm_ms: Some(raw.llm_ms), ..Default::default() },
        work_type: None,
        upgrades: Vec::new(),
        depth: None,
    })
}

fn term_count(n: usize) -> String {
    if n == 1 { "1 term found".to_string() } else { format!("{n} terms found") }
}

/// Compile a rambled utterance. Returns a question instead when two readings would produce different
/// builds; pass the answer back in `answers[question.id]`.
/// (The app and CLI go through compile_streaming; tests and evals call this.)
#[cfg_attr(not(test), allow(dead_code))]
pub fn compile(req: &CompileRequest, options: &CompileOptions) -> Result<CompileResult, Error> {
    compile_streaming(req, options, None)
}

/// Called with a preview of the prompt while the model's reply streams in.
pub type OnPartial<'a> = &'a (dyn Fn(&str) + Sync);

/// `compile`, calling `on_partial` with the prompt rendered from the reply so far, on wires that stream. A
/// preview can differ from the result (a later field changes it, or the reply ends in a question).
pub fn compile_streaming(
    req: &CompileRequest,
    options: &CompileOptions,
    on_partial: Option<OnPartial>,
) -> Result<CompileResult, Error> {
    let start = Instant::now();
    if js_re!(r"[.!?\s]").replace_all(&clean_dictation(&req.utterance), "").is_empty() {
        return Err(Error::compile(
            CompileCode::EmptyUtterance,
            "Nothing to compile: no words were heard.",
            "Hold the key and speak again.",
        ));
    }
    let mode = req.mode.unwrap_or_else(|| infer_mode(req));
    if mode == CompileMode::Verbatim {
        return compile_verbatim(req, options, start).map(CompileResult::Prompt);
    }

    let entries = index_entries(options.lexicons)?;
    let candidates = retrieve(&req.utterance, &req.context, options.lexicons);
    if let Some(f) = options.on_stage {
        f(Stage::Lexicon, Some(&term_count(candidates.len())));
    }
    let id = question_id(&req.utterance);
    let answer =
        req.answers.as_ref().and_then(|a| a.get(&id)).map(|a| js::trim(a).to_string()).filter(|a| !a.is_empty());

    let prefs = &options.prefs;
    let user_terms = options.user_terms;
    let names = heard_terms(&spoken(req), user_terms);

    if let Some(f) = options.on_stage {
        f(Stage::Intent, None);
    }
    let cued = if mode == CompileMode::Compile { cued_types(req) } else { Vec::new() };
    let profile = resolve_profile(&target_for(req, prefs));
    let said =
        format!("{}\n{}", req.utterance, req.context.repo.as_ref().map(|r| r.stack.join(", ")).unwrap_or_default());
    let input = AuthorInput {
        purpose: Purpose::Compile,
        text: &req.utterance,
        mode,
        context: &req.context,
        candidates: &candidates,
        answered: answer.as_deref(),
        names: &names,
        vocabulary: prefs.vocabulary.unwrap_or_default(),
        ask_question: prefs.ask_question != Some(false),
        done_when: prefs.done_when != Some(false),
        work: &cued,
        said: &said,
        profile: &profile,
        tool: tool_line(profile.harness),
    };
    let no_question = answer.is_some() || prefs.ask_question == Some(false);
    let keep = must_keep(&spoken(req), user_terms);
    // A reply that asks its question has no prompt yet: there is nothing to check until the answer comes.
    let check = |a: &Authored| {
        if !no_question && !a.question.trim().is_empty() {
            return Vec::new();
        }
        missing(&keep, &protect_spellings(&a.prompt, user_terms))
    };
    let shape = |raw: &RawIntent| {
        let max_terms = if raw.scope == Scope::Minimal || mode == CompileMode::Followup { 1 } else { 2 };
        let terms = spell_terms(ground_terms(raw, &candidates, req, max_terms), user_terms);
        let intent = spell_intent(to_intent(raw, mode, req, &terms), user_terms);
        let upgrades = ground_upgrades(&raw.upgrades, &terms, &spoken(req), &entries, prefs, user_terms, MAX_UPGRADES);
        (terms, intent, upgrades)
    };
    let reply = match on_partial {
        None => author(options.llm, &input, options.cancel, None, &check)?,
        Some(emit) => {
            let preview = |text: &str| -> Option<String> {
                if let Some(prompt) = partial_prompt(text) {
                    return preview_text(&prompt, &profile, user_terms);
                }
                // A reply in the structured-brief shape previews through the renderer.
                let raw = super::preview::partial_json(text).and_then(|j| parse_intent(&j).ok())?;
                if gate(&raw, &id, no_question).is_some() {
                    return None;
                }
                let (terms, intent, upgrades) = shape(&raw);
                let picked = Some(raw.work_type.as_str()).filter(|w| !w.is_empty());
                Some(finish(req, mode, &intent, &terms, &upgrades, &entries, None, prefs, user_terms, picked).prompt)
            };
            super::preview::with_previews(
                |sink| author(options.llm, &input, options.cancel, Some(sink), &check),
                &preview,
                emit,
            )?
        }
    };
    let call = match reply {
        Reply::Authored(call) => call,
        Reply::Brief { text, llm_ms } => {
            let raw = parse_intent(&text).map_err(|problems| {
                Error::compile(
                    CompileCode::IntentInvalid,
                    format!("The model {} returned an unusable brief ({}).", options.llm.id(), problems.join("; ")),
                    "Try again, or switch to a stronger model for compiling. Verbatim mode still works with this one.",
                )
            })?;
            return Ok(brief_result(req, mode, &raw, &id, no_question, llm_ms, start, options, &shape, &entries));
        }
    };
    let authored = call.authored;
    if let Some((id, question, options_, why)) =
        gate_on(&authored.question, &authored.options, &authored.why, &id, no_question)
    {
        if let Some(f) = options.on_stage {
            f(Stage::Question, None);
        }
        return Ok(CompileResult::Question(ClarifyingQuestion {
            id,
            question,
            options: options_,
            why,
            timings: Timings { total_ms: elapsed(start), llm_ms: Some(call.llm_ms), ..Default::default() },
        }));
    }
    if authored.prompt.is_empty() {
        return Err(Error::compile(
            CompileCode::IntentInvalid,
            format!("The model {} answered with neither a prompt nor a question.", options.llm.id()),
            "Try again, or switch to a stronger model for compiling. Verbatim mode still works with this one.",
        ));
    }
    let done = finish_authored(&AuthoredRun {
        spoken: &spoken(req),
        context: &req.context,
        authored: &authored,
        profile: &profile,
        entries: &entries,
        prefs,
        user_terms,
        keep: &keep,
        learn: req.learn == Some(true),
        on_stage: options.on_stage,
    });
    let work_type = cued
        .first()
        .map(|w| w.id.clone())
        .or_else(|| Some(authored.work_type.clone()).filter(|w| catalog().work_type(w).is_some()));
    Ok(CompileResult::Prompt(CompiledPrompt {
        prompt: done.prompt,
        fidelity: done.fidelity,
        profile: authored_profile_id(&profile),
        intent: done.intent,
        terms: done.terms,
        timings: Timings { total_ms: elapsed(start), llm_ms: Some(call.llm_ms), ..Default::default() },
        work_type,
        upgrades: done.upgrades,
        depth: Some(authored.depth.as_str().to_string()),
    }))
}

/// A structured brief's terms, intent and upgrades, grounded and spelled.
type Shape<'a> = dyn Fn(&RawIntent) -> (Vec<TermUse>, Intent, Vec<VocabularyUpgrade>) + 'a;

/// A reply in the structured-brief shape, rendered by the deterministic renderer (profile `@1`).
#[allow(clippy::too_many_arguments)]
fn brief_result(
    req: &CompileRequest,
    mode: CompileMode,
    raw: &RawIntent,
    id: &str,
    no_question: bool,
    llm_ms: u64,
    start: Instant,
    options: &CompileOptions,
    shape: &Shape,
    entries: &Entries,
) -> CompileResult {
    if let Some((id, question, options_, why)) = gate(raw, id, no_question) {
        if let Some(f) = options.on_stage {
            f(Stage::Question, None);
        }
        return CompileResult::Question(ClarifyingQuestion {
            id,
            question,
            options: options_,
            why,
            timings: Timings { total_ms: elapsed(start), llm_ms: Some(llm_ms), ..Default::default() },
        });
    }
    let (terms, intent, upgrades) = shape(raw);
    let picked = Some(raw.work_type.as_str()).filter(|w| !w.is_empty());
    let done = finish(
        req,
        mode,
        &intent,
        &terms,
        &upgrades,
        entries,
        options.on_stage,
        &options.prefs,
        options.user_terms,
        picked,
    );
    CompileResult::Prompt(CompiledPrompt {
        prompt: done.prompt,
        fidelity: done.fidelity,
        profile: done.profile,
        intent,
        terms,
        timings: Timings { total_ms: elapsed(start), llm_ms: Some(llm_ms), ..Default::default() },
        work_type: done.work_type,
        upgrades: done.upgrades,
        depth: None,
    })
}

/// Authored prompts report version 2 of the profile: same harness and layout, the model's own text.
fn authored_profile_id(profile: &super::profiles::Profile) -> String {
    format!("{}@2", profile.id.trim_end_matches("@1"))
}

/// A streaming preview: the prompt so far, cut back to the last whole word, in the target's form.
fn preview_text(prompt: &str, profile: &super::profiles::Profile, user_terms: &[UserTerm]) -> Option<String> {
    let cut = &prompt[..prompt.rfind(char::is_whitespace)?];
    let cut = cut.trim_end();
    if cut.chars().count() < 12 {
        return None;
    }
    Some(surface::adapt(&protect_spellings(cut, user_terms), profile))
}

/// What the speaker said exactly that the prompt must carry: names, files, identifiers, quotes, links, numbers
/// (as digits or words) and their own terms.
pub fn must_keep(spoken: &str, user_terms: &[UserTerm]) -> Vec<String> {
    let mut out = hard_specifics(spoken);
    for link in super::fidelity::links_in(spoken) {
        if !out.contains(&link) {
            out.push(link);
        }
    }
    for n in numbers_in(spoken) {
        if !out.iter().any(|o| numbers_in(o).contains(&n)) {
            out.push(n);
        }
    }
    for w in super::text::tokens(spoken) {
        if let Some(n) = super::text::number_word(&w).filter(|_| !matches!(w.as_str(), "one" | "zero"))
            && !out.iter().any(|o| o == &w || o == n)
        {
            out.push(w);
        }
    }
    for t in heard_terms(spoken, user_terms) {
        if !out.contains(&t.term) {
            out.push(t.term);
        }
    }
    out
}

/// The items of `keep` the prompt doesn't carry. Case and spacing are ignored ("200ms" is "200 ms"); a number may be
/// written as digits or as a word.
pub fn missing(keep: &[String], prompt: &str) -> Vec<String> {
    let squash = |s: &str| fold(s).replace([' ', '\u{a0}'], "");
    let hay = squash(prompt);
    let digits = numbers_in(&super::text::with_digits(prompt));
    keep.iter()
        .filter(|k| {
            if let Some(n) = super::text::number_word(&k.to_lowercase()) {
                return !digits.iter().any(|d| d == n) && !hay.contains(&squash(k));
            }
            if js_re!(r"^\d+(?:\.\d+)?$").is_match(k) {
                return !numbers_in(prompt).contains(k) && !digits.contains(k);
            }
            !hay.contains(&squash(k))
        })
        .cloned()
        .collect()
}

struct AuthoredRun<'a> {
    spoken: &'a str,
    context: &'a ContextPack,
    authored: &'a Authored,
    profile: &'a super::profiles::Profile,
    entries: &'a Entries<'a>,
    prefs: &'a AgentPrefs,
    user_terms: &'a [UserTerm],
    keep: &'a [String],
    learn: bool,
    on_stage: Option<OnStage<'a>>,
}

struct AuthoredDone {
    prompt: String,
    intent: Intent,
    terms: Vec<TermUse>,
    upgrades: Vec<VocabularyUpgrade>,
    fidelity: FidelityReport,
}

/// Spelling, the target's surface, the upgrades the prompt really uses, and the fidelity checks.
fn finish_authored(run: &AuthoredRun) -> AuthoredDone {
    if let Some(f) = run.on_stage {
        f(Stage::Render, None);
    }
    let text = protect_spellings(&run.authored.prompt, run.user_terms);
    let prompt = surface::adapt(&text, run.profile);
    if let Some(f) = run.on_stage {
        f(Stage::Fidelity, None);
    }
    // Only upgrades the prompt really names compete for a phrase: one that isn't there must not crowd out one that is.
    let written: Vec<RawUpgrade> = run.authored.upgrades.iter().filter(|u| names(&prompt, &u.term)).cloned().collect();
    let upgrades: Vec<VocabularyUpgrade> =
        ground_upgrades(&written, &[], run.spoken, run.entries, run.prefs, run.user_terms, MAX_AUTHORED_UPGRADES)
            .into_iter()
            .filter(|u| names(&prompt, &u.term))
            .collect();
    let terms: Vec<TermUse> = upgrades
        .iter()
        .filter_map(|u| {
            let entry = run.entries.get(u.entry_id.as_deref()?)?;
            Some(TermUse {
                term: u.term.clone(),
                entry_id: entry.id.clone(),
                replaces: Some(u.said.clone()),
                settles: entry.settles.clone(),
                use_: None,
                gloss: run.learn.then(|| entry.definition.clone()),
            })
        })
        .collect();
    let lost = missing(run.keep, &prompt);
    let fidelity = FidelityReport {
        specifics_preserved: lost.is_empty(),
        untraced_claims: authored_claims(&prompt, run.spoken, run.context, &lost),
        ungrounded_terms: Vec::new(),
    };
    let intent = Intent {
        outcome: surface::outcome(&prompt),
        specifics: run.keep.iter().filter(|k| !lost.contains(k)).cloned().collect(),
        scope: run.authored.scope,
        ..Default::default()
    };
    AuthoredDone { prompt, intent, terms, upgrades, fidelity }
}

/// What an authored prompt says that nothing grounds: what it dropped, numbers stated as requirements that neither
/// the speaker nor the project gave (a starting value offered as one is fine), and file paths the project doesn't
/// have outside a sentence that creates them.
fn authored_claims(prompt: &str, spoken: &str, context: &ContextPack, lost: &[String]) -> Vec<String> {
    let mut out: Vec<String> = lost.iter().map(|l| format!("Dropped what you said: \"{l}\"")).collect();
    let source = format!("{spoken}\n{}", context_text(context));
    let known_numbers: HashSet<String> = numbers_in(&super::text::with_digits(&source)).into_iter().collect();
    let neutral = surface::neutral(prompt);
    let hedge = js_re!(
        r"(?i)\b(around|about|roughly|approx\w*|start(?:ing)? (?:at|with|from|around)|e\.g\.|for example|tune|typical(?:ly)?|or so|default|such as|say)\b|~"
    );
    let creates = js_re!(r"(?i)\b(add|create|new|introduce|write|generate|scaffold|put)\b");
    let folded_source = fold(&source);
    let mut fenced = false;
    for line in neutral.split('\n') {
        if line.trim_start().starts_with("```") {
            fenced = !fenced;
            continue;
        }
        if fenced || line.starts_with("## ") {
            continue;
        }
        let body = js_re!(r"^\s*(?:[-*]|\d+[.)])\s+").replace(line, "");
        // Dates and times are facts from the context, not requirements.
        let body = js_re!(r"\b\d{4}-\d{2}-\d{2}(?:[T ][\d:.]+Z?)?\b|\b\d{1,2}:\d{2}\b").replace_all(&body, "");
        for sentence in js_re!(r"(?:[.!?;]\s+)").split(&body) {
            if !hedge.is_match(sentence) {
                for m in js_re!(
                    r"\b(\d+(?:\.\d+)?)\s?(%|fps|ms|px|pt|s|sec|seconds|minutes|hz|khz|db|lufs|kb|mb|gb|x|k|mm|cm|°)?"
                )
                .captures_iter(sentence)
                {
                    let n = &m[1];
                    if known_numbers.contains(n) || js_re!(r"^\d$").is_match(n) && m.get(2).is_none() {
                        continue;
                    }
                    let claim = format!("Number not from you or the project: {}", js::trim(&m[0]));
                    if !out.contains(&claim) {
                        out.push(claim);
                    }
                }
            }
            if !creates.is_match(sentence) {
                for m in js_re!(r"`([^`\s]+/[^`\s]*|[^`\s/]+\.[A-Za-z0-9]{1,6})`").captures_iter(sentence) {
                    let path = m[1].trim_end_matches('/');
                    let base = path.rsplit('/').next().unwrap_or(path);
                    let file_like = path.contains('/') || js_re!(r"\.(?:[a-z]{1,5})$").is_match(path);
                    let code_like = js_re!(r"\(|\)|::|=").is_match(path)
                        || js_re!(r"^[A-Za-z_]\w*\.[A-Za-z_]\w*$").is_match(path) && !surface::is_file(path);
                    if file_like && !code_like && !folded_source.contains(&fold(base)) {
                        let claim = format!("Path not in the project: {path}");
                        if !out.contains(&claim) {
                            out.push(claim);
                        }
                    }
                }
            }
        }
    }
    out
}

/// What prompt.suggest is asked about: a draft typed into the target's input box, and where it is.
pub struct SuggestRequest<'a> {
    pub text: &'a str,
    pub target: &'a Target,
    pub context: &'a ContextPack,
}

/// Longest draft the coach reads; anything longer is a pasted document, not a prompt being typed.
const SUGGEST_MAX_CHARS: usize = 8000;

/// The cheap local check before any model call: is this a request worth rewriting at all? Too short, too long, an
/// acknowledgement or a bare reply to the agent ("yes", "do it", "thanks") is not.
pub fn worth_trying(text: &str) -> bool {
    let t = js::trim(text);
    let words = t.split_whitespace().count();
    if words < 5 || t.chars().count() < 24 || t.chars().count() > SUGGEST_MAX_CHARS {
        return false;
    }
    if !t.chars().any(char::is_alphabetic) {
        return false;
    }
    let ack = js_re!(
        r"(?i)^(?:ok(?:ay)?|k|yes|yeah|yep|yup|no|nope|sure|thanks?|thank you|thx|ty|lgtm|looks good|sounds good|great|nice|cool|perfect|awesome|do it|go ahead|go for it|continue|keep going|proceed|ship it|that works|works|done|good|right|correct|exactly)\b[\s,.!]*(?:(?:thanks?|thank you|man|bro|mate|please|pls|now|then|again|it|that|this)\b[\s,.!]*){0,4}$"
    );
    // "ok continue with the next one please": telling the agent to carry on is not a prompt to rewrite.
    let carry_on = js_re!(
        r"(?i)^(?:(?:ok(?:ay)?|alright|yes|yeah|sure|great|cool|nice|perfect|thanks?)\b[\s,.!]*)?(?:continue|keep going|carry on|go on|proceed|next)\b(?:\s+(?:with|on|to)\s+(?:the\s+)?(?:next|rest)(?:\s+(?:one|step|task|part|item|bit))?)?[\s,.!]*(?:(?:please|pls|thanks?|thank you)\b[\s,.!]*)?$"
    );
    !ack.is_match(t) && !carry_on.is_match(t)
}

/// Token overlap of two texts (content stems), 0 to 1: a rewrite this close to the draft changes nothing.
fn similarity(a: &str, b: &str) -> f64 {
    let (x, y) = (set(content_stems(a)), set(content_stems(b)));
    if x.is_empty() || y.is_empty() {
        return 0.0;
    }
    x.intersection(&y).count() as f64 / x.union(&y).count() as f64
}

/// "Names it: a, b, c" from the terms, under 70 characters.
fn gist_from(upgrades: &[VocabularyUpgrade]) -> String {
    let mut out = String::from("Names it:");
    for (i, u) in upgrades.iter().enumerate() {
        let next = format!("{}{} {}", out, if i == 0 { "" } else { "," }, u.term);
        if next.chars().count() > 70 {
            break;
        }
        out = next;
    }
    if upgrades.is_empty() || out == "Names it:" { "Sharper wording, same request".into() } else { out }
}

fn short_gist(gist: &str) -> String {
    let g = squash(gist);
    if g.chars().count() <= 70 {
        return g;
    }
    let cut: String = g.chars().take(69).collect();
    let cut = cut.rsplit_once(' ').map_or(cut.as_str(), |(a, _)| a).trim_end_matches([',', ';', ':']).to_string();
    format!("{cut}…")
}

fn nothing(start: Instant, llm_ms: Option<u64>) -> PromptSuggestion {
    PromptSuggestion {
        worth: false,
        prompt: String::new(),
        upgrades: Vec::new(),
        gist: String::new(),
        timings: Timings { total_ms: elapsed(start), llm_ms, ..Default::default() },
    }
}

/// prompt.suggest: rewrite a typed draft with the same expert engine, never asking. Comes back with `worth` false
/// (and nothing else) when the draft isn't worth rewriting: decided locally first where possible, then by the model,
/// then by how much the rewrite actually changed.
pub fn suggest(
    req: &SuggestRequest,
    options: &CompileOptions,
    on_partial: Option<OnPartial>,
) -> Result<PromptSuggestion, Error> {
    let start = Instant::now();
    if !worth_trying(req.text) {
        return Ok(nothing(start, None));
    }
    let entries = index_entries(options.lexicons)?;
    let candidates = retrieve(req.text, req.context, options.lexicons);
    if let Some(f) = options.on_stage {
        f(Stage::Lexicon, Some(&term_count(candidates.len())));
    }
    let prefs = &options.prefs;
    let user_terms = options.user_terms;
    let names = heard_terms(req.text, user_terms);
    let stack = req.context.repo.as_ref().map(|r| r.stack.join(", ")).unwrap_or_default();
    let cued = work_types(req.text, &stack, req.target.work_type.as_deref());
    let compile_req = CompileRequest {
        utterance: req.text.to_string(),
        target: req.target.clone(),
        context: req.context.clone(),
        mode: Some(CompileMode::Compile),
        learn: None,
        answers: None,
    };
    let profile = resolve_profile(&target_for(&compile_req, prefs));
    let said = format!("{}\n{stack}", req.text);
    let input = AuthorInput {
        purpose: Purpose::Suggest,
        text: req.text,
        mode: CompileMode::Compile,
        context: req.context,
        candidates: &candidates,
        answered: None,
        names: &names,
        vocabulary: prefs.vocabulary.unwrap_or_default(),
        ask_question: false,
        done_when: prefs.done_when != Some(false),
        work: &cued,
        said: &said,
        profile: &profile,
        tool: tool_line(profile.harness),
    };
    if let Some(f) = options.on_stage {
        f(Stage::Intent, None);
    }
    let keep = must_keep(req.text, user_terms);
    let check =
        |a: &Authored| if a.worth { missing(&keep, &protect_spellings(&a.prompt, user_terms)) } else { Vec::new() };
    let reply = match on_partial {
        None => author(options.llm, &input, options.cancel, None, &check)?,
        Some(emit) => {
            let preview = |text: &str| partial_prompt(text).and_then(|p| preview_text(&p, &profile, user_terms));
            super::preview::with_previews(
                |sink| author(options.llm, &input, options.cancel, Some(sink), &check),
                &preview,
                emit,
            )?
        }
    };
    let Reply::Authored(call) = reply else { return Ok(nothing(start, None)) };
    let authored = call.authored;
    if !authored.worth || authored.prompt.is_empty() || similarity(&authored.prompt, req.text) >= 0.9 {
        return Ok(nothing(start, Some(call.llm_ms)));
    }
    let done = finish_authored(&AuthoredRun {
        spoken: req.text,
        context: req.context,
        authored: &authored,
        profile: &profile,
        entries: &entries,
        prefs,
        user_terms,
        keep: &keep,
        learn: false,
        on_stage: options.on_stage,
    });
    // A rewrite that loses something the person typed exactly is not offered.
    if !done.fidelity.specifics_preserved {
        return Ok(nothing(start, Some(call.llm_ms)));
    }
    let gist = if authored.gist.is_empty() { gist_from(&done.upgrades) } else { short_gist(&authored.gist) };
    Ok(PromptSuggestion {
        worth: true,
        prompt: done.prompt,
        upgrades: done.upgrades,
        gist,
        timings: Timings { total_ms: elapsed(start), llm_ms: Some(call.llm_ms), ..Default::default() },
    })
}

pub struct RetargetOptions<'a> {
    pub lexicons: &'a [Lexicon],
    /// The new target agent's preferences.
    pub prefs: AgentPrefs,
    pub user_terms: &'a [UserTerm],
}

/// Re-render a compiled prompt for another target (or with learn mode toggled): zero model calls.
/// `request` is the original request with the new target; its utterance and context are reused for fidelity.
pub fn retarget(
    previous: &CompiledPrompt,
    request: &CompileRequest,
    options: &RetargetOptions,
) -> Result<CompiledPrompt, Error> {
    let start = Instant::now();
    let mode = request.mode.unwrap_or_else(|| infer_mode(request));
    if mode == CompileMode::Verbatim || previous.profile.ends_with("/verbatim@1") {
        return Ok(CompiledPrompt {
            profile: format!("{}/verbatim@1", request.target.agent.as_str()),
            timings: Timings { total_ms: elapsed(start), llm_ms: None, ..Default::default() },
            ..previous.clone()
        });
    }
    let entries = index_entries(options.lexicons)?;
    let learn = request.learn.unwrap_or(false);
    if previous.profile.ends_with("@2") {
        // An authored prompt: the same text, in the new target's form.
        let profile = resolve_profile(&target_for(request, &options.prefs));
        let terms = previous
            .terms
            .iter()
            .map(|t| TermUse {
                gloss: learn.then(|| entries.get(&t.entry_id).map(|e| e.definition.clone())).flatten(),
                ..t.clone()
            })
            .collect();
        return Ok(CompiledPrompt {
            prompt: surface::adapt(&previous.prompt, &profile),
            profile: authored_profile_id(&profile),
            terms,
            timings: Timings { total_ms: elapsed(start), llm_ms: None, ..Default::default() },
            ..previous.clone()
        });
    }
    let terms: Vec<TermUse> = previous
        .terms
        .iter()
        .map(|t| {
            let definition = entries.get(&t.entry_id).map(|e| e.definition.clone()).filter(|d| !d.is_empty());
            TermUse { gloss: if learn { definition } else { None }, ..t.clone() }
        })
        .collect();
    let user_terms = options.user_terms;
    let intent = spell_intent(previous.intent.clone(), user_terms);
    let spelled = spell_terms(terms, user_terms);
    // The upgrades describe the intent's wording, which a re-render keeps: they carry over for every target.
    let done = finish(
        request,
        mode,
        &intent,
        &spelled,
        &previous.upgrades,
        &entries,
        None,
        &options.prefs,
        user_terms,
        previous.work_type.as_deref(),
    );
    Ok(CompiledPrompt {
        prompt: done.prompt,
        fidelity: done.fidelity,
        profile: done.profile,
        intent,
        terms: spelled,
        timings: Timings { total_ms: elapsed(start), llm_ms: None, ..Default::default() },
        work_type: done.work_type,
        upgrades: done.upgrades,
        depth: None,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::contracts::{AgentKind, AppContext, Role};
    use crate::core::builtin_lexicons;
    use crate::core::test_helpers::{FakeLlm, intent_reply, pack, repo, session};
    use serde_json::json;
    use std::sync::Mutex;

    const POOL: &str = "um so I want like a first person walk through an abandoned swimming pool, broken tiles, a little water left in the deep end, and low sunlight coming through the broken windows, I want to see it hit the wet tiles and light up a wall the sun never touches";

    fn target(agent: AgentKind, model: Option<&str>) -> Target {
        Target { model: model.map(String::from), ..Target::agent(agent) }
    }

    fn request(utterance: &str, target: Target, context: ContextPack) -> CompileRequest {
        CompileRequest { utterance: utterance.into(), target, context, mode: None, learn: None, answers: None }
    }

    fn pool_request() -> CompileRequest {
        let mut context = pack();
        context.repo = Some(repo(&["three.js", "vite", "typescript"]));
        request(POOL, target(AgentKind::ClaudeCode, Some("claude-opus-5-5")), context)
    }

    fn pool_reply() -> String {
        intent_reply(json!({
            "outcome": "Build a first-person walk through an abandoned swimming pool, running in the browser.",
            "specifics": [
                "broken tiles, a little water left in the deep end",
                "low sunlight coming through the broken windows",
                "I want to see it hit the wet tiles and light up a wall the sun never touches"
            ],
            "constraints": ["Build it in the existing three.js app."],
            "avoid": ["a horror game"],
            "doneWhen": ["From the deep end, the wall opposite the windows is lit only by bounced sunlight."],
            "suggestions": ["Footstep echoes that change between the tiles and the water."],
            "terms": [{
                "id": "graphics/global-illumination",
                "replaces": "light up a wall the sun never touches",
                "use": "Sunlight bouncing onto a wall the sun never touches is global illumination: work out what can be baked ahead of time and what has to react as I move."
            }]
        }))
    }

    fn opts(llm: &FakeLlm) -> CompileOptions<'_> {
        CompileOptions {
            llm,
            lexicons: builtin_lexicons(),
            cancel: None,
            prefs: AgentPrefs::default(),
            user_terms: &[],
            on_stage: None,
        }
    }

    fn prompt_of(req: &CompileRequest, reply: String) -> CompiledPrompt {
        let llm = FakeLlm::replies(&[reply]);
        match compile(req, &opts(&llm)).unwrap() {
            CompileResult::Prompt(p) => p,
            CompileResult::Question(_) => panic!("expected a prompt"),
        }
    }

    #[test]
    fn compiles_a_ramble_with_one_model_call() {
        let llm = FakeLlm::replies(&[pool_reply()]);
        let CompileResult::Prompt(res) = compile(&pool_request(), &opts(&llm)).unwrap() else { panic!() };
        assert_eq!(llm.requests().len(), 1);
        assert_eq!(res.profile, "claude-code/xml@1");
        assert!(res.prompt.contains("<goal>\nBuild a first-person walk through an abandoned swimming pool"));
        assert!(res.prompt.contains("light up a wall the sun never touches"));
        assert!(res.prompt.contains("- Sunlight bouncing onto a wall the sun never touches is global illumination"));
        // The stack restatement is dropped: the agent can see the repo.
        assert!(!res.prompt.contains("existing three.js app"));
        assert_eq!(res.terms.len(), 1);
        let t = &res.terms[0];
        assert_eq!(t.term, "global illumination");
        assert_eq!(t.entry_id, "graphics/global-illumination");
        assert_eq!(t.replaces.as_deref(), Some("light up a wall the sun never touches"));
        assert!(t.use_.as_ref().unwrap().contains("global illumination"));
        assert_eq!(t.gloss, None);
        assert_eq!(res.fidelity, FidelityReport { specifics_preserved: true, ..Default::default() });
        assert_eq!(res.timings.llm_ms, Some(5));
    }

    #[test]
    fn unoffered_terms_are_dropped_and_replaces_must_be_said() {
        let reply = intent_reply(json!({
            "outcome": "Build the pool walk.",
            "terms": [
                { "id": "graphics/raymarching-sdf", "replaces": "" },
                { "id": "graphics/global-illumination", "replaces": "fancy bounce lighting" },
                { "id": "made/up", "replaces": "" }
            ]
        }));
        let res = prompt_of(&pool_request(), reply);
        assert_eq!(res.terms.iter().map(|t| t.entry_id.as_str()).collect::<Vec<_>>(), ["graphics/global-illumination"]);
        assert_eq!(res.terms[0].replaces, None);
    }

    #[test]
    fn learn_mode_attaches_glosses() {
        let mut req = pool_request();
        req.learn = Some(true);
        let res = prompt_of(&req, pool_reply());
        assert!(res.terms[0].gloss.as_ref().unwrap().contains("reflected off other surfaces"));
    }

    #[test]
    fn asks_one_question_then_uses_the_answer() {
        let ask = json!({
            "outcome": "Build a synth.",
            "question": "Should it be a playable instrument or a sequencer?",
            "options": ["A keyboard you play live", "A step sequencer that loops a pattern"],
            "why": "One is about live input, the other about patterns."
        });
        let mut ask2 = ask.clone();
        ask2["outcome"] = json!("Build a step sequencer synth.");
        let mut context = pack();
        context.repo = Some(repo(&["vite"]));
        let mut req = request("make me a synth thing", target(AgentKind::Codex, None), context);
        let llm = FakeLlm::replies(&[intent_reply(ask), intent_reply(ask2)]);
        let CompileResult::Question(q) = compile(&req, &opts(&llm)).unwrap() else { panic!("expected a question") };
        assert_eq!(q.id, question_id(&req.utterance));
        assert_eq!(q.options.len(), 2);
        req.answers = Some([(q.id.clone(), "A step sequencer that loops a pattern".to_string())].into_iter().collect());
        let answered = compile(&req, &opts(&llm)).unwrap();
        assert!(matches!(answered, CompileResult::Prompt(_)));
        let requests = llm.requests();
        assert!(
            requests[1]
                .messages
                .last()
                .unwrap()
                .content
                .contains("The speaker answered: \"A step sequencer that loops a pattern\"")
        );
    }

    #[test]
    fn a_question_with_one_real_option_is_not_a_question() {
        let llm = FakeLlm::replies(&[intent_reply(
            json!({ "question": "Which?", "options": ["Same thing", "same thing!"] }),
        )]);
        assert!(matches!(compile(&pool_request(), &opts(&llm)).unwrap(), CompileResult::Prompt(_)));
    }

    #[test]
    fn followups_render_symptom_change_keep_show_me() {
        let mut context = pack();
        context.repo = Some(repo(&["three.js"]));
        context.session = Some(session(&[
            (Role::User, "add a flashlight"),
            (Role::Assistant, "Added a spotlight flashlight bound to F with dust particles."),
        ]));
        let llm = FakeLlm::replies(&[intent_reply(json!({
            "outcome": "Make the dust visible in the flashlight beam.",
            "symptom": "I can't see the dust in the beam",
            "keep": ["the flashlight on F"],
            "doneWhen": ["Show me the beam against the dark wall, with dust on and off."],
            "scope": "minimal"
        }))]);
        let req = request(
            "no I still can't see the dust in the beam",
            target(AgentKind::ClaudeCode, Some("claude-sonnet-5-5")),
            context,
        );
        let CompileResult::Prompt(res) = compile(&req, &opts(&llm)).unwrap() else { panic!() };
        assert!(llm.requests()[0].messages.last().unwrap().content.contains("<mode>followup</mode>"));
        assert!(res.prompt.starts_with("I can't see the dust in the beam. Make the dust visible"));
        assert!(res.prompt.contains("Keep the flashlight on F."));
        assert!(res.prompt.contains("stop and report"));
        assert_eq!(res.intent.symptom.as_deref(), Some("I can't see the dust in the beam"));
    }

    #[test]
    fn verbatim_cleans_and_falls_back() {
        let mut context = pack();
        context.app = Some(AppContext { name: Some("Messages".into()), ..Default::default() });
        let req = request("um tell sam the the deck is ready", target(AgentKind::Other, None), context);
        let good = prompt_of(&req, "Tell Sam the deck is ready.".into());
        assert_eq!(good.prompt, "Tell Sam the deck is ready.");
        assert_eq!(good.profile, "other/verbatim@1");
        let chatty = prompt_of(&req, "Sure! Here's a message you could send to Sam about the deck.".into());
        assert_eq!(chatty.prompt, "Tell sam the deck is ready.");
        assert_eq!(chatty.fidelity.untraced_claims.len(), 1);
    }

    #[test]
    fn empty_speech_is_a_clear_error_before_any_model_call() {
        let llm = FakeLlm::replies(&[]);
        let mut req = pool_request();
        req.utterance = "  um  uh ".into();
        let Err(Error::Compile { code, .. }) = compile(&req, &opts(&llm)) else { panic!() };
        assert_eq!(code, CompileCode::EmptyUtterance);
        assert!(llm.requests().is_empty());
    }

    #[test]
    fn progress_stages_arrive_in_order() {
        let stages = Mutex::new(Vec::new());
        let record = |s: Stage, _: Option<&str>| stages.lock().unwrap().push(s.as_str());
        let llm = FakeLlm::replies(&[pool_reply()]);
        let mut o = opts(&llm);
        o.on_stage = Some(&record);
        compile(&pool_request(), &o).unwrap();
        assert_eq!(*stages.lock().unwrap(), ["lexicon", "intent", "render", "fidelity"]);
    }

    #[test]
    fn retarget_rerenders_with_zero_model_calls() {
        let llm = FakeLlm::replies(&[pool_reply()]);
        let req = pool_request();
        let CompileResult::Prompt(first) = compile(&req, &opts(&llm)).unwrap() else { panic!() };
        let ro = RetargetOptions { lexicons: builtin_lexicons(), prefs: AgentPrefs::default(), user_terms: &[] };
        let codex =
            retarget(&first, &CompileRequest { target: target(AgentKind::Codex, None), ..req.clone() }, &ro).unwrap();
        assert_eq!(llm.requests().len(), 1);
        assert_eq!(codex.profile, "codex/md@1");
        assert!(codex.prompt.contains("## Goal"));
        assert_eq!(codex.intent, first.intent);
        assert_eq!(codex.fidelity, first.fidelity);
        let gemini = retarget(
            &first,
            &CompileRequest { target: target(AgentKind::GeminiCli, None), learn: Some(true), ..req.clone() },
            &ro,
        )
        .unwrap();
        assert!(gemini.prompt.starts_with("## Constraints"));
        assert!(gemini.terms[0].gloss.is_some());
    }

    #[test]
    fn retrieve_render_fidelity_stay_fast() {
        let req = pool_request();
        let raw = parse_intent(&pool_reply()).unwrap();
        let lexicons = builtin_lexicons();
        let entries = index_entries(lexicons).unwrap();
        retrieve(POOL, &req.context, lexicons);
        let runs = 20;
        let t0 = Instant::now();
        for _ in 0..runs {
            retrieve(POOL, &req.context, lexicons);
            let intent = Intent {
                outcome: raw.outcome.clone(),
                specifics: raw.specifics.clone(),
                constraints: raw.constraints.clone(),
                avoid: raw.avoid.clone(),
                done_when: raw.done_when.clone(),
                keep: vec![],
                suggestions: raw.suggestions.clone(),
                specialist: vec![],
                scope: raw.scope,
                symptom: None,
            };
            let brief = Brief {
                mode: CompileMode::Compile,
                intent: intent.clone(),
                symptom: String::new(),
                terms: vec!["Global illumination: x.".into()],
                selection: None,
                references: vec![],
                files: vec![],
                work: Default::default(),
                today: None,
            };
            let prompt = render(&brief, &resolve_profile(&req.target));
            check_fidelity(&FidelityInput {
                utterance: POOL,
                context: &req.context,
                intent: &intent,
                symptom: None,
                terms: &[],
                term_lines: &[],
                prompt: &prompt,
                entries: &entries,
                suggestions_label: SUGGESTIONS_LABEL,
                user_terms: &[],
                upgrades: &[],
            });
        }
        let per_run = t0.elapsed().as_secs_f64() * 1000.0 / runs as f64;
        // The 20 ms budget is for release builds; unoptimised test builds on shared CI runners get headroom.
        let budget = if cfg!(debug_assertions) { 100.0 } else { 20.0 };
        assert!(per_run < budget, "{per_run} ms (budget {budget} ms)");
    }

    fn strings(items: &[&str]) -> Vec<String> {
        items.iter().map(|s| s.to_string()).collect()
    }

    #[test]
    fn restates_stack_drops_stack_echoes() {
        let stack =
            strings(&["next.js", "react", "stripe", "postgres", "three.js", "expo", "react-native", "typescript"]);
        assert!(restates_stack(
            "Use Next.js, Stripe, and Postgres as currently configured.",
            &stack,
            "it charges twice"
        ));
        assert!(restates_stack("Use Three.js for the 3D rendering.", &stack, "an ocean at dusk"));
        assert!(restates_stack("Stack: Expo, React Native, TypeScript", &stack, "the keyboard covers the field"));
        assert!(!restates_stack("Must support polyphonic input via keyboard.", &stack, "a synth"));
        assert!(!restates_stack("No new tables in Postgres.", &stack, "store the votes"));
        assert!(!restates_stack("Use Stripe.", &stack, "take payments with stripe"));
    }

    const LAGGY: &str = "ok so the lighting looks kinda flat and fake, I want the sun coming through the windows and bouncing around the room, like realistic, but it can't get laggy on my laptop, it's an M1 air";

    fn laggy_request() -> CompileRequest {
        let mut context = pack();
        context.repo = Some(repo(&["three.js", "vite"]));
        request(LAGGY, target(AgentKind::Codex, None), context)
    }

    #[test]
    fn vague_and_repeated_things_are_said_once() {
        let reply = intent_reply(json!({
            "outcome": "Make the sun come through the windows and bounce around the room.",
            "specifics": ["Realistic", "It's an M1 air", "it can't get laggy on my laptop", "the sun coming through the windows"],
            "constraints": ["Keep it running smoothly on my M1 Air laptop.", "It must run smoothly on the M1 Air."]
        }));
        let res = prompt_of(&laggy_request(), reply);
        assert!(res.intent.specifics.is_empty());
        assert_eq!(res.intent.constraints, ["Keep it running smoothly on my M1 Air laptop."]);
        assert_eq!(js::re("(?i)M1 Air").find_iter(&res.prompt).count(), 1);
        assert!(!js::re("(?m)^- ?Realistic").is_match(&res.prompt));
    }

    #[test]
    fn a_term_sentence_without_the_term_falls_back() {
        let reply = intent_reply(json!({
            "outcome": "Make the sun come through the windows and bounce around the room.",
            "terms": [{ "id": "graphics/global-illumination", "replaces": "", "use": "Make it look amazing." }]
        }));
        let res = prompt_of(&laggy_request(), reply);
        assert!(res.prompt.contains("Global illumination: indirect light is actually modelled"));
        assert!(!res.prompt.contains("look amazing"));
    }

    #[test]
    fn named_folders_are_pointed_at() {
        let reply = intent_reply(json!({ "outcome": "Report which lexicon entries the evals never use." }));
        let mut context = pack();
        let mut r = repo(&["typescript"]);
        r.tree = strings(&["lexicons/ (9 files)", "packages/core/evals/ (37 files)", "src/"]);
        context.repo = Some(r);
        let req = request(
            "make a report of which lexicon entries the evals never use",
            target(AgentKind::Cursor, None),
            context,
        );
        assert!(prompt_of(&req, reply).prompt.contains("Files: @lexicons/ @packages/core/evals/"));
    }

    #[test]
    fn a_term_sentence_is_led_by_the_term() {
        let reply = intent_reply(json!({
            "outcome": "Make the sun come through the windows.",
            "terms": [{
                "id": "graphics/frame-budget",
                "replaces": "laggy",
                "use": "Hold a steady frame rate on my M1 Air, so decide which lighting features to scale back to fit that budget."
            }]
        }));
        let mut context = pack();
        context.repo = Some(repo(&["three.js"]));
        let req = request(
            "the sun coming through the windows but it can't get laggy on my laptop, it's an M1 air",
            target(AgentKind::Codex, None),
            context,
        );
        assert!(prompt_of(&req, reply).prompt.contains("Frame budget: hold a steady frame rate on my M1 Air"));
    }

    #[test]
    fn an_echoed_ramble_is_said_once() {
        let synth =
            "a little synth where you hold keys and play chords, and it shouldn't click when you let go of the keys";
        let reply = intent_reply(json!({
            "outcome": "Build a little synth where you hold keys and play chords, and it shouldn't click when you let go of the keys.",
            "constraints": ["It shouldn't click when you let go of the keys."]
        }));
        let mut context = pack();
        context.repo = Some(repo(&["vite"]));
        let res = prompt_of(&request(synth, target(AgentKind::ClaudeCode, None), context), reply);
        assert_eq!(res.prompt.matches("shouldn't click").count(), 1);
    }

    #[test]
    fn a_term_sentence_restating_the_symptom_keeps_the_decision() {
        let reply = intent_reply(json!({
            "outcome": "Fix the tab bar so it sits above the home bar.",
            "symptom": "the tab bar is hiding behind the home bar",
            "terms": [{
                "id": "mobile/safe-area",
                "replaces": "",
                "use": "The tab bar hides behind the home bar: apply safe-area insets to the layout so it respects the home bar."
            }]
        }));
        let mut context = pack();
        context.repo = Some(repo(&["expo", "react-native"]));
        context.session = Some(session(&[
            (Role::User, "add a bottom tab bar"),
            (Role::Assistant, "Added a custom bottom tab bar with Notes, Search and Settings."),
        ]));
        let req =
            request("the tab bar is hiding behind the home bar on my iphone", target(AgentKind::Codex, None), context);
        assert!(prompt_of(&req, reply).prompt.contains("home bar. Apply safe-area insets to the layout"));
    }

    #[test]
    fn unsaid_specifics_are_not_quoted() {
        let reply = intent_reply(json!({
            "outcome": "Make the footsteps stop sounding the same.",
            "specifics": ["sound variation (randomised playback)", "same sound every single step"]
        }));
        let mut context = pack();
        context.repo = Some(repo(&["godot"]));
        let req =
            request("the footsteps are the same sound every single step", target(AgentKind::ClaudeCode, None), context);
        assert_eq!(prompt_of(&req, reply).intent.specifics, ["same sound every single step"]);
    }

    fn on(harness: &str) -> Target {
        crate::core::catalog::target_for(harness).unwrap()
    }

    const JUMP: &str = "the jump in my platformer feels floaty, make it snappier";

    #[test]
    fn the_extraction_call_gets_the_checklist_and_what_is_not_stated() {
        let llm = FakeLlm::replies(&[intent_reply(json!({"outcome": "Make the jump snappier."}))]);
        let mut context = pack();
        context.repo = Some(repo(&["typescript", "phaser"]));
        compile(&request(JUMP, on("claude-code"), context), &opts(&llm)).unwrap();
        let user = llm.requests()[0].messages.last().unwrap().content.clone();
        assert!(user.contains("<expert_notes>\nGame:"), "{user}");
        assert!(user.contains("coyote time"));
        // Phaser in the stack is the engine; the frame rate is still open.
        assert!(user.contains("Not stated: target frame rate"), "{user}");
        assert!(!user.contains("engine or runtime;"));
    }

    #[test]
    fn specialist_suggestions_render_under_their_label_and_trace() {
        let reply = intent_reply(json!({
            "outcome": "Make the jump snappier.",
            "doneWhen": ["The fall is visibly faster than the rise."],
            "specialist": ["Use a stronger gravity on the way down.", "Keep about 0.1 s of coyote time."]
        }));
        let mut context = pack();
        context.repo = Some(repo(&["phaser"]));
        let p = prompt_of(&request(JUMP, on("claude-code"), context), reply);
        let label = p.prompt.find(crate::core::render::SPECIALIST_LABEL).expect("labelled");
        assert!(p.prompt.find("Keep about 0.1 s of coyote time").unwrap() > label);
        assert!(p.prompt.find("The fall is visibly faster").unwrap() < label);
        assert!(p.fidelity.untraced_claims.is_empty(), "{:?}", p.fidelity.untraced_claims);
        assert_eq!(p.intent.specialist.len(), 2);
    }

    #[test]
    fn suggestions_the_models_guidance_contradicts_are_left_out_and_the_tool_is_described() {
        let said = "customers get charged twice when they double click pay, just fix it, keep it small";
        let reply = intent_reply(json!({
            "outcome": "Stop double charges on a double-click.",
            "scope": "minimal",
            "specialist": ["Keep a regression test that fires the same request twice.", "Use an idempotency key."]
        }));
        let gpt62 = Target { model: Some("gpt-6.2-sol".into()), ..on("codex") };
        let llm = FakeLlm::replies(std::slice::from_ref(&reply));
        let CompileResult::Prompt(p) = compile(&request(said, gpt62, pack()), &opts(&llm)).unwrap() else { panic!() };
        assert!(p.prompt.contains("skip new tests unless I asked"), "{}", p.prompt);
        assert!(
            !p.prompt.contains("regression test that fires") && p.prompt.contains("idempotency key"),
            "{}",
            p.prompt
        );
        let sent = llm.requests()[0].messages.last().unwrap().content.clone();
        assert!(
            sent.contains("<target>codex: A coding agent: it edits the repo and can run commands and tests."),
            "{sent}"
        );
        // At normal scope nothing contradicts it, so it stays; a chat is told what it can't do.
        let p = prompt_of(&request(said, on("claude-code"), pack()), reply.clone());
        assert!(p.prompt.contains("regression test that fires"), "{}", p.prompt);
        let llm = FakeLlm::replies(&[reply]);
        compile(&request(said, on("qwen-web"), pack()), &opts(&llm)).unwrap();
        assert!(llm.requests()[0].messages.last().unwrap().content.contains(": A chat tab: it can't open"));
    }

    #[test]
    fn a_chat_gets_no_repo_defaults_and_asks_for_everything_in_the_reply() {
        let reply =
            intent_reply(json!({"outcome": "Make a small browser game where a cat knocks things off a table."}));
        let p = prompt_of(
            &request("make me a little browser game, a cat knocking stuff off a table", on("deepseek-web"), pack()),
            reply.clone(),
        );
        assert!(p.prompt.contains("for example one HTML file with a canvas"), "{}", p.prompt);
        assert!(!p.prompt.contains("already uses"));
        assert!(p.prompt.contains("Reply with complete, runnable code"));
        // The same request in Claude Code with a repo defers to the project and is asked to make the change.
        let mut context = pack();
        context.repo = Some(repo(&["phaser"]));
        let p = prompt_of(
            &request("make me a little browser game, a cat knocking stuff off a table", on("claude-code"), context),
            reply,
        );
        assert!(p.prompt.contains("this project already uses"));
        assert!(p.prompt.contains("Make the change in the repo"));
        assert!(!p.prompt.contains("Reply with"));
    }

    #[test]
    fn report_before_fixing_is_read_only_everywhere() {
        let reply = intent_reply(json!({"outcome": "Check the upload endpoint for security holes."}));
        let mut context = pack();
        context.repo = Some(repo(&["python", "flask"]));
        let said = "check the upload endpoint for security holes and tell me what you find before fixing anything";
        let p = prompt_of(&request(said, on("codex"), context), reply);
        assert!(!p.prompt.contains("Make the change in the repo"), "{}", p.prompt);
    }

    #[test]
    fn the_model_picks_the_work_type_when_the_cues_find_none() {
        let reply = intent_reply(json!({"outcome": "Design a phone stand.", "workType": "cad"}));
        let said = "I want a little stand for my phone on the desk, kind of angled";
        let llm = FakeLlm::replies(&[reply]);
        let CompileResult::Prompt(p) = compile(&request(said, on("chatgpt-web"), pack()), &opts(&llm)).unwrap() else {
            panic!()
        };
        assert!(llm.requests()[0].messages.last().unwrap().content.contains("<work_types>game (game),"));
        assert_eq!(p.work_type.as_deref(), Some("cad"));
        assert!(p.prompt.contains("keep every dimension a named parameter"), "{}", p.prompt);
        // A retarget keeps the pick without another call.
        let ro = RetargetOptions { lexicons: builtin_lexicons(), prefs: AgentPrefs::default(), user_terms: &[] };
        let again = retarget(&p, &request(said, on("claude-web"), pack()), &ro).unwrap();
        assert_eq!(again.work_type.as_deref(), Some("cad"));
        // An id the catalog doesn't have is ignored.
        let reply = intent_reply(json!({"outcome": "Design a phone stand.", "workType": "knitting"}));
        let CompileResult::Prompt(p) =
            compile(&request(said, on("chatgpt-web"), pack()), &opts(&FakeLlm::replies(&[reply]))).unwrap()
        else {
            panic!()
        };
        assert_eq!(p.work_type, None);
        assert!(p.prompt.contains("Reply with the complete result"), "{}", p.prompt);
    }

    #[test]
    fn the_model_comes_from_prefs_then_the_target_then_the_context_pack() {
        const KEEP_GOING: &str = "Keep going until everything I asked for is done.";
        let run = |target: Target, model_seen: Option<&str>, preferred: Option<&str>| {
            let mut context = pack();
            context.model = model_seen.map(|id| crate::contracts::ModelPick {
                id: id.to_string(),
                source: crate::contracts::ModelSource::Session,
                harness: "claude-code".into(),
                observed_at: None,
            });
            let llm = FakeLlm::replies(&[intent_reply(json!({"outcome": "Make the jump snappier."}))]);
            let options = CompileOptions {
                prefs: AgentPrefs { model: preferred.map(str::to_string), ..Default::default() },
                ..opts(&llm)
            };
            let CompileResult::Prompt(p) = compile(&request(JUMP, target, context), &options).unwrap() else {
                panic!()
            };
            p.prompt
        };
        // The harness default (Claude Code runs Opus) gets no keep-going line; a pack that saw Haiku does.
        assert!(!run(on("claude-code"), None, None).contains(KEEP_GOING));
        // Claude Code's settings alias, as the gatherer reads it from settings.json.
        assert!(run(on("claude-code"), Some("haiku"), None).contains(KEEP_GOING));
        assert!(run(on("claude-code"), Some("claude-haiku-5-5-20261001"), None).contains(KEEP_GOING));
        // The target's model (the Mac app's picker label) wins over the pack, and the preference over both.
        let opus = Target { model: Some("Opus 5.5".into()), ..on("claude-code") };
        assert!(!run(opus, Some("Haiku 5.5"), None).contains(KEEP_GOING));
        assert!(!run(on("claude-code"), Some("Haiku 5.5"), Some("claude-opus-5-5")).contains(KEEP_GOING));
        // A blank model anywhere counts as none.
        assert!(
            run(Target { model: Some(" ".into()), ..on("claude-code") }, Some("Haiku 5.5"), Some(""))
                .contains(KEEP_GOING)
        );
    }

    const JUMPY: &str = "um the landing page should not jump around when it loads, the hero in HeroBanner.tsx especially, and Stripe checkout should stay as is";

    fn jumpy_reply() -> String {
        intent_reply(json!({
            "outcome": "Eliminate layout shift (CLS) on load on the landing page, especially the hero in HeroBanner.tsx.",
            "constraints": ["Leave the Stripe checkout as it is."],
            "doneWhen": ["Reloading the landing page, nothing visibly moves after first paint."],
            "upgrades": [
                { "said": "not jump around when it loads", "term": "layout shift (CLS)", "why": "content moving after it first appears" },
                { "said": "the hero in HeroBanner.tsx", "term": "the hero component", "why": "a rename" },
                { "said": "Stripe checkout", "term": "payment flow", "why": "a rename" },
                { "said": "flicker on scroll", "term": "scroll jank", "why": "never said" },
                { "said": "landing page", "term": "debounce", "why": "not in the prompt" }
            ]
        }))
    }

    fn jumpy(prefs: AgentPrefs) -> (CompiledPrompt, String) {
        let mut context = pack();
        context.repo = Some(repo(&["next", "react"]));
        let req = request(JUMPY, target(AgentKind::ClaudeCode, None), context);
        let llm = FakeLlm::replies(&[jumpy_reply()]);
        let CompileResult::Prompt(p) = compile(&req, &CompileOptions { prefs, ..opts(&llm) }).unwrap() else {
            panic!()
        };
        let sent = llm.requests()[0].messages.last().unwrap().content.clone();
        (p, sent)
    }

    #[test]
    fn vocabulary_upgrades_are_recorded_only_when_said_kept_and_written() {
        let (p, sent) = jumpy(AgentPrefs::default());
        // The field's terms are the default: no preference rides in the message.
        assert!(!sent.contains("Vocabulary:"));
        assert!(p.prompt.contains("layout shift (CLS)"));
        assert_eq!(
            p.upgrades,
            vec![VocabularyUpgrade {
                said: "not jump around when it loads".into(),
                term: "layout shift (CLS)".into(),
                why: "content moving after it first appears".into(),
                entry_id: Some("web/layout-shift".into()),
            }]
        );
        // The declared term is chosen jargon, not an unexplained acronym or a term nobody chose.
        assert!(p.fidelity.ungrounded_terms.is_empty(), "{:?}", p.fidelity.ungrounded_terms);
        assert!(!p.fidelity.untraced_claims.iter().any(|c| c.contains("Jargon")), "{:?}", p.fidelity.untraced_claims);
        assert!(p.prompt.contains("HeroBanner.tsx") && p.prompt.contains("Stripe checkout"));
        let json = serde_json::to_value(&p).unwrap();
        assert_eq!(json["upgrades"][0]["entryId"], json!("web/layout-shift"));
        assert_eq!(json["upgrades"][0]["said"], json!("not jump around when it loads"));
    }

    #[test]
    fn vocabulary_keep_asks_for_and_records_nothing() {
        let keep = AgentPrefs { vocabulary: Some(Vocabulary::Keep), ..Default::default() };
        let (p, sent) = jumpy(keep);
        assert!(sent.contains("Vocabulary: keep the speaker's own wording"));
        assert!(p.upgrades.is_empty());
        assert!(serde_json::to_value(&p).unwrap().get("upgrades").is_none());
    }

    #[test]
    fn a_lexicon_terms_replaced_words_are_an_upgrade_and_survive_retarget() {
        let req = pool_request();
        let p = prompt_of(&req, pool_reply());
        let gi = p.upgrades.iter().find(|u| u.entry_id.as_deref() == Some("graphics/global-illumination")).unwrap();
        assert_eq!(gi.said, "light up a wall the sun never touches");
        assert_eq!(gi.term, "global illumination");
        assert!(!gi.why.is_empty());
        let ro = RetargetOptions { lexicons: builtin_lexicons(), prefs: AgentPrefs::default(), user_terms: &[] };
        let codex = retarget(&p, &CompileRequest { target: Target::agent(AgentKind::Codex), ..req }, &ro).unwrap();
        assert_eq!(codex.upgrades, p.upgrades);
    }
}

/// The authored path: the model writes the prompt; the engine adapts its surface and checks it.
#[cfg(test)]
mod authored_tests {
    use super::*;
    use crate::contracts::{AgentKind, LlmRequest, LlmResponse};
    use crate::core::builtin_lexicons;
    use crate::core::test_helpers::{FakeLlm, pack, repo};
    use serde_json::json;
    use std::sync::Mutex;

    const JUMP: &str = "ok so in skyhop the jump feels super floaty, like he hangs at the top forever, and if you press jump right before landing nothing happens, fix it in src/player/jump.ts";

    fn authored(overrides: serde_json::Value) -> String {
        let mut base = json!({
            "fields": ["Game feel"], "depth": "task", "question": "", "options": [], "why": "",
            "prompt": "", "upgrades": [], "scope": "normal", "workType": ""
        });
        for (k, v) in overrides.as_object().unwrap() {
            base[k] = v.clone();
        }
        base.to_string()
    }

    fn jump_prompt() -> &'static str {
        "Fix the jump in `src/player/jump.ts`: it has too much apex hang, and a jump pressed just before landing is dropped.\n\n## What to build\n1. Raise gravity on the way down and cut the apex hang.\n2. Add a jump buffer so a press just before landing still jumps.\n\n## Acceptance\n- A press just before touchdown jumps every time."
    }

    fn jump_request(agent: AgentKind) -> CompileRequest {
        let mut context = pack();
        context.repo = Some(repo(&["typescript", "phaser"]));
        CompileRequest {
            utterance: JUMP.into(),
            target: Target::agent(agent),
            context,
            mode: None,
            learn: None,
            answers: None,
        }
    }

    fn opts(llm: &dyn Llm) -> CompileOptions<'_> {
        CompileOptions {
            llm,
            lexicons: builtin_lexicons(),
            cancel: None,
            prefs: AgentPrefs::default(),
            user_terms: &[],
            on_stage: None,
        }
    }

    fn prompt(result: CompileResult) -> CompiledPrompt {
        match result {
            CompileResult::Prompt(p) => p,
            CompileResult::Question(q) => panic!("expected a prompt, got {q:?}"),
        }
    }

    fn jump_reply() -> String {
        authored(json!({
            "prompt": jump_prompt(),
            "upgrades": [
                { "said": "hangs at the top forever", "term": "apex hang", "why": "Time the character spends near the top of the arc." },
                { "said": "press jump right before landing", "term": "jump buffer", "why": "A press shortly before landing is remembered and fires on touchdown." },
                { "said": "never said this", "term": "coyote time", "why": "A grace period after leaving a ledge." }
            ],
            "workType": "bug"
        }))
    }

    #[test]
    fn the_model_writes_the_prompt_and_the_engine_adapts_and_checks_it() {
        let llm = FakeLlm::replies(&[jump_reply()]);
        let p = prompt(compile(&jump_request(AgentKind::ClaudeCode), &opts(&llm)).unwrap());
        assert_eq!(llm.requests().len(), 1);
        assert!(p.profile.ends_with("@2"), "{}", p.profile);
        assert_eq!(p.depth.as_deref(), Some("task"));
        // Claude reads sections as XML.
        assert!(p.prompt.contains("<what_to_build>"), "{}", p.prompt);
        assert!(!p.prompt.contains("## What to build"));
        assert!(p.prompt.contains("src/player/jump.ts"));
        assert!(p.fidelity.specifics_preserved);
        // Upgrades must quote the speaker and appear in the prompt; the unsaid one is dropped.
        let terms: Vec<&str> = p.upgrades.iter().map(|u| u.term.as_str()).collect();
        assert_eq!(terms, ["apex hang", "jump buffer"]);
        assert!(p.upgrades.iter().all(|u| !u.why.is_empty()));
    }

    #[test]
    fn retarget_adapts_an_authored_prompt_with_no_model_call() {
        let llm = FakeLlm::replies(&[jump_reply()]);
        let req = jump_request(AgentKind::ClaudeCode);
        let first = prompt(compile(&req, &opts(&llm)).unwrap());
        let ro = RetargetOptions { lexicons: builtin_lexicons(), prefs: AgentPrefs::default(), user_terms: &[] };
        let codex = retarget(&first, &CompileRequest { target: Target::agent(AgentKind::Codex), ..req }, &ro).unwrap();
        assert_eq!(llm.requests().len(), 1);
        assert!(codex.profile.starts_with("codex/") && codex.profile.ends_with("@2"), "{}", codex.profile);
        assert!(codex.prompt.contains("## What to build"), "{}", codex.prompt);
        assert!(!codex.prompt.contains("<what_to_build>"));
        assert_eq!(codex.upgrades, first.upgrades);
    }

    #[test]
    fn a_dropped_path_earns_one_repair_turn() {
        let dropped = authored(json!({ "prompt": "Cut the apex hang and add a jump buffer." }));
        let llm = FakeLlm::replies(&[dropped, jump_reply()]);
        let p = prompt(compile(&jump_request(AgentKind::ClaudeCode), &opts(&llm)).unwrap());
        assert_eq!(llm.requests().len(), 2);
        let repair = llm.requests()[1].messages.last().unwrap().content.clone();
        assert!(repair.contains("src/player/jump.ts"), "{repair}");
        assert!(p.prompt.contains("src/player/jump.ts"));
    }

    #[test]
    fn invented_numbers_and_paths_are_flagged_and_hedged_ones_are_not() {
        let reply = authored(json!({
            "prompt": "Fix the jump in `src/player/jump.ts`. Set fall gravity to 2.5x. Start around 100 ms of jump buffer. Read `src/physics/arc.ts` first. The retry from 2026-12-15 is the source."
        }));
        let llm = FakeLlm::replies(&[reply]);
        let p = prompt(compile(&jump_request(AgentKind::Codex), &opts(&llm)).unwrap());
        let claims = p.fidelity.untraced_claims.join("\n");
        assert!(claims.contains("2.5"), "{claims}");
        assert!(!claims.contains("100"), "{claims}");
        assert!(claims.contains("src/physics/arc.ts"), "{claims}");
        // A date is a fact about the project's history, not a number the prompt made up.
        assert!(!claims.contains("2026") && !claims.contains(": 12") && !claims.contains(": 15"), "{claims}");
    }

    #[test]
    fn an_authored_question_is_asked_and_the_answer_is_folded_in() {
        let ask = authored(json!({
            "question": "Should the fix keep the current jump height?",
            "options": ["Keep the height", "Lower it"],
            "why": "Raising fall gravity shortens the arc unless the jump speed rises with it."
        }));
        let llm = FakeLlm::replies(&[ask]);
        let req = jump_request(AgentKind::ClaudeCode);
        let q = match compile(&req, &opts(&llm)).unwrap() {
            CompileResult::Question(q) => q,
            CompileResult::Prompt(p) => panic!("expected a question, got {}", p.prompt),
        };
        assert_eq!(q.options.len(), 2);
        let mut answers = indexmap::IndexMap::new();
        answers.insert(q.id.clone(), "Keep the height".to_string());
        let llm = FakeLlm::replies(&[jump_reply()]);
        let answered = CompileRequest { answers: Some(answers), ..req };
        prompt(compile(&answered, &opts(&llm)).unwrap());
        let sent = llm.requests()[0].messages.last().unwrap().content.clone();
        assert!(sent.contains("<answer>") && sent.contains("Keep the height"), "{sent}");
    }

    #[test]
    fn upgrades_ground_on_whole_words_not_substrings() {
        // "API" is inside "rapidly" and "ORM" inside "format"; "art" is inside "start". None is named or said.
        let req = CompileRequest {
            utterance: "the hero image loads slowly so start it in a lighter format, fix it in src/hero.ts".into(),
            ..jump_request(AgentKind::Codex)
        };
        let reply = authored(json!({
            "prompt": "Make the hero image in `src/hero.ts` appear rapidly on the landing page: serve it in a lighter format and lazy-load what is below the fold.",
            "upgrades": [
                { "said": "loads", "term": "API", "why": "An application programming interface." },
                { "said": "slowly", "term": "ORM", "why": "An object-relational mapper." },
                { "said": "art", "term": "lazy-load", "why": "Load it only when it is about to be seen." },
                { "said": "loads slowly", "term": "lazy-load", "why": "Load it only when it is about to be seen." }
            ]
        }));
        let p = prompt(compile(&req, &opts(&FakeLlm::replies(&[reply]))).unwrap());
        let kept: Vec<(&str, &str)> = p.upgrades.iter().map(|u| (u.said.as_str(), u.term.as_str())).collect();
        assert_eq!(kept, [("loads slowly", "lazy-load")]);
    }

    /// Streams its reply to the sink in small chunks, the way a provider does.
    struct Streaming(Mutex<Option<String>>);

    impl Llm for Streaming {
        fn id(&self) -> String {
            "fake/streaming".into()
        }
        fn complete(&self, request: &LlmRequest) -> Result<LlmResponse, Error> {
            let text = self.0.lock().unwrap().take().expect("one call");
            // Providers hand the sink the whole reply so far, every time it grows.
            if let Some(sink) = &request.on_text {
                let chars: Vec<char> = text.chars().collect();
                for end in (24..chars.len()).step_by(24) {
                    (sink.0)(&chars[..end].iter().collect::<String>());
                    std::thread::sleep(std::time::Duration::from_millis(12));
                }
            }
            Ok(LlmResponse { text, usage: None, ms: 5 })
        }
    }

    #[test]
    fn previews_show_the_prompt_text_as_it_is_written() {
        let llm = Streaming(Mutex::new(Some(jump_reply())));
        let seen = Mutex::new(Vec::<String>::new());
        let emit = |p: &str| seen.lock().unwrap().push(p.to_string());
        let p = prompt(compile_streaming(&jump_request(AgentKind::Codex), &opts(&llm), Some(&emit)).unwrap());
        let seen = seen.into_inner().unwrap();
        assert!(!seen.is_empty());
        for s in &seen {
            assert!(!s.contains("\"prompt\"") && !s.contains("\\n"), "a preview leaked JSON: {s}");
            assert!(p.prompt.starts_with(s.trim_end()), "not a prefix of the prompt: {s}");
        }
    }

    fn draft(text: &str, llm: &dyn Llm) -> PromptSuggestion {
        let context = pack();
        let target = Target::agent(AgentKind::ClaudeCode);
        suggest(&SuggestRequest { text, target: &target, context: &context }, &opts(llm), None).unwrap()
    }

    #[test]
    fn suggest_skips_what_is_not_a_request_without_a_model_call() {
        let llm = FakeLlm::replies(&[]);
        for text in ["thanks!", "yes do it", "ok continue with the next one please"] {
            assert!(!draft(text, &llm).worth, "{text}");
        }
        assert!(llm.requests().is_empty());
    }

    #[test]
    fn suggest_offers_a_rewrite_only_when_the_model_finds_one() {
        let text = "the jump feels super floaty like he hangs at the top forever, fix it in src/player/jump.ts";
        let better = json!({
            "worth": true, "fields": ["Game feel"], "depth": "quick",
            "prompt": "Cut the apex hang in `src/player/jump.ts`: raise gravity after the peak so the fall is faster than the rise.",
            "upgrades": [{ "said": "hangs at the top forever", "term": "apex hang", "why": "Time spent near the top of the arc." }],
            "gist": ""
        });
        let s = draft(text, &FakeLlm::replies(&[better.to_string()]));
        assert!(s.worth);
        assert!(s.prompt.contains("src/player/jump.ts"));
        assert_eq!(s.gist, "Names it: apex hang");

        let declined =
            json!({ "worth": false, "fields": [], "depth": "quick", "prompt": "", "upgrades": [], "gist": "" });
        assert!(!draft(text, &FakeLlm::replies(&[declined.to_string()])).worth);

        let same = json!({ "worth": true, "fields": [], "depth": "quick", "prompt": text, "upgrades": [], "gist": "" });
        assert!(!draft(text, &FakeLlm::replies(&[same.to_string()])).worth);
    }
}
