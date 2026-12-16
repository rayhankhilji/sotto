//! The repository: its root, git metadata read from files, a trimmed tree, the README and agent instructions.

use super::exec::run;
use super::fs::{READ_MAX, basename, dirname, is_absolute, is_dir, join, list_dir, read_text, resolve};
use super::text::{budget, clean_remote, clip, one_line};
use crate::contracts::CommitRef;
use crate::{js, js_re};
use indexmap::IndexMap;
use std::collections::{HashMap, HashSet};
use std::time::Duration;

/// Files that mark a project root even without git (a Godot project in a plain folder still counts).
const ROOT_MARKERS: [&str; 9] = [
    ".git",
    "package.json",
    "Cargo.toml",
    "pyproject.toml",
    "go.mod",
    "project.godot",
    "Package.swift",
    "deno.json",
    "pubspec.yaml",
];

/// Nearest ancestor of `cwd` that is a git repo, else the nearest with a project marker. Never $HOME or /.
pub fn find_root(cwd: &str, home: &str) -> Option<String> {
    let mut marker_root = None;
    let mut dir = resolve(&[cwd]);
    loop {
        let parent = dirname(&dir);
        if dir == home || dir == parent {
            break;
        }
        let entries = list_dir(&dir);
        if entries.iter().any(|e| e == ".git") {
            return Some(dir);
        }
        if marker_root.is_none() && ROOT_MARKERS.iter().any(|m| entries.iter().any(|e| e == m)) {
            marker_root = Some(dir.clone());
        }
        dir = parent;
    }
    marker_root
}

#[derive(Clone, Debug)]
pub struct GitDirs {
    /// Per-worktree dir (HEAD lives here).
    pub git_dir: String,
    /// Shared dir (config lives here); differs from git_dir in linked worktrees.
    pub common_dir: String,
}

pub fn git_dirs(root: &str) -> Option<GitDirs> {
    let dot_git = join(&[root, ".git"]);
    let meta = std::fs::metadata(&dot_git).ok()?;
    if meta.is_dir() {
        return Some(GitDirs { git_dir: dot_git.clone(), common_dir: dot_git });
    }
    // Linked worktree or submodule: ".git" is a file pointing at the real dir.
    let text = read_text(&dot_git, READ_MAX);
    let pointer = js_re!(r"(?mR)^gitdir:\s*(.+)$").captures(&text)?.get(1).map(|m| js::trim(m.as_str()).to_string())?;
    if pointer.is_empty() {
        return None;
    }
    let git_dir = if is_absolute(&pointer) { pointer } else { resolve(&[root, &pointer]) };
    let common = js::trim(&read_text(&join(&[&git_dir, "commondir"]), READ_MAX)).to_string();
    let common_dir = if common.is_empty() { git_dir.clone() } else { resolve(&[&git_dir, &common]) };
    Some(GitDirs { git_dir, common_dir })
}

/// Branch from HEAD without spawning git; detached HEAD reads as its short sha.
pub fn read_branch(dirs: &GitDirs) -> Option<String> {
    let text = read_text(&join(&[&dirs.git_dir, "HEAD"]), READ_MAX);
    let head = js::trim(&text);
    if let Some(m) = js_re!(r"^ref:\s*refs\/heads\/(.+)$").captures(head) {
        return Some(m[1].to_string());
    }
    js_re!("^[0-9a-f]{7,}$").is_match(head).then(|| head[..7].to_string())
}

