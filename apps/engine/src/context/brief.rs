//! The project brief: what the project is, its parts, its real check commands and its conventions. Built
//! deterministically (no model call) from the README, agent instructions and the rule docs the README points
//! to, the manifests, CI workflows, Makefile/justfile, status docs and git history.
//!
//! Cached per repo in memory and on disk (the engine's data dir), keyed by the default branch's head and the
//! mtimes of the files it was built from. A changed key rebuilds in the background and the stale brief is used
//! meanwhile, so only a repo's very first gather waits for it, and only within the gather's budget.

use super::exec::run;
use super::fs::{basename, brain_file, is_dir, join, list_dir, read_text, write_private};
use super::index::{Entry, ref_sha, tracked_files};
use super::repo::{GitDirs, git_dirs};
use super::text::{clip, one_line, redact_strict};
use crate::contracts::{Gate, LayoutEntry, ProjectBrief, StatusExcerpt};
use crate::js_re;
use indexmap::IndexMap;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::{HashMap, HashSet};
use std::sync::{Arc, LazyLock, Mutex};
use std::time::{Duration, Instant, UNIX_EPOCH};

/// The brief, in characters of JSON. About 1.3k tokens, on top of the pack's own budget.
pub const BRIEF_BUDGET: usize = 5200;
const MAX_LAYOUT: usize = 20;
const MAX_GATES: usize = 16;
const MAX_CONVENTIONS: usize = 15;
const MAX_STATUS: usize = 6;
const DOC_MAX: u64 = 300_000;
/// Bumped when the brief's shape or extraction changes, so cached briefs are rebuilt.
const FORMAT: u32 = 1;

/// Agent instruction and contribution docs: every rule in them can be a convention.
const RULE_DOCS: [&str; 10] = [
    "CLAUDE.md",
    ".claude/CLAUDE.md",
    "AGENTS.md",
    "GEMINI.md",
    ".cursorrules",
    ".github/copilot-instructions.md",
    "CONTRIBUTING.md",
    ".github/CONTRIBUTING.md",
    "docs/CONTRIBUTING.md",
    "DEVELOPMENT.md",
];
const PR_TEMPLATES: [&str; 4] = [
    ".github/pull_request_template.md",
    ".github/PULL_REQUEST_TEMPLATE.md",
    "PULL_REQUEST_TEMPLATE.md",
    "docs/pull_request_template.md",
];
const STATUS_FILES: [&str; 8] = [
    "STATUS.md",
    "TODO.md",
    "ROADMAP.md",
    "NOW.md",
    "docs/STATUS.md",
    "docs/TODO.md",
    "docs/ROADMAP.md",
    "docs/NOW.md",
];
const STATUS_DIRS: [&str; 2] = ["docs/status", "status"];
const MANIFESTS: [&str; 15] = [
    "package.json",
    "Cargo.toml",
    "Package.swift",
    "pyproject.toml",
    "setup.py",
    "go.mod",
    "Gemfile",
    "build.gradle",
    "build.gradle.kts",
    "pom.xml",
    "pubspec.yaml",
    "project.godot",
    "deno.json",
    "composer.json",
    "mix.exs",
];

// ── Reading ──────────────────────────────────────────────────────────────────

/// Reads files under the root and remembers which, so the cache can tell when any of them changed.
struct Reader<'a> {
    root: &'a str,
    sources: Vec<String>,
}

impl Reader<'_> {
    fn read(&mut self, rel: &str, max: u64) -> String {
        let text = read_text(&join(&[self.root, rel]), max);
        if !self.sources.iter().any(|s| s == rel) {
            self.sources.push(rel.to_string());
        }
        text
    }

    fn list(&mut self, rel: &str) -> Vec<String> {
        if !self.sources.iter().any(|s| s == rel) {
            self.sources.push(rel.to_string());
        }
        list_dir(&join(&[self.root, rel]))
    }

    fn exists(&self, rel: &str) -> bool {
        std::fs::metadata(join(&[self.root, rel])).is_ok()
    }
}

// ── Markdown ─────────────────────────────────────────────────────────────────

struct Section {
    heading: String,
    /// Body lines up to the next heading of the same or a higher level (subsections included).
    body: Vec<String>,
}

fn is_fence(line: &str) -> bool {
    let t = line.trim_start();
    t.starts_with("```") || t.starts_with("~~~")
}

/// Sections by ATX heading, ignoring `#` lines inside fenced code (shell comments).
fn sections(md: &str) -> Vec<Section> {
    let lines: Vec<&str> = md.lines().collect();
    let mut heads: Vec<(usize, usize, String)> = Vec::new(); // (line, level, text)
    let mut fenced = false;
    for (i, line) in lines.iter().enumerate() {
        if is_fence(line) {
            fenced = !fenced;
            continue;
        }
        if fenced {
            continue;
        }
        if let Some(c) = js_re!(r"^(#{1,6})\s+(.+?)\s*#*\s*$").captures(line) {
            let text = js_re!(r"^\d+(\.\d+)*\.?\s+").replace(&c[2], "").into_owned();
            heads.push((i, c[1].len(), text));
        }
    }
    heads
        .iter()
        .enumerate()
        .map(|(n, (at, level, text))| {
            let end = heads[n + 1..].iter().find(|(_, l, _)| l <= level).map_or(lines.len(), |(i, _, _)| *i);
            Section { heading: text.clone(), body: lines[at + 1..end].iter().map(|l| l.to_string()).collect() }
        })
        .collect()
}

/// Markdown emphasis, links and HTML tags out, whitespace collapsed. Inline code is kept as written
/// (`wt/<agent>`), and so are addresses (`<noreply@example.com>`).
fn plain(text: &str) -> String {
    let parts: Vec<String> = text
        .split('`')
        .enumerate()
        .map(|(i, part)| {
            if i % 2 == 1 {
                return part.to_string();
            }
            let t = js_re!(r"!?\[([^\]]*)\]\([^)]*\)").replace_all(part, "$1");
            let t = js_re!(r"\*\*|__").replace_all(&t, "");
            js_re!(r"</?[A-Za-z][A-Za-z0-9-]*(\s[^>]*)?/?>").replace_all(&t, "").into_owned()
        })
        .collect();
    one_line(&parts.join("`"), 10_000)
}

/// List items (with their continuation lines, and a fenced block that follows an item ending in ':'), and
/// plain paragraphs, in order.
fn items(body: &[String]) -> Vec<(bool, String)> {
    let mut out: Vec<(bool, String)> = Vec::new(); // (is_list_item, text)
    let mut current: Option<(usize, String)> = None; // (indent, text) of an open list item
    let mut paragraph = String::new();
    let mut fence: Option<Vec<String>> = None;
    let flush_para = |p: &mut String, out: &mut Vec<(bool, String)>| {
        if !p.trim().is_empty() {
            out.push((false, plain(p)));
        }
        p.clear();
    };
    for line in body {
        if is_fence(line) {
            match fence.take() {
                None => fence = Some(Vec::new()),
                Some(block) => {
                    // A block right after "…exactly:" belongs to that item.
                    if let Some((_, text)) = current.as_mut()
                        && text.trim_end().ends_with(':')
                    {
                        let joined: Vec<&str> = block.iter().map(|l| l.trim()).filter(|l| !l.is_empty()).collect();
                        text.push(' ');
                        text.push_str(&joined.join(" / "));
                    }
                }
            }
            continue;
        }
        if let Some(block) = fence.as_mut() {
            block.push(line.clone());
            continue;
        }
        let indent = line.len() - line.trim_start().len();
        if let Some(c) = js_re!(r"^(\s*)(?:[-*+]|\d+[.)])\s+(.+)$").captures(line) {
            flush_para(&mut paragraph, &mut out);
            if let Some((_, text)) = current.take() {
                out.push((true, plain(&text)));
            }
            current = Some((c[1].len(), c[2].to_string()));
            continue;
        }
        if line.trim().is_empty() {
            flush_para(&mut paragraph, &mut out);
            continue;
        }
        if line.trim_start().starts_with('|') || line.trim_start().starts_with('#') {
            continue;
        }
        match current.as_mut() {
            Some((at, text)) if indent > *at => {
                text.push(' ');
                text.push_str(line.trim());
            }
            _ => {
                if let Some((_, text)) = current.take() {
                    out.push((true, plain(&text)));
                }
                paragraph.push(' ');
                paragraph.push_str(line.trim());
            }
        }
    }
    flush_para(&mut paragraph, &mut out);
    if let Some((_, text)) = current {
        out.push((true, plain(&text)));
    }
    out
}

