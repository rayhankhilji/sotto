//! What the compiler takes from a v2 pack: blocks for the intent model, text that counts as grounded for
//! fidelity, and the lines the rendered prompt cites (the failing check, the open review comments, the
//! files). Pure. Every function returns nothing for a v1 pack, so v1 compiles are unchanged.

use super::github::annotation_location;
use super::tokens::{query, stem};
use crate::contracts::{ContextPack, IssueKind};

const CODE_BLOCK_LINES: usize = 3;

/// Whether the user said one of `words` (not a synonym Sotto added).
fn talks_about(utterance: &str, words: &[&str]) -> bool {
    let q = query(utterance, &[]);
    let said = |w: &str| q.terms.iter().any(|t| t.weight >= 1.0 && t.stem == stem(w));
    words.iter().any(|w| said(w)) || words.iter().any(|w| w.contains(' ') && utterance.to_lowercase().contains(w))
}

const FAILURE_WORDS: [&str; 12] =
    ["fail", "failing", "ci", "check", "checks", "test", "tests", "build", "red", "broken", "lint", "pipeline"];
const REVIEW_WORDS: [&str; 9] =
    ["review", "reviewer", "comment", "comments", "feedback", "nit", "nits", "requested", "address"];

/// Extra blocks for the intent model's message, as (tag, body). Empty for a v1 pack.
pub fn intent_blocks(pack: &ContextPack) -> Vec<(&'static str, String)> {
    if pack.version.is_none() {
        return Vec::new();
    }
    let mut out = Vec::new();
    if let Some(p) = pack.project.as_ref().filter(|p| p.used && p.root.is_none()) {
        out.push((
            "project",
            format!("{} (GitHub only, no local clone: {})", p.github.as_deref().unwrap_or(&p.name), p.reason),
        ));
    }
    if let Some(code) = pack.code.as_ref().filter(|c| !c.is_empty()) {
        let mut lines =
            vec!["Files matching what the speaker said, best first. Name the ones the request is about.".to_string()];
        for c in code {
            lines.push(format!("{} ({})", c.path, c.why.join("; ")));
            for l in c.lines.iter().take(CODE_BLOCK_LINES) {
                lines.push(format!("  {}: {}", l.line, l.text));
            }
        }
        out.push(("relevant_code", lines.join("\n")));
    }
    if let Some(gh) = &pack.github {
        let mut lines = Vec::new();
        if let Some(pr) = &gh.pr {
            lines.push(format!(
                "PR #{} \"{}\", review: {}, checks: {}",
                pr.number, pr.title, pr.review, pr.checks.state
            ));
            for f in &pr.checks.failing {
                lines.push(failing_line(&f.name, f.annotations.first().map(String::as_str), f.summary.as_deref()));
            }
            for c in &pr.comments {
                lines.push(comment_line(c));
            }
        }
        if let Some(ci) = gh.ci.as_ref().filter(|c| c.state != "none") {
            lines.push(format!("CI on {}: {}", ci.git_ref, ci.state));
            for f in &ci.failing {
                lines.push(failing_line(&f.name, f.annotations.first().map(String::as_str), f.summary.as_deref()));
            }
        }
        for i in &gh.referenced {
            lines.push(format!("{} #{} ({}): {}", kind(i.kind), i.number, i.state, i.title));
        }
        if !lines.is_empty() {
            out.push(("github_state", lines.join("\n")));
        }
    }
    out
}

fn kind(k: IssueKind) -> &'static str {
    if k == IssueKind::Pr { "PR" } else { "Issue" }
}

fn failing_line(name: &str, annotation: Option<&str>, summary: Option<&str>) -> String {
    match annotation.or(summary) {
        Some(detail) => format!("Failing check `{name}`: {detail}"),
        None => format!("Failing check `{name}`"),
    }
}

fn comment_line(c: &crate::contracts::ReviewComment) -> String {
    match (&c.path, c.line) {
        (Some(p), Some(l)) => format!("Review comment on {p}:{l} ({}): {}", c.author, c.text),
        (Some(p), None) => format!("Review comment on {p} ({}): {}", c.author, c.text),
        _ => format!("Review from {}: {}", c.author, c.text),
    }
}

