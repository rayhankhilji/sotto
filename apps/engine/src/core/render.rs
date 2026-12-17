//! The deterministic renderer: same brief and profile, same text. No model calls.

use super::catalog::WorkGuidance;
use super::clauses::ask_before;
use super::profiles::{Layout, Profile};
use super::text::{content_stems, coverage, is_stopword, truncate};
use crate::contracts::{CompileMode, Intent, Scope};
use crate::{js, js_re};
use std::collections::HashSet;

/// Everything the deterministic renderer needs. Built from the intent plus the trimmed context.
#[derive(Clone, Debug)]
pub struct Brief {
    pub mode: CompileMode,
    pub intent: Intent,
    /// Follow-ups: what is wrong now, in the user's words.
    pub symptom: String,
    /// One sentence per chosen term, applied to this request (or the term and what it settles).
    pub terms: Vec<String>,
    /// Text the user had selected; pasted context, so it is delimited.
    pub selection: Option<String>,
    /// Issues or PRs the user referred to, as one line each.
    pub references: Vec<String>,
    /// Repo files the user named that exist in the tree.
    pub files: Vec<String>,
    /// What the work type adds: clauses for specifics nobody stated, and checks that apply.
    pub work: WorkGuidance,
    /// The day the context was gathered (YYYY-MM-DD), for clauses that give the model the date.
    pub today: Option<String>,
}

const SELECTION_MAX: usize = 3000;

pub const SUGGESTIONS_LABEL: &str = "Ideas I haven't decided on (ask before building them)";

/// Above the specialist suggestions: they come from Sotto's catalog of what specialists suggest, not from the user.
pub const SPECIALIST_LABEL: &str = "Specialist suggestions, not my requirements (use what fits and say which you used)";

fn squash(text: &str) -> String {
    js_re!(r"\s+").replace_all(js::trim(text), " ").into_owned()
}