/// Fenced code lines and inline code spans, in order, with the directory a following "in `dir`" names.
fn code_spans(body: &[String], root: &str) -> Vec<(String, Option<String>)> {
    let mut out: Vec<(String, Option<String>)> = Vec::new();
    let mut fenced = false;
    for line in body {
        if is_fence(line) {
            fenced = !fenced;
            continue;
        }
        if fenced {
            out.push((line.trim().to_string(), None));
            continue;
        }
        let mut pending = 0; // spans on this line still without a cwd
        for m in js_re!(r"`([^`]+)`").captures_iter(line) {
            let span = m[1].trim();
            let before = &line[..m.get(0).map_or(0, |g| g.start())];
            let dir = span.trim_end_matches('/');
            if before.trim_end().ends_with(" in")
                && !dir.is_empty()
                && !dir.contains(' ')
                && is_dir(&join(&[root, dir]))
            {
                let n = out.len();
                for (_, cwd) in &mut out[n - pending..] {
                    *cwd = Some(dir.to_string());
                }
                pending = 0;
                continue;
            }
            out.push((span.to_string(), None));
            pending += 1;
        }
    }
    out
}

// ── Manifests ────────────────────────────────────────────────────────────────

#[derive(Clone, Debug, Default)]
struct Manifest {
    /// The directory, relative; "" for the root.
    dir: String,
    file: &'static str,
    lang: &'static str,
    name: Option<String>,
    description: Option<String>,
    /// package.json scripts.
    scripts: Vec<(String, String)>,
    workspaces: bool,
}