/// Text from the v2 fields that fidelity should treat as traced to the user's environment.
pub fn grounding_text(pack: &ContextPack) -> String {
    if pack.version.is_none() {
        return String::new();
    }
    let mut parts: Vec<String> = intent_blocks(pack).into_iter().map(|(_, body)| body).collect();
    parts.extend(pack.changes.iter().flatten().map(|c| c.path.clone()));
    if let Some(p) = &pack.project {
        parts.push(p.name.clone());
    }
    if let Some(pr) = pack.github.as_ref().and_then(|g| g.pr.as_ref()) {
        parts.extend(pr.files.iter().cloned());
    }
    parts.join("\n")
}

/// Lines the rendered prompt cites: the failing checks when the user talks about failures, the open review
/// comments when they talk about the review, the PR they're on, issues matched by title, and, for a target
/// that can't see the repo (a browser tab), the relevant code itself.
pub fn references(utterance: &str, pack: &ContextPack, already: &[String]) -> Vec<String> {
    if pack.version.is_none() {
        return Vec::new();
    }
    let mut out: Vec<String> = Vec::new();
    let failures = talks_about(utterance, &FAILURE_WORDS);
    let review = talks_about(utterance, &REVIEW_WORDS);
    if let Some(gh) = &pack.github {
        if let Some(pr) = &gh.pr
            && (failures || review || talks_about(utterance, &["pr", "pull request", "branch"]))
        {
            out.push(format!("PR #{}: {} ({})", pr.number, pr.title, pr.url));
            if failures {
                for f in &pr.checks.failing {
                    out.push(failing_line(&f.name, f.annotations.first().map(String::as_str), f.summary.as_deref()));
                }
            }
            if review {
                out.extend(pr.comments.iter().map(comment_line));
            }
        }
        if failures
            && gh.pr.is_none()
            && let Some(ci) = &gh.ci
        {
            for f in &ci.failing {
                out.push(format!(
                    "{} (on {})",
                    failing_line(&f.name, f.annotations.first().map(String::as_str), f.summary.as_deref()),
                    ci.git_ref
                ));
            }
        }
        for i in &gh.referenced {
            let tag = format!("#{}:", i.number);
            if already.iter().any(|a| a.contains(&tag)) {
                continue;
            }
            let url = i.url.as_deref().map(|u| format!(" ({u})")).unwrap_or_default();
            let closed = if i.state == "closed" { ", closed" } else { "" };
            out.push(format!("{} #{}{closed}: {}{url}", kind(i.kind), i.number, i.title));
        }
    }
    let sees_repo = pack.page.is_none();
    if !sees_repo {
        let mut quoted = 0;
        for c in pack.code.iter().flatten() {
            for l in &c.lines {
                if quoted >= 8 {
                    break;
                }
                out.push(format!("`{}:{}` {}", c.path, l.line, l.text));
                quoted += 1;
            }
        }
    }
    out
}

/// Files the prompt should name: the ones the user named outright, and the failing check's files when they
/// talk about the failure.
pub fn files(utterance: &str, pack: &ContextPack) -> Vec<String> {
    if pack.version.is_none() {
        return Vec::new();
    }
    let mut out: Vec<String> = Vec::new();
    let known: Vec<&str> = pack.code.iter().flatten().map(|c| c.path.as_str()).collect();
    if talks_about(utterance, &FAILURE_WORDS) {
        let checks = pack.github.as_ref().and_then(|g| g.pr.as_ref().map(|p| &p.checks).or(g.ci.as_ref()));
        for a in checks.into_iter().flat_map(|c| &c.failing).flat_map(|f| &f.annotations) {
            if let Some((path, _)) = annotation_location(a)
                && known.contains(&path.as_str())
                && !out.contains(&path)
            {
                out.push(path);
            }
        }
    }
    for c in pack.code.iter().flatten().filter(|c| c.explicit).take(3) {
        if !out.contains(&c.path) {
            out.push(c.path.clone());
        }
    }
    out
}