/// "light up a wall" → "Light up a wall." Leaves existing end punctuation and inner text alone.
pub fn sentence(text: &str) -> String {
    let t = squash(text);
    if t.is_empty() {
        return t;
    }
    let first = js::upper_first(&t);
    if js_re!(r#"[.!?…:)"'”]$"#).is_match(&first) { first } else { format!("{first}.") }
}

fn bullet(text: &str) -> String {
    format!("- {}", sentence(text))
}

/// The user's phrases as they said them: no capital forced, no full stop added.
fn phrase(text: &str) -> String {
    js_re!(r"[.;,]+$").replace(&squash(text), "").into_owned()
}

/// One phrase sits inline; several get a short list. Either way they read as quotes, not sentences.
fn in_my_words(specifics: &[String]) -> String {
    match specifics {
        [] => String::new(),
        [one] => format!("In my words: \"{}\".", phrase(one)),
        many => {
            format!("In my words:\n{}", many.iter().map(|s| format!("- {}", phrase(s))).collect::<Vec<_>>().join("\n"))
        }
    }
}

/// ["a","b","c"] → "a, b and c".
fn join_list(items: &[String]) -> String {
    let clean: Vec<String> = items
        .iter()
        .map(|i| js_re!(r"[.;]+$").replace(js::trim(i), "").into_owned())
        .filter(|s| !s.is_empty())
        .collect();
    match clean.split_last() {
        None => String::new(),
        Some((last, [])) => last.clone(),
        Some((last, rest)) => format!("{} and {last}", rest.join(", ")),
    }
}

fn is_short_phrase(s: &str) -> bool {
    let t = js::trim(s);
    js_re!(r"\s+").split(t).count() <= 8 && !js_re!(r"[.;]\s").is_match(t)
}

/// Lowercase a leading function word ("The lighting" → "the lighting"); leave names and acronyms alone.
fn lower_first_word(s: &str) -> String {
    let t = js::trim(s);
    let first = t.split(js::is_space).next().unwrap_or("");
    let lower = first.to_lowercase();
    if is_stopword(&lower) { format!("{lower}{}", &t[first.len()..]) } else { t.to_string() }
}

fn strip_leading(s: &str, words: &regex::Regex) -> String {
    js::trim(&words.replace(js::trim(s), "")).to_string()
}

fn verb_lines(verb: &str, clean: Vec<String>) -> Vec<String> {
    if clean.iter().all(|c| is_short_phrase(c)) {
        let lowered: Vec<String> = clean.iter().map(|c| lower_first_word(c)).collect();
        return vec![sentence(&format!("{verb} {}", join_list(&lowered)))];
    }
    clean.iter().map(|c| sentence(&format!("{verb} {}", lower_first_word(c)))).collect()
}

fn avoid_line(items: &[String]) -> Vec<String> {
    if items.is_empty() {
        return Vec::new();
    }
    let re = js_re!(r"(?i)^(avoid|no|not|never|don't|do not)\s+");
    verb_lines("Avoid", items.iter().map(|a| strip_leading(a, re)).collect())
}

fn keep_line(items: &[String]) -> Vec<String> {
    if items.is_empty() {
        return Vec::new();
    }
    let re = js_re!(r"(?i)^(keep|preserve|leave)\s+");
    verb_lines("Keep", items.iter().map(|k| strip_leading(k, re)).collect())
}

fn constraint_lines(brief: &Brief, profile: &Profile) -> Vec<String> {
    let soften = profile.asks_before();
    brief.intent.constraints.iter().map(|c| sentence(&if soften { ask_before(c) } else { c.clone() })).collect()
}

fn suggestion_lines(brief: &Brief) -> Vec<String> {
    brief.intent.suggestions.iter().map(|s| sentence(s)).collect()
}

fn specialist_block(brief: &Brief) -> String {
    let lines: Vec<String> = brief.intent.specialist.iter().map(|s| format!("- {}", sentence(s))).collect();
    format!("{SPECIALIST_LABEL}:\n{}", lines.join("\n"))
}

fn has_selection(brief: &Brief) -> Option<&str> {
    brief.selection.as_deref().filter(|s| !s.is_empty())
}

/// A brief earns structure once it has three or more sections or carries pasted context.
fn needs_structure(brief: &Brief) -> bool {
    let i = &brief.intent;
    let pasted = has_selection(brief).is_some() || !brief.references.is_empty();
    // A small fix stays a few sentences whatever it carries.
    if i.scope == Scope::Minimal {
        return pasted;
    }
    let sections = [
        i.specifics.len() > 1,
        !brief.terms.is_empty(),
        i.constraints.len() + i.avoid.len() > 0,
        !i.done_when.is_empty(),
        !i.suggestions.is_empty(),
        !i.specialist.is_empty(),
    ]
    .iter()
    .filter(|b| **b)
    .count();
    sections >= 3 || pasted
}

fn fenced_selection(selection: &str, profile: &Profile) -> String {
    let body = truncate(js::trim(selection), SELECTION_MAX);
    if profile.layout == Layout::ClaudeXml {
        return format!("<selection>\n{body}\n</selection>");
    }
    let fence = if body.contains("```") { "~~~~" } else { "```" };
    format!("Selected text:\n{fence}\n{body}\n{fence}")
}

fn files_line(brief: &Brief, profile: &Profile) -> String {
    if brief.files.is_empty() {
        return String::new();
    }
    // Cursor and Grok Build read @-mentions; only files the repo context confidently identifies get here.
    if profile.at_mentions() {
        return format!("Files: {}", brief.files.iter().map(|f| format!("@{f}")).collect::<Vec<_>>().join(" "));
    }
    format!("Files: {}", brief.files.iter().map(|f| format!("`{f}`")).collect::<Vec<_>>().join(", "))
}

fn suggestion_block(brief: &Brief) -> String {
    let lines: Vec<String> = suggestion_lines(brief).iter().map(|s| format!("- {s}")).collect();
    format!("{SUGGESTIONS_LABEL}:\n{}", lines.join("\n"))
}

/// Follow-ups: symptom → change → what to keep → how to show me. Short and in plain prose for every target.
fn render_followup(brief: &Brief, profile: &Profile) -> String {
    let i = &brief.intent;
    let mut lead = Vec::new();
    // Lead with the symptom unless the outcome already says it in the same words.
    if !brief.symptom.is_empty()
        && coverage(&brief.symptom, &content_stems(&i.outcome).into_iter().collect::<HashSet<_>>()) < 0.8
    {
        lead.push(sentence(&brief.symptom));
    }
    lead.push(sentence(&i.outcome));
    lead.extend(brief.terms.iter().cloned());
    lead.extend(constraint_lines(brief, profile));
    let mut parts = vec![lead.join(" ")];
    let words = in_my_words(&i.specifics);
    if !words.is_empty() {
        parts.push(words);
    }
    let mut tail = avoid_line(&i.avoid);
    tail.extend(keep_line(&i.keep));
    tail.extend(i.done_when.iter().map(|d| sentence(d)));
    if !tail.is_empty() {
        parts.push(tail.join(" "));
    }
    let files = files_line(brief, profile);
    if !files.is_empty() {
        parts.push(files);
    }
    if let Some(sel) = has_selection(brief) {
        parts.push(fenced_selection(sel, profile));
    }
    if !brief.references.is_empty() {
        parts.push(brief.references.join("\n"));
    }
    if !i.suggestions.is_empty() {
        parts.push(suggestion_block(brief));
    }
    let clauses = profile.closing(i, CompileMode::Followup, &brief.work, brief.today.as_deref());
    if !clauses.is_empty() {
        parts.push(clauses.join(" "));
    }
    parts.join("\n\n")
}

/// Short briefs: a paragraph of plain first-person prose, the user's phrases, then the check.
fn render_compact(brief: &Brief, profile: &Profile) -> String {
    let i = &brief.intent;
    let mut lead = vec![sentence(&i.outcome)];
    lead.extend(brief.terms.iter().cloned());
    lead.extend(constraint_lines(brief, profile));
    lead.extend(avoid_line(&i.avoid));
    let mut parts = vec![lead.join(" ")];
    let words = in_my_words(&i.specifics);
    if !words.is_empty() {
        parts.push(words);
    }
    let files = files_line(brief, profile);
    if !files.is_empty() {
        parts.push(files);
    }
    if !brief.work.clauses.is_empty() {
        parts.push(brief.work.clauses.join(" "));
    }
    let done: Vec<&String> = i.done_when.iter().chain(&brief.work.done_when).collect();
    match done.as_slice() {
        [] => {}
        [one] => parts.push(format!("Done when: {}", sentence(one))),
        many => parts.push(format!("Done when:\n{}", many.iter().map(|d| bullet(d)).collect::<Vec<_>>().join("\n"))),
    }
    if !i.suggestions.is_empty() {
        parts.push(suggestion_block(brief));
    }
    if !i.specialist.is_empty() {
        parts.push(specialist_block(brief));
    }
    let clauses = profile.closing(i, CompileMode::Compile, &brief.work, brief.today.as_deref());
    if !clauses.is_empty() {
        parts.push(clauses.join(" "));
    }
    parts.join("\n\n")
}

fn xml(tag: &str, lines: &[String]) -> String {
    if lines.is_empty() { String::new() } else { format!("<{tag}>\n{}\n</{tag}>", lines.join("\n")) }
}

fn md(heading: &str, lines: &[String]) -> String {
    if lines.is_empty() { String::new() } else { format!("## {heading}\n{}", lines.join("\n")) }
}

struct Sections {
    goal: String,
    in_my_words: Vec<String>,
    approach: Vec<String>,
    constraints: Vec<String>,
    context: Vec<String>,
    done_when: Vec<String>,
    optional: Vec<String>,
    specialist: Vec<String>,
    clauses: String,
}

fn sections(brief: &Brief, profile: &Profile) -> Sections {
    let i = &brief.intent;
    let mut context = Vec::new();
    let files = files_line(brief, profile);
    if !files.is_empty() {
        context.push(files);
    }
    context.extend(brief.references.iter().cloned());
    if let Some(sel) = has_selection(brief) {
        context.push(fenced_selection(sel, profile));
    }
    let mut constraints = constraint_lines(brief, profile);
    constraints.extend(avoid_line(&i.avoid));
    constraints.extend(brief.work.clauses.iter().cloned());
    Sections {
        goal: sentence(&i.outcome),
        in_my_words: i.specifics.iter().map(|p| format!("- {}", phrase(p))).collect(),
        approach: brief.terms.iter().map(|t| format!("- {t}")).collect(),
        constraints: constraints.iter().map(|c| format!("- {c}")).collect(),
        context,
        done_when: i.done_when.iter().chain(&brief.work.done_when).map(|d| bullet(d)).collect(),
        optional: suggestion_lines(brief).iter().map(|s| format!("- {s}")).collect(),
        specialist: i.specialist.iter().map(|s| format!("- {}", sentence(s))).collect(),
        clauses: profile.closing(i, CompileMode::Compile, &brief.work, brief.today.as_deref()).join(" "),
    }
}

/// The goal, then the user's phrases: one inline, several as a list.
fn goal_lines(s: &Sections) -> Vec<String> {
    match s.in_my_words.as_slice() {
        [] => vec![s.goal.clone()],
        [one] => vec![s.goal.clone(), String::new(), format!("In my words: \"{}\".", &one[2..])],
        many => {
            let mut out = vec![s.goal.clone(), String::new(), "In my words:".to_string()];
            out.extend(many.iter().cloned());
            out
        }
    }
}

fn join(blocks: &[String]) -> String {
    blocks.iter().filter(|b| !b.is_empty()).cloned().collect::<Vec<_>>().join("\n\n")
}

fn concat(a: &[String], b: &[String]) -> Vec<String> {
    a.iter().chain(b).cloned().collect()
}

fn not_decided(s: &Sections) -> Vec<String> {
    if s.optional.is_empty() { Vec::new() } else { concat(&[format!("{SUGGESTIONS_LABEL}:")], &s.optional) }
}

fn specialist(s: &Sections) -> Vec<String> {
    if s.specialist.is_empty() { Vec::new() } else { concat(&[format!("{SPECIALIST_LABEL}:")], &s.specialist) }
}

/// Claude: XML tags around each kind of content; goal first, the check last.
fn render_claude(s: &Sections) -> String {
    join(&[
        xml("goal", std::slice::from_ref(&s.goal)),
        xml("in_my_words", &s.in_my_words),
        xml("approach", &s.approach),
        xml("constraints", &s.constraints),
        xml("context", &s.context),
        xml("done_when", &s.done_when),
        xml("not_decided", &not_decided(s)),
        xml("specialist_suggestions", &specialist(s)),
        s.clauses.clone(),
    ])
}

/// Codex: Markdown Goal / Context / Constraints / Done when.
fn render_codex(s: &Sections) -> String {
    join(&[
        md("Goal", &goal_lines(s)),
        md("Context", &s.context),
        md("Constraints", &concat(&s.approach, &s.constraints)),
        md("Done when", &s.done_when),
        md(SUGGESTIONS_LABEL, &s.optional),
        md(SPECIALIST_LABEL, &s.specialist),
        s.clauses.clone(),
    ])
}

/// Cursor: plain Markdown, exact file names as @-mentions, no ceremony.
fn render_cursor(s: &Sections) -> String {
    join(&[
        s.goal.clone(),
        js::trim(&goal_lines(s)[1..].join("\n")).to_string(),
        md("Approach", &s.approach),
        md("Constraints", &s.constraints),
        md("Context", &s.context),
        md("Done when", &s.done_when),
        md(SUGGESTIONS_LABEL, &s.optional),
        md(SPECIALIST_LABEL, &s.specialist),
        s.clauses.clone(),
    ])
}

/// Gemini: one delimiter style (Markdown), constraints first, the task last.
fn render_gemini(s: &Sections) -> String {
    join(&[
        md("Constraints", &concat(&s.approach, &s.constraints)),
        md("Context", &s.context),
        md("Done when", &s.done_when),
        md(SUGGESTIONS_LABEL, &s.optional),
        md(SPECIALIST_LABEL, &s.specialist),
        md("Task", &goal_lines(s)),
        s.clauses.clone(),
    ])
}

fn render_generic(s: &Sections) -> String {
    join(&[
        md("Goal", &goal_lines(s)),
        md("Approach", &s.approach),
        md("Constraints", &s.constraints),
        md("Context", &s.context),
        md("Done when", &s.done_when),
        md(SUGGESTIONS_LABEL, &s.optional),
        md(SPECIALIST_LABEL, &s.specialist),
        s.clauses.clone(),
    ])
}

/// Deterministic: same brief and profile, same text. No model calls.
pub fn render(brief: &Brief, profile: &Profile) -> String {
    if brief.mode == CompileMode::Followup {
        return render_followup(brief, profile);
    }
    if !needs_structure(brief) {
        return render_compact(brief, profile);
    }
    let s = sections(brief, profile);
    match profile.layout {
        Layout::ClaudeXml => render_claude(&s),
        Layout::CodexMd => render_codex(&s),
        Layout::CursorMd => render_cursor(&s),
        Layout::GeminiMd => render_gemini(&s),
        Layout::GenericMd => render_generic(&s),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::contracts::{AgentKind, Target};
    use crate::core::clauses::ask_before;
    use crate::core::profiles::resolve_profile;

    fn v(items: &[&str]) -> Vec<String> {
        items.iter().map(|s| s.to_string()).collect()
    }

    fn intent() -> Intent {
        Intent {
            outcome: "Build a first-person walk through an abandoned swimming pool, in the browser".into(),
            specifics: v(&["low sunlight comes through the broken windows", "light up a wall the sun never touches"]),
            constraints: v(&["Keep it in the existing three.js app"]),
            avoid: v(&["a sci-fi corridor"]),
            done_when: v(&["the view back into the room is as convincing as the opening shot"]),
            keep: vec![],
            suggestions: v(&["A flashlight for the darker rooms"]),
            specialist: vec![],
            scope: Scope::Normal,
            symptom: None,
        }
    }

    fn brief() -> Brief {
        Brief {
            mode: CompileMode::Compile,
            intent: intent(),
            symptom: String::new(),
            terms: v(&["The light bouncing off the walls is global illumination: work out what can be baked."]),
            selection: None,
            references: vec![],
            files: vec![],
            work: WorkGuidance::default(),
            today: None,
        }
    }

    fn with_scope(scope: Scope) -> Brief {
        let mut b = brief();
        b.intent.scope = scope;
        b
    }

    fn target(agent: AgentKind, model: Option<&str>) -> Target {
        Target { model: model.map(String::from), ..Target::agent(agent) }
    }

    fn r(b: &Brief, agent: AgentKind, model: Option<&str>) -> String {
        render(b, &resolve_profile(&target(agent, model)))
    }

    const AGENTS: [AgentKind; 5] =
        [AgentKind::ClaudeCode, AgentKind::Codex, AgentKind::GeminiCli, AgentKind::Cursor, AgentKind::Other];

    #[test]
    fn claude_gets_xml_sections() {
        let out = r(&brief(), AgentKind::ClaudeCode, None);
        assert!(out.starts_with("<goal>\nBuild a first-person walk"));
        for tag in ["in_my_words", "approach", "constraints", "done_when", "not_decided"] {
            assert!(out.contains(&format!("<{tag}>")), "{tag}");
        }
        assert!(out.contains("- light up a wall the sun never touches\n"));
        assert!(out.contains("- Avoid a sci-fi corridor."));
        assert!(out.find("<done_when>") > out.find("<constraints>"));
        assert!(out.contains("show the checks you ran"));
    }

    #[test]
    fn codex_gets_markdown_sections() {
        let mut b = brief();
        b.selection = Some("TypeError: x is undefined".into());
        let out = r(&b, AgentKind::Codex, None);
        let order: Vec<usize> =
            ["## Goal", "## Context", "## Constraints", "## Done when"].iter().map(|h| out.find(h).unwrap()).collect();
        let mut sorted = order.clone();
        sorted.sort();
        assert_eq!(sorted, order);
        assert!(out.contains("```\nTypeError: x is undefined\n```"));
        assert!(!out.contains("<goal>"));
    }

    #[test]
    fn gemini_gets_constraints_first_and_task_last() {
        let out = r(&brief(), AgentKind::GeminiCli, None);
        assert!(out.starts_with("## Constraints"));
        assert!(out.find("## Task") > out.find("## Done when"));
        assert!(!js::re(r"<\w+>").is_match(&out));
    }

    #[test]
    fn cursor_mentions_files() {
        let mut b = brief();
        b.files = v(&["src/scene.ts"]);
        assert!(r(&b, AgentKind::Cursor, None).contains("@src/scene.ts"));
    }

    #[test]
    fn short_briefs_are_compact_prose() {
        let mut b = brief();
        b.terms = vec![];
        b.intent.specifics = vec![];
        b.intent.constraints = vec![];
        b.intent.avoid = vec![];
        b.intent.suggestions = vec![];
        b.intent.done_when = v(&["the jump fires"]);
        for agent in AGENTS {
            assert_eq!(
                r(&b, agent, Some("unknown-model")),
                "Build a first-person walk through an abandoned swimming pool, in the browser.\n\nDone when: The jump fires."
            );
        }
    }

    #[test]
    fn suggestions_are_under_their_label() {
        for agent in AGENTS {
            let out = r(&brief(), agent, None);
            assert!(out.find("A flashlight for the darker rooms") > out.find(SUGGESTIONS_LABEL));
        }
    }

    #[test]
    fn rendering_is_deterministic() {
        assert_eq!(r(&brief(), AgentKind::Codex, None), r(&brief(), AgentKind::Codex, None));
    }

    #[test]
    fn followup_symptom_change_keep_show_me() {
        let mut b = brief();
        b.mode = CompileMode::Followup;
        b.symptom = "the wall textures repeat, I can see the same worn patch all the way down the hall".into();
        b.terms = vec![];
        b.intent = Intent {
            outcome: "Give the walls more variation".into(),
            keep: v(&["the lighting", "the tile layout"]),
            done_when: v(&["Show me the hallway from the same spot before and after"]),
            ..Default::default()
        };
        assert_eq!(
            r(&b, AgentKind::ClaudeCode, None),
            "The wall textures repeat, I can see the same worn patch all the way down the hall. Give the walls more variation.\n\nKeep the lighting and the tile layout. Show me the hallway from the same spot before and after."
        );
    }

    #[test]
    fn model_clauses_follow_the_family() {
        let minimal = with_scope(Scope::Minimal);
        let ambitious = with_scope(Scope::Ambitious);
        assert!(r(&minimal, AgentKind::ClaudeCode, Some("claude-sonnet-5-5")).contains("stop and report"));
        assert!(!r(&brief(), AgentKind::ClaudeCode, Some("claude-sonnet-5-5")).contains("stop and report"));

        let mut fable = with_scope(Scope::Ambitious);
        fable.intent.constraints = v(&["Never delete the save files"]);
        let out = r(&fable, AgentKind::ClaudeCode, Some("claude-fable-5.2"));
        assert!(out.contains("owner and long-term maintainer"));
        assert!(out.contains("Ask before deleting the save files."));
        assert!(!r(&minimal, AgentKind::ClaudeCode, Some("claude-fable-5.2")).contains("owner"));

        assert!(r(&ambitious, AgentKind::ClaudeCode, Some("claude-opus-5-5")).contains("checklist"));
        let gpt = r(&minimal, AgentKind::Codex, Some("gpt-6-astra"));
        assert!(gpt.contains("Do not write tests for reversible, low-impact changes"));
        assert!(gpt.contains("instruction to act"));
        assert!(r(&ambitious, AgentKind::GeminiCli, Some("gemini-4-carbon")).contains("list any questions"));
    }

    #[test]
    fn no_clause_shouts_or_adds_a_persona() {
        for model in [
            "claude-sonnet-5-5",
            "claude-opus-5-5",
            "claude-fable-5.2",
            "gpt-6-astra",
            "gpt-6.3-astra",
            "gemini-4-neon",
        ] {
            for b in [with_scope(Scope::Minimal), with_scope(Scope::Ambitious), brief()] {
                let out = r(&b, AgentKind::Codex, Some(model));
                assert!(!js::re(r"\b(IMPORTANT|CRITICAL|MUST|NEVER)\b").is_match(&out));
                assert!(!js::re(r"(?i)you are an? (expert|world-class|senior)").is_match(&out));
            }
        }
    }

    #[test]
    fn model_ids_resolve_to_catalog_models() {
        let model = |id: Option<&str>, agent| resolve_profile(&target(agent, id)).model.id.as_str();
        assert_eq!(model(Some("anthropic/claude-sonnet-5.5"), AgentKind::Other), "claude-sonnet-5-5");
        assert_eq!(model(Some("claude-opus-5-5[1m]"), AgentKind::Other), "claude-opus-5-5");
        assert_eq!(model(Some("openai/gpt-6.3-astra"), AgentKind::Other), "gpt-6.3-astra");
        assert_eq!(model(Some("gpt-6-astra"), AgentKind::Other), "gpt-6-astra");
        assert_eq!(model(Some("gpt-6.2-sol"), AgentKind::Other), "gpt-6.2-sol");
        assert_eq!(model(None, AgentKind::Codex), "gpt-6.2-sol");
        assert_eq!(resolve_profile(&Target::agent(AgentKind::ClaudeCode)).id, "claude-code/xml@1");
    }

    #[test]
    fn harness_ids_set_file_references_and_chat_fit() {
        let mut b = brief();
        b.files = v(&["src/scene.ts"]);
        let grok = Target { harness: Some("grok-build-cli".into()), ..Target::agent(AgentKind::Other) };
        assert!(render(&b, &resolve_profile(&grok)).contains("@src/scene.ts"));
        // A chat tab can't run checks, so it isn't asked to show them.
        let chat = Target {
            harness: Some("claude-web".into()),
            model: Some("claude-opus-5-5".into()),
            ..Target::agent(AgentKind::ClaudeCode)
        };
        let out = render(&with_scope(Scope::Ambitious), &resolve_profile(&chat));
        assert!(!out.contains("show the checks you ran"));
        assert!(!out.contains("checklist"));
        assert!(out.contains("Be ambitious"));
    }

    #[test]
    fn work_clauses_join_the_constraints() {
        let mut b = brief();
        b.work = WorkGuidance {
            work_type: Some("refactor".into()),
            clauses: v(&["Behaviour stays the same."]),
            done_when: v(&["It holds the frame rate."]),
            ..Default::default()
        };
        let out = r(&b, AgentKind::ClaudeCode, None);
        assert!(out.contains("<constraints>\n- Keep it in the existing three.js app.\n- Avoid a sci-fi corridor.\n- Behaviour stays the same.\n</constraints>"), "{out}");
        assert!(out.contains("- It holds the frame rate.\n</done_when>"));
    }

    #[test]
    fn ask_before_only_rewrites_clear_prohibitions() {
        assert_eq!(ask_before("Don't touch the shaders"), "Ask before touching the shaders");
        assert_eq!(ask_before("Never use a CDN"), "Never use a CDN");
        assert_eq!(ask_before("Keep it small"), "Keep it small");
    }
}