/// origin's URL (else the first remote), with any embedded credentials removed.
pub fn read_remote(dirs: &GitDirs) -> Option<String> {
    let config = read_text(&join(&[&dirs.common_dir, "config"]), READ_MAX);
    let remotes: Vec<(String, Option<String>)> = js_re!(r#"\[remote "([^"]+)"\]([^\[]*)"#)
        .captures_iter(&config)
        .map(|m| {
            let url = js_re!(r"(?mR)^\s*url\s*=\s*(.+)$").captures(&m[2]).map(|u| u[1].to_string());
            (m[1].to_string(), url)
        })
        .collect();
    let pick = remotes.iter().find(|(name, _)| name == "origin").or(remotes.first())?;
    pick.1.as_deref().filter(|u| !u.is_empty()).map(clean_remote)
}

pub fn recent_commits(root: &str, timeout: Duration) -> Vec<CommitRef> {
    let n = format!("-n{}", budget::COMMITS);
    let Some(out) = run(&["git", "log", &n, "--no-merges", "--format=%h%x1f%s%x1f%cI"], root, timeout) else {
        return Vec::new();
    };
    out.split('\n')
        .filter(|l| !l.is_empty())
        .map(|line| {
            let mut fields = line.split('\x1f');
            let mut next = || fields.next().unwrap_or("").to_string();
            let (sha, subject, date) = (next(), next(), next());
            CommitRef { sha, subject: one_line(&subject, budget::COMMIT_SUBJECT), date }
        })
        .collect()
}

/// `-z` gives raw paths separated by NUL. A rename or copy entry ("R  new") is followed by its old path as a
/// field of its own, which is skipped.
pub fn dirty_files(root: &str, timeout: Duration) -> Vec<String> {
    let Some(out) = run(&["git", "status", "--porcelain=v1", "-z", "--untracked-files=normal"], root, timeout) else {
        return Vec::new();
    };
    let fields: Vec<&str> = out.split('\0').collect();
    let mut files = Vec::new();
    let mut i = 0;
    while i < fields.len() && files.len() < budget::DIRTY {
        let entry = fields[i];
        if js::len16(entry) > 3 {
            files.push(js::slice16(entry, 3, usize::MAX).to_string());
            if js_re!("^(?:[RC]|.[RC])").is_match(entry) {
                i += 1;
            }
        }
        i += 1;
    }
    files
}

/// Directories never worth showing a model.
const SKIP_DIRS: [&str; 25] = [
    ".git",
    "node_modules",
    "dist",
    "build",
    ".build",
    "target",
    ".next",
    ".nuxt",
    ".svelte-kit",
    ".turbo",
    ".cache",
    "coverage",
    "__pycache__",
    ".venv",
    "venv",
    ".godot",
    "Library",
    "Temp",
    "Obj",
    "DerivedData",
    ".swiftpm",
    ".idea",
    ".vscode",
    ".wrangler",
    ".DS_Store",
];

fn skipped(name: &str) -> bool {
    SKIP_DIRS.contains(&name)
}

/// Top-level tree with file counts per directory: "src/ (42 files)", "package.json".
/// Counts come from `git ls-files` when available (respects .gitignore), else a capped walk.
pub fn trimmed_tree(root: &str, entries: &[String], timeout: Duration) -> Vec<String> {
    let tracked = run(&["git", "ls-files", "-z"], root, timeout).filter(|t| !t.is_empty());
    let mut counts: HashMap<&str, usize> = HashMap::new();
    let mut tracked_top: HashSet<&str> = HashSet::new();
    if let Some(tracked) = &tracked {
        for file in tracked.split('\0').filter(|f| !f.is_empty()) {
            match file.find('/') {
                None => {
                    tracked_top.insert(file);
                }
                Some(slash) => {
                    tracked_top.insert(&file[..slash]);
                    *counts.entry(&file[..slash]).or_default() += 1;
                }
            }
        }
    }
    let mut sorted: Vec<&String> = entries.iter().collect();
    sorted.sort_by(|a, b| js::locale_compare(a, b));
    let mut dirs = Vec::new();
    let mut files = Vec::new();
    for name in sorted {
        if skipped(name) {
            continue;
        }
        if tracked.is_some() && !tracked_top.contains(name.as_str()) {
            continue;
        }
        if tracked.is_none() && name.starts_with('.') && name != ".cursor" && name != ".claude" {
            continue;
        }
        let is_directory =
            if tracked.is_some() { counts.contains_key(name.as_str()) } else { is_dir(&join(&[root, name])) };
        if is_directory {
            let count = counts.get(name.as_str()).copied().unwrap_or_else(|| count_files(&join(&[root, name]), 2000));
            let shown = if count >= 2000 { "2000+".to_string() } else { count.to_string() };
            dirs.push(format!("{name}/ ({shown} file{})", if count == 1 { "" } else { "s" }));
        } else {
            files.push(name.clone());
        }
    }
    dirs.extend(files);
    dirs.truncate(budget::TREE_ENTRIES);
    dirs
}

fn count_files(dir: &str, cap: usize) -> usize {
    let mut count = 0;
    let mut queue = vec![dir.to_string()];
    while count < cap {
        let Some(current) = queue.pop() else { break };
        let Ok(items) = std::fs::read_dir(&current) else { continue };
        for item in items.flatten() {
            let name = item.file_name().to_string_lossy().into_owned();
            if skipped(&name) {
                continue;
            }
            if item.file_type().is_ok_and(|t| t.is_dir()) {
                queue.push(join(&[&current, &name]));
            } else {
                count += 1;
            }
        }
    }
    count
}

/// The README's opening, without badges, images or HTML.
pub fn readme_excerpt(root: &str, entries: &[String]) -> Option<String> {
    let name = entries.iter().find(|e| js_re!(r"(?i)^readme(\.(md|markdown|txt|rst))?$").is_match(e))?;
    let mut text = read_text(&join(&[root, name]), 40_000);
    text = js_re!(r"<!--[\s\S]*?-->").replace_all(&text, "").into_owned();
    text = js_re!(r"<[^>]+>").replace_all(&text, "").into_owned();
    text = js_re!(r"\[!\[[^\]]*\]\([^)]*\)\]\([^)]*\)").replace_all(&text, "").into_owned(); // linked badges first
    text = js_re!(r"!\[[^\]]*\]\([^)]*\)").replace_all(&text, "").into_owned();
    text = js_re!(r"\n{3,}").replace_all(&text, "\n\n").into_owned();
    let text = js::trim(&text);
    (!text.is_empty()).then(|| clip(text, budget::README))
}

/// Agent instruction files the user's agent already reads, keyed by path relative to the root.
/// Claude Code: CLAUDE.md, .claude/CLAUDE.md, CLAUDE.local.md. Codex: AGENTS.md. Gemini CLI: GEMINI.md.
/// Cursor: .cursor/rules/*.mdc and legacy .cursorrules.
pub fn agent_instructions(root: &str, entries: &[String]) -> IndexMap<String, String> {
    let has = |name: &str| entries.iter().any(|e| e == name);
    let mut candidates: Vec<String> = ["CLAUDE.md", "AGENTS.md", "GEMINI.md", "CLAUDE.local.md", ".cursorrules"]
        .iter()
        .filter(|f| has(f))
        .map(|f| f.to_string())
        .collect();
    if has(".claude") && list_dir(&join(&[root, ".claude"])).iter().any(|f| f == "CLAUDE.md") {
        candidates.push(".claude/CLAUDE.md".into());
    }
    if has(".cursor") {
        let mut rules: Vec<String> = list_dir(&join(&[root, ".cursor", "rules"]))
            .into_iter()
            .filter(|f| f.ends_with(".mdc") || f.ends_with(".md"))
            .collect();
        rules.sort();
        candidates.extend(rules.iter().map(|f| format!(".cursor/rules/{f}")));
    }
    let mut out = IndexMap::new();
    let mut total = 0;
    for path in candidates {
        if total >= budget::INSTRUCTIONS_TOTAL {
            break;
        }
        let text = read_text(&join(&[root, &path]), 50_000);
        let text = js::trim(&text);
        if text.is_empty() {
            continue;
        }
        let clipped = clip(text, budget::INSTRUCTION_FILE.min(budget::INSTRUCTIONS_TOTAL - total));
        total += js::len16(&clipped);
        out.insert(path, clipped);
    }
    out
}

pub fn repo_name(root: &str, remote: Option<&str>) -> String {
    remote
        .and_then(|r| js_re!(r"([^/:]+?)(?:\.git)?\/?$").captures(r))
        .map(|m| m[1].to_string())
        .unwrap_or_else(|| basename(root))
}