fn toml_value(text: &str, table: &str, key: &str) -> Option<String> {
    let mut inside = false;
    for line in text.lines() {
        let t = line.trim();
        if t.starts_with('[') {
            inside = t == format!("[{table}]");
            continue;
        }
        if inside
            && let Some(c) = js_re!(r#"^([A-Za-z0-9_-]+)\s*=\s*"((?:[^"\\]|\\.)*)""#).captures(t)
            && &c[1] == key
        {
            return Some(c[2].replace("\\\"", "\"")).filter(|v| !v.trim().is_empty());
        }
    }
    None
}

fn read_manifest(r: &mut Reader, dir: &str, file: &'static str) -> Manifest {
    let rel = join(&[dir, file]);
    let text = r.read(&rel, DOC_MAX);
    let mut m = Manifest { dir: dir.to_string(), file, ..Default::default() };
    match file {
        "package.json" => {
            let v: Value = serde_json::from_str(&text).unwrap_or(Value::Null);
            let str_of = |k: &str| v.get(k).and_then(Value::as_str).map(String::from).filter(|s| !s.trim().is_empty());
            m.name = str_of("name");
            m.description = str_of("description");
            m.workspaces = v.get("workspaces").is_some_and(|w| !w.is_null());
            if let Some(scripts) = v.get("scripts").and_then(Value::as_object) {
                m.scripts = scripts.iter().filter_map(|(k, v)| Some((k.clone(), v.as_str()?.to_string()))).collect();
            }
            let has_ts = ["dependencies", "devDependencies"]
                .iter()
                .any(|k| v.get(k).and_then(|d| d.get("typescript")).is_some())
                || r.exists(&join(&[dir, "tsconfig.json"]))
                || r.exists("tsconfig.json");
            m.lang = if has_ts { "TypeScript" } else { "JavaScript" };
        }
        "Cargo.toml" => {
            m.lang = "Rust";
            m.name = toml_value(&text, "package", "name");
            m.description = toml_value(&text, "package", "description");
            m.workspaces = text.lines().any(|l| l.trim() == "[workspace]") && text.contains("members");
        }
        "Package.swift" => {
            m.lang = "Swift";
            m.name = js_re!(r#"Package\s*\(\s*name:\s*"([^"]+)""#).captures(&text).map(|c| c[1].to_string());
        }
        "pyproject.toml" | "setup.py" => {
            m.lang = "Python";
            m.name = toml_value(&text, "project", "name").or_else(|| toml_value(&text, "tool.poetry", "name"));
            m.description =
                toml_value(&text, "project", "description").or_else(|| toml_value(&text, "tool.poetry", "description"));
        }
        "go.mod" => {
            m.lang = "Go";
            m.name = js_re!(r"(?m)^module\s+(\S+)").captures(&text).map(|c| c[1].to_string());
        }
        "Gemfile" => m.lang = "Ruby",
        "build.gradle" | "build.gradle.kts" | "pom.xml" => m.lang = "JVM",
        "pubspec.yaml" => m.lang = "Dart",
        "project.godot" => m.lang = "Godot",
        "deno.json" => m.lang = "Deno",
        "composer.json" => m.lang = "PHP",
        "mix.exs" => m.lang = "Elixir",
        _ => {}
    }
    m
}

/// Fixture and sample repos inside a repo describe nothing about the repo itself.
fn is_fixture(path: &str) -> bool {
    js_re!(r"(?i)(^|/)(fixtures?|testdata|test-fixtures|__fixtures__|snapshots|node_modules|vendor|third_party|target|build|dist|\.build|Pods)/")
        .is_match(path)
}

/// Manifests in the tracked files (or the top two levels without git), shallowest first.
fn manifests(r: &mut Reader, tracked: &[Entry]) -> Vec<Manifest> {
    let mut found: Vec<(String, &'static str)> = Vec::new();
    if tracked.is_empty() {
        for top in std::iter::once(String::new()).chain(list_dir(r.root).into_iter().filter(|d| !d.starts_with('.'))) {
            let dirs: Vec<String> = if top.is_empty() {
                vec![String::new()]
            } else {
                std::iter::once(top.clone())
                    .chain(list_dir(&join(&[r.root, &top])).into_iter().map(|d| format!("{top}/{d}")))
                    .collect()
            };
            for d in dirs {
                for f in MANIFESTS {
                    if r.exists(&join(&[&d, f])) && !found.iter().any(|(x, _)| *x == d) {
                        found.push((d.clone(), f));
                    }
                }
            }
        }
    } else {
        for e in tracked {
            let depth = e.path.matches('/').count();
            if depth > 3 || is_fixture(&e.path) {
                continue;
            }
            let base = basename(&e.path);
            if let Some(f) = MANIFESTS.iter().find(|m| **m == base) {
                let dir = e.path.rsplit_once('/').map_or(String::new(), |(d, _)| d.to_string());
                if !found.iter().any(|(x, _)| *x == dir) {
                    found.push((dir, f));
                }
            }
        }
    }
    found.sort_by(|a, b| a.0.matches('/').count().cmp(&b.0.matches('/').count()).then(a.0.cmp(&b.0)));
    found.into_iter().take(60).map(|(dir, f)| read_manifest(r, &dir, f)).collect()
}

fn package_manager(r: &Reader) -> &'static str {
    if r.exists("bun.lock") || r.exists("bun.lockb") {
        "bun"
    } else if r.exists("pnpm-lock.yaml") {
        "pnpm"
    } else if r.exists("yarn.lock") {
        "yarn"
    } else {
        "npm"
    }
}

// ── README ───────────────────────────────────────────────────────────────────

fn readme_name(r: &Reader) -> Option<String> {
    list_dir(r.root).into_iter().find(|e| js_re!(r"(?i)^readme(\.(md|markdown|txt|rst))?$").is_match(e))
}

/// "path  description" maps in the README (code blocks, lists, tables), for paths that exist.
fn readme_map(readme: &str, r: &Reader) -> IndexMap<String, String> {
    let mut out = IndexMap::new();
    for line in readme.lines() {
        let caps = js_re!(r"^\s*(?:[-*]\s+)?\**`?([A-Za-z0-9_.][A-Za-z0-9_./*-]*)`?\**(?:\s{2,}|\s+[—–:-]\s+)(\S.*)$")
            .captures(line)
            .or_else(|| js_re!(r"^\s*\|\s*`?([A-Za-z0-9_.][A-Za-z0-9_./*-]*)`?\s*\|\s*([^|]+?)\s*\|").captures(line));
        let Some(c) = caps else { continue };
        let path = c[1].trim_end_matches('/').trim_end_matches("/*").to_string();
        let role = plain(&c[2]);
        if path.is_empty() || path.contains('*') || role.len() < 4 || !r.exists(&path) || out.contains_key(&path) {
            continue;
        }
        out.insert(path, one_line(&role, 140));
    }
    out
}

/// The README's first prose paragraph, without badges, HTML or headings.
fn readme_intro(readme: &str) -> Option<String> {
    let mut text = js_re!(r"<!--[\s\S]*?-->").replace_all(readme, "").into_owned();
    text = js_re!(r"\[!\[[^\]]*\]\([^)]*\)\]\([^)]*\)").replace_all(&text, "").into_owned();
    let mut fenced = false;
    let mut para: Vec<&str> = Vec::new();
    for line in text.lines() {
        if is_fence(line) {
            fenced = !fenced;
            continue;
        }
        let t = line.trim();
        let skip = fenced
            || t.starts_with('#')
            || t.starts_with('<')
            || t.starts_with("![")
            || t.starts_with('|')
            || t.starts_with('>')
            || t.starts_with("---")
            || t.starts_with("===");
        if t.is_empty() || skip {
            if !para.is_empty() {
                break;
            }
            continue;
        }
        // A list is instructions, not a description of the project.
        if para.is_empty() && js_re!(r"^([-*+]|\d+[.)])\s").is_match(t) {
            continue;
        }
        para.push(t);
    }
    let p = plain(&para.join(" "));
    (p.len() > 10).then_some(p)
}

/// The first `n` sentences.
fn sentences(text: &str, n: usize) -> String {
    let mut out = String::new();
    let mut count = 0;
    for part in js_re!(r"[.!?](\s|$)").split(text) {
        let part = part.trim();
        if part.is_empty() {
            continue;
        }
        out.push_str(part);
        out.push_str(". ");
        count += 1;
        if count >= n {
            break;
        }
    }
    out.trim().to_string()
}

/// Root-level markdown files the README's opening points to ("Start with [SOTTO.md](SOTTO.md): rules…").
fn linked_docs(readme: &str, r: &Reader) -> Vec<String> {
    let head: String = readme.chars().take(4000).collect();
    let mut out: Vec<String> = Vec::new();
    for c in js_re!(r"\]\(\.?/?([A-Za-z0-9_.-]+\.md)\)").captures_iter(&head) {
        let f = c[1].to_string();
        let skip = js_re!(r"(?i)^(readme|changelog|license|code_of_conduct|security)").is_match(&f);
        if !skip && r.exists(&f) && !out.contains(&f) && !RULE_DOCS.contains(&f.as_str()) {
            out.push(f);
        }
    }
    out.truncate(3);
    out
}

// ── Gates ────────────────────────────────────────────────────────────────────

fn is_gate_command(cmd: &str) -> bool {
    js_re!(
        r"(?i)(^|[\s/:-])(test|tests|check|lint|clippy|fmt|format|typecheck|type-check|tsc|build|e2e|pytest|vet|biome|eslint|ruff|mypy|prettier|swiftlint|golangci-lint|jest|vitest|verify)($|[\s.:-])"
    )
    .is_match(cmd)
}

/// The commands in a shell snippet worth running as checks: wrappers ("annotate.sh any -- cargo test"),
/// pipes and redirections stripped, `&&` chains split, setup and shell plumbing left out.
pub fn gate_commands(script: &str) -> Vec<String> {
    let joined = script.replace("\\\n", " ");
    let mut out: Vec<String> = Vec::new();
    for line in joined.lines() {
        for part in line.split(" && ").flat_map(|p| p.split("; ")) {
            let mut cmd = part.trim().to_string();
            if cmd.is_empty() || cmd.starts_with('#') || cmd.contains("${{") {
                continue;
            }
            if let Some((pre, post)) = cmd.split_once(" -- ") {
                let first = pre.split_whitespace().next().unwrap_or("");
                if first.contains('/') || first.ends_with(".sh") {
                    cmd = post.trim().to_string();
                }
            }
            for cut in [" 2>&1", " | ", " >> ", " > ", " || "] {
                if let Some(at) = cmd.find(cut) {
                    cmd.truncate(at);
                }
            }
            let cmd = cmd.trim().to_string();
            let first = cmd.split_whitespace().next().unwrap_or("");
            let plumbing = js_re!(
                r"^(echo|printf|mkdir|cp|mv|rm|ln|ditto|curl|wget|apt|apt-get|brew|rustup|export|set|unset|if|then|else|elif|fi|for|while|do|done|case|esac|cd|ls|cat|sudo|git|gh|tee|du|sleep|chmod|chown|exit|source|\.|\[|\[\[|test|true|false|pushd|popd|xcodebuild|sw_vers|which|command|zip|unzip|tar|docker|aws|gcloud|az|wrangler|npx\s+wrangler)$"
            )
            .is_match(first);
            let assignment_only = js_re!(r"^[A-Za-z_][A-Za-z0-9_]*=\S*$").is_match(&cmd) || first.contains("=$(");
            let setup =
                js_re!(r"(?i)\b(install|setup|upgrade|deploy|publish|login|--version|-version)\b").is_match(&cmd);
            if plumbing || assignment_only || setup || !is_gate_command(&cmd) {
                continue;
            }
            if !out.contains(&cmd) {
                out.push(cmd);
            }
        }
    }
    out
}

fn indent_of(line: &str) -> usize {
    line.len() - line.trim_start().len()
}

fn unquote(v: &str) -> String {
    let v = v.trim();
    let v = v.split(" #").next().unwrap_or(v).trim();
    v.trim_matches(|c| c == '"' || c == '\'').to_string()
}

/// A step line's indent and text, reading the list dash that opens the step as indentation.
fn step_line(line: &str, at: usize) -> Option<(usize, String)> {
    if line.trim().is_empty() || line.trim_start().starts_with('#') {
        return None;
    }
    let indent = indent_of(line);
    let text = line.trim_start();
    if at >= 2 && indent == at - 2 && text.starts_with("- ") {
        return Some((at, text[2..].trim_start().to_string()));
    }
    Some((indent, text.to_string()))
}

/// A step's keys at `at` indent: one-line values, and `|` / `>` blocks dedented.
fn step_keys(lines: &[&str], at: usize) -> HashMap<String, String> {
    let mut out = HashMap::new();
    let mut i = 0;
    while i < lines.len() {
        let line = step_line(lines[i], at);
        i += 1;
        let Some((indent, text)) = line else { continue };
        if indent != at {
            continue;
        }
        let Some((key, value)) = text.split_once(':') else { continue };
        let (key, value) = (key.trim().to_string(), value.trim());
        if value.starts_with('|') || value.starts_with('>') {
            let mut block = Vec::new();
            while i < lines.len() && (lines[i].trim().is_empty() || indent_of(lines[i]) > at) {
                block.push(lines[i].trim_start().to_string());
                i += 1;
            }
            out.insert(key, block.join("\n"));
        } else {
            out.insert(key, unquote(value));
        }
    }
    out
}

/// Check commands from one GitHub Actions workflow: each job's steps' `run`, with their working directory.
pub fn workflow_gates(yaml: &str) -> Vec<Gate> {
    let lines: Vec<&str> = yaml.lines().collect();
    let Some(jobs_at) = lines.iter().position(|l| l.trim_end() == "jobs:") else { return Vec::new() };
    let body: Vec<(usize, &str)> = lines
        .iter()
        .enumerate()
        .skip(jobs_at + 1)
        .filter(|(_, l)| !l.trim().is_empty() && !l.trim_start().starts_with('#'))
        .map(|(i, l)| (i, *l))
        .collect();
    let Some(job_indent) = body.first().map(|(_, l)| indent_of(l)) else { return Vec::new() };
    let mut starts: Vec<(usize, String)> = Vec::new();
    for (i, l) in &body {
        if indent_of(l) < job_indent {
            break;
        }
        if indent_of(l) == job_indent
            && let Some(c) = js_re!(r"^\s*([A-Za-z0-9_.-]+):\s*$").captures(l)
        {
            starts.push((*i, c[1].to_string()));
        }
    }
    let end_of_jobs = body.iter().find(|(_, l)| indent_of(l) < job_indent).map_or(lines.len(), |(i, _)| *i);
    let mut out = Vec::new();
    for (n, (start, id)) in starts.iter().enumerate() {
        let end = starts.get(n + 1).map_or(end_of_jobs, |(i, _)| *i);
        let job = &lines[start + 1..end];
        let Some(props) =
            job.iter().find(|l| !l.trim().is_empty() && !l.trim_start().starts_with('#')).map(|l| indent_of(l))
        else {
            continue;
        };
        let prop = |key: &str| {
            job.iter()
                .find(|l| indent_of(l) == props && l.trim_start().starts_with(&format!("{key}:")))
                .map(|l| unquote(l.trim_start()[key.len() + 1..].trim()))
        };
        let mut name = prop("name").filter(|n| !n.is_empty()).unwrap_or_else(|| id.clone());
        if prop("runs-on").is_some_and(|r| r.contains("macos")) && !name.to_lowercase().contains("mac") {
            name.push_str(" (macOS)");
        }
        let Some(steps_at) = job.iter().position(|l| indent_of(l) == props && l.trim() == "steps:") else { continue };
        let default_wd =
            job[..steps_at].iter().find_map(|l| l.trim_start().strip_prefix("working-directory:").map(unquote));
        let steps = &job[steps_at + 1..];
        let Some(dash) = steps.iter().find(|l| l.trim_start().starts_with("- ")).map(|l| indent_of(l)) else {
            continue;
        };
        let mut i = 0;
        while i < steps.len() {
            if !(indent_of(steps[i]) == dash && steps[i].trim_start().starts_with("- ")) {
                i += 1;
                continue;
            }
            let mut j = i + 1;
            while j < steps.len()
                && (steps[j].trim().is_empty()
                    || indent_of(steps[j]) > dash
                    || (indent_of(steps[j]) == dash && !steps[j].trim_start().starts_with("- ")))
            {
                j += 1;
            }
            let keys = step_keys(&steps[i..j], dash + 2);
            i = j;
            let Some(script) = keys.get("run") else { continue };
            let cwd = keys.get("working-directory").cloned().or_else(|| default_wd.clone());
            let cwd = cwd
                .map(|c| c.trim_start_matches("./").trim_end_matches('/').to_string())
                .filter(|c| !c.is_empty() && c != ".");
            let step = keys.get("name").cloned().filter(|s| !s.is_empty());
            for command in gate_commands(script) {
                let gate_name = match &step {
                    Some(s) => format!("{name}: {s}"),
                    None => name.clone(),
                };
                out.push(Gate { name: one_line(&gate_name, 60), command, cwd: cwd.clone() });
            }
        }
    }
    out
}

fn known_tool(cmd: &str) -> bool {
    let first = cmd.split_whitespace().find(|w| !w.contains('=')).unwrap_or("");
    js_re!(
        r"^(cargo|bun|bunx|npm|npx|pnpm|yarn|swift|make|just|pytest|python3?|uv|poetry|ruff|mypy|go|tsc|biome|eslint|prettier|deno|gradle|\./gradlew|mvn|bash|sh|flutter|dart|mix|bundle|rake|rspec|tox|nox|xcodebuild|zig|dotnet|scripts/\S+|\./\S+)$"
    )
    .is_match(first)
}

struct Gates {
    list: Vec<Gate>,
}

impl Gates {
    /// Add unless the same command is there already (a gate without a cwd matches any).
    fn add(&mut self, gate: Gate) {
        let dup = self
            .list
            .iter()
            .any(|g| g.command == gate.command && (g.cwd == gate.cwd || gate.cwd.is_none() || g.cwd.is_none()));
        if !dup {
            self.list.push(gate);
        }
    }
}

fn build_gates(r: &mut Reader, manifests: &[Manifest], docs: &[(String, String)]) -> Vec<Gate> {
    let mut gates = Gates { list: Vec::new() };
    // 1. The project's own entry points: root package scripts and make/just targets.
    let pm = package_manager(r);
    if let Some(root) = manifests.iter().find(|m| m.dir.is_empty() && m.file == "package.json") {
        let wanted = ["check", "ci", "verify", "validate", "test", "lint", "typecheck", "type-check", "e2e"];
        let umbrella: Vec<&(String, String)> =
            root.scripts.iter().filter(|(k, _)| ["check", "ci", "verify", "validate"].contains(&k.as_str())).collect();
        for (key, body) in &root.scripts {
            if !wanted.contains(&key.as_str()) {
                continue;
            }
            // A script the umbrella one already runs is covered by it.
            let covered =
                umbrella.iter().any(|(k, b)| k != key && js_re!(r"[\w:-]+").find_iter(b).any(|w| w.as_str() == key));
            if covered || body.contains("no test specified") {
                continue;
            }
            let command = match (pm, key.as_str()) {
                ("npm", "test") => "npm test".to_string(),
                ("npm", _) => format!("npm run {key}"),
                ("yarn", _) => format!("yarn {key}"),
                (pm, _) => format!("{pm} run {key}"),
            };
            gates.add(Gate { name: format!("package.json {key}"), command, cwd: None });
        }
    }
    for (file, runner) in [("Makefile", "make"), ("makefile", "make"), ("justfile", "just"), ("Justfile", "just")] {
        if !r.exists(file) {
            continue;
        }
        let text = r.read(file, DOC_MAX);
        for c in js_re!(r"(?m)^([A-Za-z][\w-]*)(?:\s[^:=\n]*)?:(?:[^=]|$)").captures_iter(&text) {
            let target = &c[1];
            if ["test", "check", "lint", "ci", "verify", "fmt", "format", "typecheck", "e2e"].contains(&target) {
                gates.add(Gate { name: format!("{file} {target}"), command: format!("{runner} {target}"), cwd: None });
            }
        }
    }
    // 2. What CI runs.
    let mut workflows: Vec<String> =
        r.list(".github/workflows").into_iter().filter(|f| f.ends_with(".yml") || f.ends_with(".yaml")).collect();
    workflows.sort();
    for wf in workflows {
        let text = r.read(&format!(".github/workflows/{wf}"), DOC_MAX);
        let title = js_re!(r"(?m)^name:\s*(.+)$").captures(&text).map(|c| unquote(&c[1])).unwrap_or_default();
        if js_re!(r"(?i)release|deploy|publish|pages|docs|stale|label|dependabot").is_match(&format!("{wf} {title}")) {
            continue;
        }
        for g in workflow_gates(&text) {
            gates.add(g);
        }
    }
    // 3. Commands the docs give in their commands / testing / quality sections.
    for (file, text) in docs {
        // Agent and contribution docs are about how to work here: commands count anywhere in them.
        let whole_doc = RULE_DOCS.contains(&file.as_str());
        let mut secs = sections(text);
        if whole_doc {
            secs.insert(0, Section { heading: String::new(), body: text.lines().map(String::from).collect() });
        }
        for s in secs {
            if !whole_doc && !js_re!(r"(?i)\b(commands?|gates?|quality|test(s|ing)?|checks?|build(ing)?|lint(ing)?|develop(ment|ing)?|getting started|scripts|ci|verify|verification|before (you )?(push|commit))\b")
                .is_match(&s.heading)
            {
                continue;
            }
            for (span, cwd) in code_spans(&s.body, r.root) {
                for command in gate_commands(span.trim_start_matches("$ ")) {
                    if known_tool(&command) {
                        let name =
                            if s.heading.is_empty() { file.clone() } else { format!("{file}: {}", plain(&s.heading)) };
                        let name = one_line(&name, 60);
                        gates.add(Gate { name, command, cwd: cwd.clone() });
                    }
                }
            }
        }
    }
    // 4. Each ecosystem's own test command, for packages nothing above covers.
    for m in manifests {
        let (command, prefix) = match m.file {
            "Cargo.toml" => ("cargo test", "cargo test"),
            "Package.swift" => ("swift test", "swift test"),
            "go.mod" => ("go test ./...", "go test"),
            "pyproject.toml" => {
                let runner = if r.exists(&join(&[&m.dir, "uv.lock"])) {
                    "uv run pytest"
                } else if r.exists(&join(&[&m.dir, "poetry.lock"])) {
                    "poetry run pytest"
                } else {
                    "pytest"
                };
                (runner, "pytest")
            }
            _ => continue,
        };
        let cwd = Some(m.dir.clone()).filter(|d| !d.is_empty());
        let has = gates.list.iter().any(|g| g.command.contains(prefix) && (g.cwd == cwd || g.cwd.is_none()));
        if !has {
            gates.add(Gate {
                name: format!("{} ({})", m.file, if m.dir.is_empty() { "root" } else { &m.dir }),
                command: command.into(),
                cwd,
            });
        }
    }
    let mut list = gates.list;
    list.truncate(MAX_GATES);
    list
}

// ── Conventions ──────────────────────────────────────────────────────────────

const GIT_WORDS: &str = r"(?i)\b(commits?|branch(es)?|push(es|ed)?|pull requests?|PRs?|merges?|rebase|trailers?|force-push|worktrees?|squash|changelog|signed-off)\b";

fn convention_score(text: &str) -> u32 {
    let mut s = 0;
    if js_re!(GIT_WORDS).is_match(text) {
        s += 3;
    }
    if js_re!(r"(?i)\b(tests?|lint|typecheck|checks?|ci|gates?|clippy|fmt)\b").is_match(text) {
        s += 2;
    }
    if js_re!(r"(?i)\b(never|always|must|don't|do not|only|required|prefer|avoid)\b").is_match(text) {
        s += 1;
    }
    s
}

/// Rules from the docs: every list item of an agent instruction or contribution doc, and the items of the
/// rule sections (git, conventions, style, quality gate…) of the docs the README points to.
fn doc_conventions(docs: &[(String, String)], linked: &[String]) -> Vec<(u32, String)> {
    let mut out: Vec<(u32, String)> = Vec::new();
    for (file, text) in docs {
        let whole_doc = !linked.contains(file);
        let mut secs = sections(text);
        if secs.is_empty() || whole_doc {
            // Text before the first heading counts too.
            let lines: Vec<String> = text.lines().map(String::from).collect();
            secs.insert(0, Section { heading: String::new(), body: lines });
        }
        for s in &secs {
            let rule_section = js_re!(r"(?i)\b(rules?|conventions?|guidelines?|protocol|git|commits?|branch(es|ing)?|pull requests?|PRs?|contribut\w*|style|workflow|quality gate|code review|reviews?|standards?|do'?s|don'?ts|house rules|how we work)\b")
                .is_match(&s.heading);
            if !whole_doc && !rule_section {
                continue;
            }
            if whole_doc
                && !s.heading.is_empty()
                && js_re!(r"(?i)\b(overview|architecture|structure|layout|about)\b").is_match(&s.heading)
            {
                continue;
            }
            for (is_item, text) in items(&s.body) {
                let score = convention_score(&text);
                let rule_like = score > 0 || (is_item && rule_section);
                if text.len() < 12 || !rule_like || (!is_item && score < 2) {
                    continue;
                }
                let line = redact_strict(&clip(&text, 280));
                if !out.iter().any(|(_, l)| *l == line) {
                    out.push((score + u32::from(rule_section), line));
                }
            }
        }
    }
    out
}

/// One line on the PR template: its sections and checklist.
fn pr_template(r: &mut Reader) -> Option<String> {
    let mut files: Vec<String> = PR_TEMPLATES.iter().filter(|f| r.exists(f)).map(|f| f.to_string()).collect();
    for f in r.list(".github/PULL_REQUEST_TEMPLATE") {
        files.push(format!(".github/PULL_REQUEST_TEMPLATE/{f}"));
    }
    let file = files.into_iter().next()?;
    let text = r.read(&file, DOC_MAX);
    let heads: Vec<String> =
        sections(&text).iter().map(|s| plain(&s.heading)).filter(|h| !h.is_empty()).take(6).collect();
    let checks: Vec<String> =
        js_re!(r"(?m)^\s*[-*]\s+\[[ xX]\]\s+(.+)$").captures_iter(&text).map(|c| plain(&c[1])).take(5).collect();
    if heads.is_empty() && checks.is_empty() {
        return None;
    }
    let mut line = format!("PRs follow {file}");
    if !heads.is_empty() {
        line.push_str(&format!(": sections {}", heads.join(", ")));
    }
    if !checks.is_empty() {
        line.push_str(&format!("; checklist: {}", checks.join("; ")));
    }
    Some(clip(&line, 220))
}

/// Patterns every recent commit or branch shares: a trailer, Conventional Commits, a branch prefix.
pub fn git_conventions(log: &str, branches: &str, default_branch: Option<&str>) -> Vec<String> {
    let mut out = Vec::new();
    let commits: Vec<(&str, &str)> = log
        .split('\x1e')
        .filter(|c| !c.trim().is_empty())
        .map(|c| c.split_once('\x1f').unwrap_or((c, "")))
        .map(|(s, b)| (s.trim(), b.trim()))
        .collect();
    let n = commits.len();
    if n >= 5 {
        let mut lines: IndexMap<String, usize> = IndexMap::new();
        let mut keys: IndexMap<String, usize> = IndexMap::new();
        for (_, body) in &commits {
            let mut seen = HashSet::new();
            let last = body.rsplit("\n\n").next().unwrap_or("");
            for l in last.lines().map(str::trim) {
                if let Some(c) = js_re!(r"^([A-Z][A-Za-z-]+):\s+\S").captures(l)
                    && seen.insert(l.to_string())
                {
                    *lines.entry(l.to_string()).or_default() += 1;
                    *keys.entry(c[1].to_string()).or_default() += 1;
                }
            }
        }
        let common = |count: usize| count * 10 >= n * 8;
        let mut whole: Vec<String> = lines.iter().filter(|(_, c)| common(**c)).map(|(l, _)| l.clone()).collect();
        if !whole.is_empty() {
            let count = lines.get(&whole[0]).copied().unwrap_or(0);
            whole.truncate(3);
            let shown: Vec<String> = whole.iter().map(|l| format!("`{l}`")).collect();
            out.push(format!(
                "Commit messages end with the trailer{} {} ({count} of the last {n} commits)",
                if shown.len() > 1 { "s" } else { "" },
                shown.join(" and ")
            ));
        }
        for (key, count) in &keys {
            if common(*count) && !whole.iter().any(|l| l.starts_with(&format!("{key}:"))) {
                out.push(format!("Commits carry a `{key}:` trailer ({count} of the last {n})"));
            }
        }
        let conventional = commits
            .iter()
            .filter(|(s, _)| {
                js_re!(r"^(feat|fix|chore|docs|refactor|test|tests|ci|build|perf|style|revert)(\([^)]+\))?!?: ")
                    .is_match(s)
            })
            .count();
        if conventional * 10 >= n * 6 {
            out.push(format!(
                "Commit subjects follow Conventional Commits (`feat:`, `fix(scope):`…), {conventional} of the last {n}"
            ));
        }
    }
    let names: Vec<&str> = branches
        .lines()
        .map(str::trim)
        .map(|b| {
            b.split_once('/').filter(|(remote, _)| ["origin", "upstream"].contains(remote)).map_or(b, |(_, rest)| rest)
        })
        .filter(|b| {
            !b.is_empty()
                && *b != "HEAD"
                && !b.ends_with("/HEAD")
                && !["main", "master", "develop", "dev", "trunk"].contains(b)
        })
        .filter(|b| Some(*b) != default_branch && *b != "origin" && *b != "upstream")
        .collect::<HashSet<_>>()
        .into_iter()
        .collect();
    if names.len() >= 3 {
        let mut prefixes: HashMap<&str, usize> = HashMap::new();
        for b in &names {
            if let Some((p, _)) = b.split_once('/') {
                *prefixes.entry(p).or_default() += 1;
            }
        }
        if let Some((p, c)) = prefixes.into_iter().max_by(|a, b| a.1.cmp(&b.1).then(b.0.cmp(a.0)))
            && c * 10 >= names.len() * 6
        {
            out.push(format!("Branches are named `{p}/<topic>` ({c} of {} branches)", names.len()));
        }
    }
    out
}

// ── Status ───────────────────────────────────────────────────────────────────

fn mtime(path: &str) -> u128 {
    std::fs::metadata(path)
        .ok()
        .and_then(|m| m.modified().ok())
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map_or(0, |d| d.as_nanos())
}

fn status(r: &mut Reader) -> Vec<StatusExcerpt> {
    let mut files: Vec<String> = STATUS_FILES.iter().filter(|f| r.exists(f)).map(|f| f.to_string()).collect();
    for dir in STATUS_DIRS {
        if r.exists(dir) {
            files.extend(r.list(dir).into_iter().filter(|f| f.ends_with(".md")).map(|f| format!("{dir}/{f}")));
        }
    }
    let mut dated: Vec<(u128, String)> = files.into_iter().map(|f| (mtime(&join(&[r.root, &f])), f)).collect();
    dated.sort_by(|a, b| b.0.cmp(&a.0).then(a.1.cmp(&b.1)));
    let mut out = Vec::new();
    for (_, file) in dated {
        let text = r.read(&file, DOC_MAX);
        let mut parts: Vec<String> = Vec::new();
        for s in sections(&text) {
            if !js_re!(r"(?i)^(now|next|up next|in progress|current(ly)?( focus| status| work)?|doing|this week)\b")
                .is_match(&s.heading)
            {
                continue;
            }
            let body: Vec<String> =
                items(&s.body).into_iter().map(|(item, t)| if item { format!("- {t}") } else { t }).collect();
            if !body.is_empty() {
                parts.push(format!("{}: {}", plain(&s.heading), body.join(" ")));
            }
        }
        if parts.is_empty() {
            let open: Vec<String> = js_re!(r"(?m)^\s*[-*]\s+\[ \]\s+(.+)$")
                .captures_iter(&text)
                .map(|c| format!("- {}", plain(&c[1])))
                .take(5)
                .collect();
            if !open.is_empty() {
                parts.push(format!("Open: {}", open.join(" ")));
            }
        }
        if !parts.is_empty() {
            out.push(StatusExcerpt { file, excerpt: redact_strict(&one_line(&parts.join(" "), 360)) });
        }
        if out.len() >= MAX_STATUS {
            break;
        }
    }
    out
}

// ── Building ─────────────────────────────────────────────────────────────────

fn lang_list(manifests: &[Manifest], pm: &str) -> Vec<String> {
    let mut counts: IndexMap<&str, usize> = IndexMap::new();
    for m in manifests.iter().filter(|m| !m.lang.is_empty()) {
        *counts.entry(m.lang).or_default() += 1;
    }
    let mut langs: Vec<(&str, usize)> = counts.into_iter().collect();
    langs.sort_by_key(|l| std::cmp::Reverse(l.1));
    let workspaces = manifests.iter().any(|m| m.dir.is_empty() && m.file == "package.json" && m.workspaces);
    langs
        .into_iter()
        .map(|(l, _)| match l {
            "TypeScript" | "JavaScript" if workspaces => format!("{l} ({} workspaces)", title_case(pm)),
            "TypeScript" | "JavaScript" if pm != "npm" => format!("{l} ({})", title_case(pm)),
            _ => l.to_string(),
        })
        .collect()
}

fn title_case(s: &str) -> String {
    let mut c = s.chars();
    c.next().map(|f| f.to_uppercase().collect::<String>() + c.as_str()).unwrap_or_default()
}

/// What a directory with a manifest is, when the README doesn't say.
fn manifest_role(m: &Manifest) -> String {
    let kind = match m.file {
        "Cargo.toml" => "crate",
        "Package.swift" => "package",
        "package.json" => "package",
        "go.mod" => "module",
        _ => "project",
    };
    let label = match &m.name {
        Some(n) => format!("{} {kind} {n}", m.lang),
        None => format!("{} {kind}", m.lang),
    };
    match &m.description {
        Some(d) => format!("{} ({label})", one_line(d, 110)),
        None => label,
    }
}

fn layout(r: &mut Reader, manifests: &[Manifest], map: &IndexMap<String, String>) -> Vec<LayoutEntry> {
    let mut out: Vec<LayoutEntry> = Vec::new();
    let lang_of = |path: &str| manifests.iter().find(|m| m.dir == path).map(|m| m.lang);
    // The README's own map first, in its order.
    for (path, role) in map {
        let mut role = role.clone();
        if let Some(l) = lang_of(path).filter(|l| !l.is_empty() && !role.contains(l)) {
            role.push_str(&format!(" ({l})"));
        }
        out.push(LayoutEntry { path: path.clone(), role: one_line(&role, 150) });
    }
    for m in manifests.iter().filter(|m| !m.dir.is_empty()) {
        if !out.iter().any(|e| e.path == m.dir) {
            out.push(LayoutEntry { path: m.dir.clone(), role: manifest_role(m) });
        }
    }
    let workflows: Vec<String> =
        r.list(".github/workflows").into_iter().filter(|f| f.ends_with(".yml") || f.ends_with(".yaml")).collect();
    if !workflows.is_empty() && !out.iter().any(|e| e.path.starts_with(".github")) {
        out.push(LayoutEntry {
            path: ".github/workflows".into(),
            role: format!("CI workflows: {}", workflows.join(", ")),
        });
    }
    for top in list_dir(r.root) {
        if top.starts_with('.')
            || !is_dir(&join(&[r.root, &top]))
            || out.iter().any(|e| e.path == top || e.path.starts_with(&format!("{top}/")))
        {
            continue;
        }
        if ["node_modules", "target", "dist", "build", "vendor", "venv", "__pycache__", "coverage", "out"]
            .contains(&top.as_str())
        {
            continue;
        }
        let known = match top.as_str() {
            "docs" | "doc" => Some("documentation"),
            "scripts" | "script" | "bin" | "tools" => Some("scripts and tooling"),
            "tests" | "test" | "spec" | "e2e" => Some("tests"),
            "examples" | "example" | "samples" => Some("examples"),
            "src" | "lib" => Some("source"),
            _ => None,
        };
        let sub = list_dir(&join(&[r.root, &top]));
        let readme =
            sub.iter().find(|f| js_re!(r"(?i)^readme\.md$").is_match(f)).map(|f| r.read(&format!("{top}/{f}"), 20_000));
        let from_readme = readme.as_deref().and_then(readme_intro).map(|i| sentences(&i, 1));
        let role = from_readme.or(known.map(String::from)).unwrap_or_else(|| format!("{} entries", sub.len()));
        out.push(LayoutEntry { path: top, role: one_line(&role, 150) });
    }
    out.truncate(MAX_LAYOUT);
    out
}

/// The default branch's head commit: origin/HEAD's target, else main or master.
fn default_head(dirs: &GitDirs) -> Option<(String, String)> {
    let symbolic = read_text(&join(&[&dirs.common_dir, "refs", "remotes", "origin", "HEAD"]), 4096);
    let mut candidates: Vec<String> = Vec::new();
    if let Some(r) = symbolic.trim().strip_prefix("ref:") {
        candidates.push(r.trim().to_string());
    }
    for b in ["main", "master", "trunk", "develop"] {
        candidates.push(format!("refs/remotes/origin/{b}"));
        candidates.push(format!("refs/heads/{b}"));
    }
    candidates.into_iter().find_map(|r| {
        let sha = ref_sha(dirs, &r)?;
        let name = r.rsplit('/').next().unwrap_or("").to_string();
        Some((name, sha))
    })
}

pub struct Built {
    pub brief: ProjectBrief,
    /// The files and directories it was built from, relative to the root.
    pub sources: Vec<String>,
}

/// Build the brief for the repo at `root`. Reads files and runs git twice; tens of milliseconds.
pub fn build(root: &str) -> Built {
    let mut r = Reader { root, sources: Vec::new() };
    let dirs = git_dirs(root);
    let tracked = dirs.as_ref().map(|d| tracked_files(root, d, Duration::from_secs(5)).entries).unwrap_or_default();
    let manifests = manifests(&mut r, &tracked);
    let readme_file = readme_name(&r);
    let readme = readme_file.as_deref().map(|f| r.read(f, DOC_MAX)).unwrap_or_default();
    let map = readme_map(&readme, &r);
    let linked = linked_docs(&readme, &r);
    let mut docs: Vec<(String, String)> = Vec::new();
    for f in RULE_DOCS.iter().map(|f| f.to_string()).chain(linked.iter().cloned()) {
        if r.exists(&f) {
            let text = r.read(&f, DOC_MAX);
            if !text.trim().is_empty() {
                docs.push((f, text));
            }
        }
    }
    let mut gate_docs = docs.clone();
    if let Some(f) = &readme_file {
        gate_docs.push((f.clone(), readme.clone()));
    }
    let gates = build_gates(&mut r, &manifests, &gate_docs);

    // Conventions: what git history shows every commit and branch share, then the docs' rules by weight.
    let default = dirs.as_ref().and_then(default_head);
    let log = run(&["git", "log", "-n", "40", "--no-merges", "--format=%x1e%s%x1f%b"], root, Duration::from_secs(5))
        .unwrap_or_default();
    // The shared branches say how the team names them; local ones only when there are hardly any shared.
    let refs = |kind: &str| {
        run(&["git", "for-each-ref", "--format=%(refname:short)", kind], root, Duration::from_secs(5))
            .unwrap_or_default()
    };
    let remote = refs("refs/remotes");
    let branches = if remote.lines().count() >= 4 { remote } else { refs("refs/heads") };
    let mut doc_rules = doc_conventions(&docs, &linked);
    doc_rules.sort_by_key(|r| std::cmp::Reverse(r.0));
    let mut conventions: Vec<String> = Vec::new();
    for mined in git_conventions(&log, &branches, default.as_ref().map(|(n, _)| n.as_str())) {
        // A trailer the docs already spell out isn't repeated.
        let key = js_re!(r"`([A-Z][A-Za-z-]+):").captures(&mined).map(|c| c[1].to_string());
        if key.is_some_and(|k| doc_rules.iter().any(|(_, l)| l.contains(&format!("{k}:")))) {
            continue;
        }
        conventions.push(mined);
    }
    if let Some(t) = pr_template(&mut r) {
        conventions.push(t);
    }
    conventions.extend(doc_rules.into_iter().map(|(_, l)| l));
    conventions.truncate(MAX_CONVENTIONS);

    // Summary: the README's opening, the parts, the main tech.
    let root_manifest = manifests.iter().find(|m| m.dir.is_empty());
    let title = js_re!(r"(?m)^#\s+(.+)$")
        .captures(&readme)
        .map(|c| plain(&c[1]))
        .or_else(|| root_manifest.and_then(|m| m.name.clone()))
        .unwrap_or_else(|| basename(root));
    let intro = readme_intro(&readme)
        .or_else(|| root_manifest.and_then(|m| m.description.clone()))
        .or_else(|| docs.iter().find_map(|(_, t)| readme_intro(t)));
    let layout = layout(&mut r, &manifests, &map);
    let mut summary = match intro {
        Some(i) => format!("{title}: {}", sentences(&i, 2)),
        None => format!("{title}."),
    };
    let parts: Vec<&str> = layout
        .iter()
        .filter(|e| map.contains_key(&e.path) || manifests.iter().any(|m| m.dir == e.path))
        .map(|e| e.path.as_str())
        .take(8)
        .collect();
    if parts.len() >= 2 {
        summary.push_str(&format!(" Parts: {}.", parts.join(", ")));
    }
    let mut tech = lang_list(&manifests, package_manager(&r));
    let entries = list_dir(root);
    for s in super::stack::detect_stack(root, &entries).into_iter().take(3) {
        if !tech.iter().any(|t| t.to_lowercase().contains(&s.to_lowercase())) {
            tech.push(s);
        }
    }
    if !tech.is_empty() {
        summary.push_str(&format!(" Main tech: {}.", tech.join(", ")));
    }
    let mut brief = ProjectBrief {
        summary: redact_strict(&clip(&summary, 700)),
        layout,
        gates,
        conventions,
        status: status(&mut r),
    };
    trim(&mut brief, BRIEF_BUDGET);
    for dir in [".github/workflows", ".github", ""] {
        if !r.sources.iter().any(|s| s == dir) {
            r.sources.push(dir.to_string());
        }
    }
    Built { brief, sources: r.sources }
}

fn cost(b: &ProjectBrief) -> usize {
    serde_json::to_string(b).map_or(0, |s| s.len())
}

/// Fit the brief to `budget` characters of JSON: status first, then the tails of layout, conventions and gates.
pub fn trim(b: &mut ProjectBrief, budget: usize) {
    while cost(b) > budget {
        if b.status.len() > 2 {
            b.status.pop();
        } else if b.layout.len() > 12 {
            b.layout.pop();
        } else if b.conventions.len() > 10 {
            b.conventions.pop();
        } else if !b.status.is_empty() {
            b.status.pop();
        } else if b.gates.len() > 10 {
            b.gates.pop();
        } else if b.layout.len() > 6 {
            b.layout.pop();
        } else if b.conventions.len() > 6 {
            b.conventions.pop();
        } else if b.summary.chars().count() > 300 {
            b.summary = clip(&b.summary, 300);
        } else if b.layout.pop().is_none() && b.conventions.pop().is_none() && b.gates.pop().is_none() {
            break;
        }
    }
}

// ── Cache ────────────────────────────────────────────────────────────────────

#[derive(Serialize, Deserialize, Clone, Debug)]
struct Stored {
    format: u32,
    root: String,
    key: String,
    sources: Vec<String>,
    brief: ProjectBrief,
}

#[derive(Default)]
struct Slot {
    stored: Option<Arc<Stored>>,
    building: bool,
    /// The disk copy was looked for.
    loaded: bool,
}

static BRIEFS: LazyLock<Mutex<HashMap<String, Slot>>> = LazyLock::new(|| Mutex::new(HashMap::new()));

/// What the cached brief depends on: the format, the default branch's head, and each source's mtime and size.
pub fn key(root: &str, sources: &[String]) -> String {
    let head = git_dirs(root).and_then(|d| default_head(&d)).map(|(_, sha)| sha).unwrap_or_default();
    let mut text = format!("{FORMAT}|{root}|{head}");
    for s in sources {
        let stamp = std::fs::metadata(join(&[root, s]))
            .ok()
            .map(|m| {
                let t = m.modified().ok().and_then(|t| t.duration_since(UNIX_EPOCH).ok()).map_or(0, |d| d.as_nanos());
                format!("{t}:{}", m.len())
            })
            .unwrap_or_else(|| "-".into());
        text.push_str(&format!("|{s}={stamp}"));
    }
    format!("{:016x}", super::fs::fnv64(&text))
}

fn load(data_dir: &str, root: &str) -> Option<Stored> {
    let text = read_text(&brain_file(data_dir, "brief", root), 1_000_000);
    let stored: Stored = serde_json::from_str(&text).ok()?;
    (stored.format == FORMAT && stored.root == root).then_some(stored)
}

fn start_build(root: &str, data_dir: Option<&str>) {
    let (root, data_dir) = (root.to_string(), data_dir.map(String::from));
    std::thread::spawn(move || {
        let built = build(&root);
        let stored = Stored {
            format: FORMAT,
            key: key(&root, &built.sources),
            root: root.clone(),
            sources: built.sources,
            brief: built.brief,
        };
        if let Some(dir) = &data_dir
            && let Ok(bytes) = serde_json::to_vec(&stored)
        {
            let _ = write_private(&brain_file(dir, "brief", &root), &bytes);
        }
        let mut slots = BRIEFS.lock().unwrap_or_else(|e| e.into_inner());
        let slot = slots.entry(root).or_default();
        slot.stored = Some(Arc::new(stored));
        slot.building = false;
    });
}

/// The brief for the repo at `root`: the cached one when its key still holds; else the stale one while a
/// rebuild runs in the background; with nothing cached at all (memory or disk), a build waited for until
/// `deadline`.
pub fn brief(root: &str, data_dir: Option<&str>, deadline: Instant) -> Option<ProjectBrief> {
    let current = {
        let mut slots = BRIEFS.lock().unwrap_or_else(|e| e.into_inner());
        let slot = slots.entry(root.to_string()).or_default();
        if slot.stored.is_none() && !slot.loaded {
            slot.loaded = true;
            slot.stored = data_dir.and_then(|d| load(d, root)).map(Arc::new);
        }
        slot.stored.clone()
    };
    if let Some(s) = &current
        && s.key == key(root, &s.sources)
    {
        return Some(s.brief.clone());
    }
    {
        let mut slots = BRIEFS.lock().unwrap_or_else(|e| e.into_inner());
        let slot = slots.entry(root.to_string()).or_default();
        if !slot.building {
            slot.building = true;
            start_build(root, data_dir);
        }
    }
    if let Some(s) = current {
        return Some(s.brief.clone());
    }
    loop {
        let ready = BRIEFS.lock().unwrap_or_else(|e| e.into_inner()).get(root).and_then(|s| s.stored.clone());
        if let Some(s) = ready {
            return Some(s.brief.clone());
        }
        if Instant::now() >= deadline {
            return None;
        }
        std::thread::sleep(Duration::from_millis(2));
    }
}

/// Forget the in-memory briefs (tests: the next call reads the disk copy).
#[cfg(test)]
pub fn forget(root: &str) {
    BRIEFS.lock().unwrap_or_else(|e| e.into_inner()).remove(root);
}

/// Wait (up to `timeout`) for a background build of this repo to finish. For tests.
#[cfg(test)]
pub fn wait_built(root: &str, timeout: Duration) -> bool {
    let until = Instant::now() + timeout;
    loop {
        if BRIEFS.lock().unwrap_or_else(|e| e.into_inner()).get(root).is_some_and(|s| !s.building && s.stored.is_some())
        {
            return true;
        }
        if Instant::now() >= until {
            return false;
        }
        std::thread::sleep(Duration::from_millis(5));
    }
}
