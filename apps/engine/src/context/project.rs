//! Which project the user is talking about when there is no terminal cwd: an editor's window title matched
//! to the workspaces it has open, or a browser tab's address and title (plus, at compile time, the ramble)
//! matched to the projects the user worked in recently. Never a silent guess: below the threshold the pack
//! carries no repo and says why, with the best guesses for the user to pick from.

use super::fs::{basename, is_dir, join, list_dir, read_text};
use super::github::repo_id;
use super::index::tracked_files;
use super::repo::{find_root, git_dirs, read_remote, repo_name};
use super::symbols::path_index;
use super::tokens::{Query, ident_stems, squash};
use crate::contracts::{PageRef as Page, ProjectAlt, ProjectPick, ProjectSource};
use std::collections::HashMap;
use std::sync::{Arc, LazyLock, Mutex};
use std::time::{Duration, Instant, UNIX_EPOCH};

/// At or above this, the pack uses the project.
pub const THRESHOLD: f64 = 0.6;
const CANDIDATES_TTL: Duration = Duration::from_secs(5 * 60);
const MAX_CANDIDATES: usize = 400;
/// Folders people keep code in, scanned a few levels deep for git repos.
const CODE_DIRS: [&str; 16] = [
    "code",
    "Code",
    "src",
    "dev",
    "Developer",
    "Projects",
    "projects",
    "work",
    "repos",
    "git",
    "github",
    "GitHub",
    "Documents/GitHub",
    "Documents/Code",
    "Documents/Projects",
    "Sites",
];
const SCAN_DIRS_MAX: usize = 4000;
/// VS Code and its forks keep their workspace lists in the same layout.
const VSCODE_APPS: [&str; 5] = ["Code", "Cursor", "Windsurf", "Code - Insiders", "VSCodium"];
/// Name parts too common to identify a project by.
const GENERIC: &str = "app apps api web site www server client core lib main src code project projects test demo new my \
the ui mobile ios android mac backend frontend service services sdk cli docs repo monorepo";

#[derive(Clone, Debug, PartialEq)]
pub struct Candidate {
    pub root: String,
    pub name: String,
    pub github: Option<String>,
    /// Last activity we can see (session, editor, git), ms since the epoch.
    pub active_ms: f64,
    /// Where we learned of it: "claude", "codex", "editor", "folder".
    pub sources: Vec<&'static str>,
}

fn mtime_ms(path: &str) -> f64 {
    std::fs::metadata(path)
        .ok()
        .and_then(|m| m.modified().ok())
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map_or(0.0, |d| d.as_secs_f64() * 1000.0)
}

/// Last time git wrote anything for this repo: checkout, commit, fetch, staging.
fn git_activity_ms(root: &str) -> f64 {
    let Some(dirs) = git_dirs(root) else { return mtime_ms(root) };
    ["HEAD", "index", "FETCH_HEAD", "logs/HEAD", "ORIG_HEAD"]
        .iter()
        .map(|f| mtime_ms(&join(&[&dirs.git_dir, f])))
        .fold(0.0, f64::max)
}

fn percent_decode(s: &str) -> String {
    let bytes = s.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%'
            && i + 2 < bytes.len()
            && let Ok(b) = u8::from_str_radix(&s[i + 1..i + 3], 16)
        {
            out.push(b);
            i += 3;
            continue;
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn file_uri_path(uri: &str) -> Option<String> {
    let rest = uri.strip_prefix("file://")?;
    let path = percent_decode(rest);
    path.starts_with('/').then(|| path.trim_end_matches('/').to_string())
}

/// Application Support on macOS, ~/.config elsewhere.
fn app_support(home: &str) -> Vec<String> {
    vec![join(&[home, "Library", "Application Support"]), join(&[home, ".config"])]
}

/// Folders a VS Code–style editor has open or opened recently, most recent first, each with a time.
pub fn vscode_workspaces(home: &str) -> Vec<(String, f64)> {
    let mut out: Vec<(String, f64)> = Vec::new();
    for base in app_support(home) {
        for app in VSCODE_APPS {
            let storage = join(&[&base, app, "User", "globalStorage", "storage.json"]);
            let at = mtime_ms(&storage);
            if let Ok(json) = serde_json::from_str::<serde_json::Value>(&read_text(&storage, 4_000_000)) {
                let last = json.pointer("/windowsState/lastActiveWindow/folder").and_then(|v| v.as_str());
                if let Some(p) = last.and_then(file_uri_path) {
                    out.push((p, at));
                }
                let mut uris = Vec::new();
                collect_file_uris(&json, &mut uris);
                for (i, p) in uris.iter().filter_map(|u| file_uri_path(u)).enumerate() {
                    out.push((p, at - 60_000.0 * (i as f64 + 1.0)));
                }
            }
            // The recently-opened list is one value in a SQLite file that can hold hundreds of MB of chats:
            // read only that value.
            let db = join(&[&base, app, "User", "globalStorage", "state.vscdb"]);
            let limits = super::sqlite::Limits {
                deadline: std::time::Instant::now() + std::time::Duration::from_millis(60),
                max_value: 4_000_000,
            };
            if let Some(bytes) = super::sqlite::lookup(&db, "ItemTable", "history.recentlyOpenedPathsList", &limits) {
                let at = mtime_ms(&db);
                let text = String::from_utf8_lossy(&bytes);
                let re = crate::js_re!(r#""folderUri":"(file:\/\/\/[^"]+)""#);
                for (i, c) in re.captures_iter(&text).take(50).enumerate() {
                    if let Some(p) = file_uri_path(&c[1]) {
                        out.push((p, at - 3_600_000.0 * (i as f64 + 1.0)));
                    }
                }
            }
        }
    }
    out
}

fn collect_file_uris(v: &serde_json::Value, out: &mut Vec<String>) {
    match v {
        serde_json::Value::String(s) if s.starts_with("file:///") => out.push(s.clone()),
        serde_json::Value::Array(a) => a.iter().for_each(|x| collect_file_uris(x, out)),
        serde_json::Value::Object(o) => {
            for (k, x) in o {
                if k.starts_with("file:///") {
                    out.push(k.clone());
                }
                collect_file_uris(x, out);
            }
        }
        _ => {}
    }
}

/// JetBrains IDEs' (and Android Studio's) recent projects, with their open timestamps.
pub fn jetbrains_projects(home: &str) -> Vec<(String, f64)> {
    let mut out = Vec::new();
    for base in app_support(home) {
        for vendor in ["JetBrains", "Google"] {
            for product in list_dir(&join(&[&base, vendor])) {
                let xml = read_text(&join(&[&base, vendor, &product, "options", "recentProjects.xml"]), 2_000_000);
                let re = crate::js_re!(r#"<entry key="([^"]+)">([\s\S]*?)</entry>"#);
                for c in re.captures_iter(&xml) {
                    let path = c[1].replace("$USER_HOME$", home);
                    let at = crate::js_re!(r#"projectOpenTimestamp" value="(\d+)""#)
                        .captures(&c[2])
                        .and_then(|t| t[1].parse::<f64>().ok())
                        .unwrap_or(0.0);
                    out.push((path, at));
                }
            }
        }
    }
    out
}

/// Repos Claude Code ran in, from each project folder's newest transcript (its lines carry the cwd).
fn claude_projects(claude_dir: &str) -> Vec<(String, f64)> {
    let projects = join(&[claude_dir, "projects"]);
    let mut dirs: Vec<(String, f64)> = list_dir(&projects)
        .into_iter()
        .filter_map(|d| {
            let dir = join(&[&projects, &d]);
            let newest = list_dir(&dir)
                .into_iter()
                .filter(|f| f.ends_with(".jsonl"))
                .map(|f| (join(&[&dir, &f]), mtime_ms(&join(&[&dir, &f]))))
                .max_by(|a, b| a.1.total_cmp(&b.1))?;
            Some(newest)
        })
        .collect();
    dirs.sort_by(|a, b| b.1.total_cmp(&a.1));
    dirs.truncate(100);
    dirs.into_iter().filter_map(|(file, at)| Some((transcript_cwd(&file)?, at))).collect()
}

fn transcript_cwd(file: &str) -> Option<String> {
    let head = read_text(file, 64 * 1024);
    let c = crate::js_re!(r#""cwd"\s*:\s*"((?:[^"\\]|\\.)+)""#).captures(&head)?;
    serde_json::from_str::<String>(&format!("\"{}\"", &c[1])).ok()
}

/// Repos Codex ran in, from the newest rollouts' session_meta.
fn codex_projects(codex_dir: &str) -> Vec<(String, f64)> {
    let sessions = join(&[codex_dir, "sessions"]);
    let desc = |dir: &str| {
        let mut v: Vec<String> = list_dir(dir).into_iter().filter(|n| n.bytes().all(|b| b.is_ascii_digit())).collect();
        v.sort();
        v.reverse();
        v
    };
    let mut out = Vec::new();
    'walk: for y in desc(&sessions) {
        for m in desc(&join(&[&sessions, &y])) {
            for d in desc(&join(&[&sessions, &y, &m])) {
                let day = join(&[&sessions, &y, &m, &d]);
                for f in list_dir(&day).into_iter().filter(|f| f.ends_with(".jsonl")) {
                    let path = join(&[&day, &f]);
                    if let Some(cwd) = transcript_cwd(&path) {
                        out.push((cwd, mtime_ms(&path)));
                    }
                    if out.len() >= 60 {
                        break 'walk;
                    }
                }
            }
        }
    }
    out
}

/// Git repos under the usual code folders, a few levels deep.
fn folder_repos(home: &str) -> Vec<String> {
    let mut out = Vec::new();
    let mut queue: std::collections::VecDeque<(String, u32)> =
        CODE_DIRS.iter().map(|d| (join(&[home, d]), 0)).filter(|(d, _)| is_dir(d)).collect();
    let mut visited = 0;
    while let Some((dir, depth)) = queue.pop_front() {
        visited += 1;
        if visited > SCAN_DIRS_MAX {
            break;
        }
        let entries = list_dir(&dir);
        if entries.iter().any(|e| e == ".git") {
            out.push(dir);
            continue;
        }
        if depth >= 3 {
            continue;
        }
        for e in entries {
            if e.starts_with('.') || matches!(e.as_str(), "node_modules" | "Library" | "target" | "build" | "dist") {
                continue;
            }
            let child = join(&[&dir, &e]);
            if is_dir(&child) {
                queue.push_back((child, depth + 1));
            }
        }
    }
    out
}

struct CachedCandidates {
    at: Instant,
    list: Arc<Vec<Candidate>>,
}

static CANDIDATES: LazyLock<Mutex<HashMap<String, CachedCandidates>>> = LazyLock::new(|| Mutex::new(HashMap::new()));

/// Every project we can see the user working in, most recently active first. Cached for a few minutes.
pub fn candidates(home: &str, env: &HashMap<String, String>) -> Arc<Vec<Candidate>> {
    if let Some(c) = CANDIDATES.lock().unwrap_or_else(|e| e.into_inner()).get(home)
        && c.at.elapsed() < CANDIDATES_TTL
    {
        return c.list.clone();
    }
    let claude_dir = env.get("CLAUDE_CONFIG_DIR").cloned().unwrap_or_else(|| join(&[home, ".claude"]));
    let codex_dir = env.get("CODEX_HOME").cloned().unwrap_or_else(|| join(&[home, ".codex"]));
    let mut seen: Vec<(String, f64, &'static str)> = Vec::new();
    seen.extend(claude_projects(&claude_dir).into_iter().map(|(p, t)| (p, t, "claude")));
    seen.extend(codex_projects(&codex_dir).into_iter().map(|(p, t)| (p, t, "codex")));
    seen.extend(vscode_workspaces(home).into_iter().map(|(p, t)| (p, t, "editor")));
    seen.extend(jetbrains_projects(home).into_iter().map(|(p, t)| (p, t, "editor")));
    seen.extend(folder_repos(home).into_iter().map(|p| (p, 0.0, "folder")));
    let mut by_root: HashMap<String, Candidate> = HashMap::new();
    for (path, at, source) in seen {
        if !is_dir(&path) {
            continue;
        }
        let Some(root) = find_root(&path, home) else { continue };
        let c = by_root.entry(root.clone()).or_insert_with(|| {
            let remote = git_dirs(&root).and_then(|d| read_remote(&d));
            Candidate {
                name: repo_name(&root, remote.as_deref()),
                github: remote.as_deref().and_then(repo_id),
                active_ms: git_activity_ms(&root),
                root,
                sources: Vec::new(),
            }
        });
        c.active_ms = c.active_ms.max(at);
        if !c.sources.contains(&source) {
            c.sources.push(source);
        }
    }
    let mut list: Vec<Candidate> = by_root.into_values().collect();
    list.sort_by(|a, b| b.active_ms.total_cmp(&a.active_ms).then_with(|| a.root.cmp(&b.root)));
    list.truncate(MAX_CANDIDATES);
    let list = Arc::new(list);
    CANDIDATES
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .insert(home.to_string(), CachedCandidates { at: Instant::now(), list: list.clone() });
    list
}

// ── Editors ──────────────────────────────────────────────────────────────────

const EDITOR_NAMES: [&str; 22] = [
    "visual studio code",
    "code",
    "code - insiders",
    "cursor",
    "windsurf",
    "vscodium",
    "zed",
    "zed preview",
    "xcode",
    "intellij idea",
    "webstorm",
    "pycharm",
    "goland",
    "rustrover",
    "clion",
    "phpstorm",
    "rider",
    "rubymine",
    "android studio",
    "fleet",
    "sublime text",
    "nova",
];

/// What an editor's window title says: folder names it might be showing, a path when the title carries one
/// (JetBrains' "name [~/code/name]"), and the open file.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct EditorTitle {
    pub folders: Vec<String>,
    pub path: Option<String>,
    pub file: Option<String>,
}

pub fn parse_editor_title(title: &str, home: &str) -> EditorTitle {
    let invisible = ['\u{200B}', '\u{200E}', '\u{200F}', '\u{FEFF}'];
    let mut t: String = title.chars().filter(|c| !invisible.contains(c)).collect();
    t = t.trim_start_matches(['●', '•', '*', ' ']).to_string();
    for noise in ["[Extension Development Host]", "(Workspace)", "[Administrator]", "(Untracked)"] {
        t = t.replace(noise, "");
    }
    t = crate::js_re!(r"\[(?:SSH|WSL|Dev Container|Codespaces)[^\]]*\]").replace_all(&t, "").into_owned();
    let mut out = EditorTitle::default();
    if let Some(c) = crate::js_re!(r"\[(~?\/[^\]]+)\]").captures(&t) {
        let p = c[1].trim();
        out.path = Some(if let Some(rest) = p.strip_prefix('~') { format!("{home}{rest}") } else { p.to_string() });
    }
    t = crate::js_re!(r"\[[^\]]*\]").replace_all(&t, "").into_owned();
    for sep in [" — ", " – ", " - ", " | ", " ‹ ", " › "] {
        t = t.replace(sep, "\u{1F}");
    }
    for part in t.split('\u{1F}').map(str::trim).filter(|p| !p.is_empty()) {
        if EDITOR_NAMES.contains(&part.to_lowercase().as_str()) {
            continue;
        }
        let last = part.rsplit('/').next().unwrap_or(part);
        let has_ext = last.rsplit_once('.').is_some_and(|(n, e)| !n.is_empty() && (1..=10).contains(&e.len()));
        if has_ext
            && !last.ends_with(".xcodeproj")
            && !last.ends_with(".xcworkspace")
            && !last.ends_with(".code-workspace")
        {
            if out.file.is_none() {
                out.file = Some(part.to_string());
            }
        } else {
            let name = last
                .trim_end_matches(".xcodeproj")
                .trim_end_matches(".xcworkspace")
                .trim_end_matches(".code-workspace");
            if !name.is_empty() && !out.folders.iter().any(|f| f == name) {
                out.folders.push(name.to_string());
            }
        }
    }
    out
}

fn pick(c: &Candidate, source: ProjectSource, confidence: f64, reason: String) -> ProjectPick {
    let confidence = (confidence.clamp(0.0, 1.0) * 100.0).round() / 100.0;
    ProjectPick {
        name: c.name.clone(),
        root: Some(c.root.clone()),
        github: c.github.clone(),
        source,
        confidence,
        used: confidence >= THRESHOLD,
        reason,
        alternatives: Vec::new(),
    }
}

/// The project an editor window shows.
pub fn from_editor(title: &str, home: &str, list: &[Candidate]) -> Option<ProjectPick> {
    let parsed = parse_editor_title(title, home);
    if let Some(path) = parsed.path.as_deref().filter(|p| is_dir(p))
        && let Some(root) = find_root(path, home)
    {
        let c = list.iter().find(|c| c.root == root).cloned().unwrap_or_else(|| candidate_at(&root));
        return Some(pick(&c, ProjectSource::Editor, 1.0, "window title has its path".into()));
    }
    let mut best: Option<(f64, &Candidate, String)> = None;
    for folder in &parsed.folders {
        let wanted = folder.to_lowercase();
        for c in list {
            let base = basename(&c.root).to_lowercase();
            if base != wanted && c.name.to_lowercase() != wanted {
                continue;
            }
            let mut score = if c.sources.contains(&"editor") { 0.95 } else { 0.85 };
            // The open file exists in this project: settles two same-named folders.
            if let Some(file) = &parsed.file
                && std::fs::metadata(join(&[&c.root, file])).is_ok()
            {
                score += 0.04;
            }
            if best.as_ref().is_none_or(|b| score > b.0 || (score == b.0 && c.active_ms > b.1.active_ms)) {
                best = Some((score, c, format!("window title names {folder}")));
            }
        }
    }
    let (score, c, reason) = best?;
    let twins =
        list.iter().filter(|o| o.root != c.root && basename(&o.root).eq_ignore_ascii_case(&basename(&c.root))).count();
    Some(pick(c, ProjectSource::Editor, if twins > 0 && score < 0.99 { score - 0.2 } else { score }, reason))
}

fn candidate_at(root: &str) -> Candidate {
    let remote = git_dirs(root).and_then(|d| read_remote(&d));
    Candidate {
        name: repo_name(root, remote.as_deref()),
        github: remote.as_deref().and_then(repo_id),
        active_ms: git_activity_ms(root),
        root: root.to_string(),
        sources: Vec::new(),
    }
}

// ── Browsers ─────────────────────────────────────────────────────────────────

/// "owner/repo" a tab names: a github.com page, or an agent site that puts the repo in its path or title
/// (Devin, Codex cloud, Claude Code on the web, Jules, Cursor's background agents).
pub fn page_repo(page: &Page) -> Option<String> {
    // What the page shows beside its composer: the one place an agent session names its repo.
    if let Some(shown) = page.repo.as_deref().and_then(owner_repo) {
        return Some(shown);
    }
    if let Some(url) = &page.url
        && let Some(c) =
            crate::js_re!(r"(?i)^https?:\/\/(?:www\.)?github\.com\/([A-Za-z0-9_.-]+)\/([A-Za-z0-9_.-]+)").captures(url)
    {
        let owner = &c[1];
        if !matches!(
            owner.to_lowercase().as_str(),
            "orgs" | "settings" | "marketplace" | "features" | "topics" | "search" | "notifications" | "login"
        ) {
            return Some(format!("{owner}/{}", c[2].trim_end_matches(".git")));
        }
    }
    let title = page.title.as_deref().unwrap_or("");
    crate::js_re!(r"(?:^|[\s(\[:·|])([A-Za-z0-9_.-]{1,39})\/([A-Za-z0-9_.-]{1,100})(?:$|[\s)\]:·|,])")
        .captures(title)
        .filter(|c| !c[1].contains('.') || c[1].contains('-'))
        .map(|c| format!("{}/{}", &c[1], c[2].trim_end_matches('.')))
}

/// "owner/repo" from a label the page shows ("acme/shop", "acme/shop · main"), or None for anything else.
pub fn owner_repo(label: &str) -> Option<String> {
    crate::js_re!(r"^\s*([A-Za-z0-9](?:[A-Za-z0-9-]{0,38}))\/([A-Za-z0-9_.-]{1,100})(?:\s|$)")
        .captures(label)
        .filter(|c| c[2].chars().any(|ch| ch.is_ascii_alphabetic()) && c[1].chars().any(|ch| ch.is_ascii_alphabetic()))
        .map(|c| format!("{}/{}", &c[1], c[2].trim_end_matches('.').trim_end_matches(".git")))
}

/// One line for the daemon's log: which project a browser request resolved to and why. The page is its host
/// and path only (no query or fragment); nothing the user said is in it.
pub fn describe_pick(page: &Page, pick: Option<&ProjectPick>) -> String {
    let url = page.url.as_deref().unwrap_or("");
    let bare = url.split(['?', '#']).next().unwrap_or("");
    let bare = bare.split_once("://").map_or(bare, |(_, rest)| rest);
    let shown = page.repo.as_deref().and_then(owner_repo).unwrap_or_else(|| "-".into());
    match pick {
        Some(p) => format!(
            "browser page {bare} (shows {shown}) → {} [{}] confidence {:.2}{}: {}",
            p.name,
            p.root.as_deref().unwrap_or("no local clone"),
            p.confidence,
            if p.used { "" } else { ", not used" },
            p.reason
        ),
        None => format!("browser page {bare} (shows {shown}) → no project"),
    }
}

/// The tab title without the site's and browser's names ("Fix auth - Claude - Google Chrome" → "Fix auth").
pub fn clean_title(title: &str) -> String {
    let mut parts: Vec<&str> = title.split([' ', '\u{2014}', '\u{2013}', '|']).collect();
    parts.retain(|p| !p.is_empty());
    const SITES: &str = "claude chatgpt gemini google chrome safari arc brave edge firefox devin deepseek qwen codex \
                         cursor jules perplexity mistral le chat grok copilot microsoft studio ai v0 bolt lovable replit";
    let words: Vec<&str> = parts
        .into_iter()
        .filter(|p| !SITES.split_whitespace().any(|s| p.eq_ignore_ascii_case(s)) && *p != "-")
        .collect();
    words.join(" ")
}

/// Name evidence for one candidate: 0 (none) to ~0.9, and why.
fn name_evidence(c: &Candidate, title: &str, ramble: &str) -> (f64, String) {
    let name = c.name.to_lowercase();
    let squashed = squash(&c.name);
    let words: Vec<String> =
        ident_stems(&c.name).into_iter().filter(|w| !GENERIC.split_whitespace().any(|g| g == w)).collect();
    let contains_name = |text: &str| -> bool {
        let lower = text.to_lowercase();
        let boundary = crate::js_re!(r"[^a-z0-9]");
        let tokens: Vec<&str> = boundary.split(&lower).filter(|t| !t.is_empty()).collect();
        if !name.contains(|ch: char| !ch.is_alphanumeric()) {
            return tokens.contains(&name.as_str());
        }
        // A multi-word name ("sotto-app") said with spaces, hyphens or run together.
        squashed.len() >= 5 && (squash(text).contains(&squashed) && words.iter().all(|w| lower.contains(w.as_str())))
    };
    if !name.is_empty() && GENERIC.split_whitespace().all(|g| g != name) {
        if contains_name(title) {
            return (0.85, format!("tab title names {}", c.name));
        }
        if contains_name(ramble) {
            return (0.8, format!("you said {}", c.name));
        }
    }
    if words.len() >= 2 {
        let text = format!("{title} {ramble}").to_lowercase();
        let hit = words.iter().filter(|w| text.contains(w.as_str())).count();
        if hit > 0 {
            return (0.55 * hit as f64 / words.len() as f64, format!("partly matches {}", c.name));
        }
    }
    (0.0, String::new())
}

fn recency(c: &Candidate, now_ms: f64) -> f64 {
    let hours = ((now_ms - c.active_ms) / 3_600_000.0).max(0.0);
    (-hours / 48.0).exp()
}

fn ago(c: &Candidate, now_ms: f64) -> String {
    let mins = ((now_ms - c.active_ms) / 60_000.0).max(0.0);
    if mins < 90.0 {
        format!("{} min ago", mins.round() as i64)
    } else if mins < 48.0 * 60.0 {
        format!("{} h ago", (mins / 60.0).round() as i64)
    } else {
        format!("{} days ago", (mins / 1440.0).round() as i64)
    }
}

/// Of the most recent projects, those holding a file or definition the ramble names outright.
fn holds_named(list: &[Candidate], q: &Query) -> Vec<usize> {
    if q.idents.is_empty() && q.joins.is_empty() && q.files.is_empty() {
        return Vec::new();
    }
    let mut hits = Vec::new();
    for (i, c) in list.iter().enumerate().take(8) {
        let Some(dirs) = git_dirs(&c.root) else { continue };
        let tracked = tracked_files(&c.root, &dirs, Duration::from_millis(60));
        if tracked.entries.len() > 60_000 {
            continue;
        }
        let ix = path_index(&tracked.entries);
        let named = q.idents.iter().chain(&q.joins).any(|k| k.len() >= 6 && ix.base_squash.contains_key(k))
            || q.files.iter().any(|f| ix.files.iter().any(|e| basename(&e.path).eq_ignore_ascii_case(f)));
        if named {
            hits.push(i);
        }
    }
    hits
}

/// The project a browser tab is about, from its address and title and (once known) the ramble.
pub fn from_browser(
    page: &Page,
    ramble: Option<&str>,
    q: Option<&Query>,
    list: &[Candidate],
    now_ms: f64,
) -> Option<ProjectPick> {
    let repo = page_repo(page);
    let title = clean_title(page.title.as_deref().unwrap_or(""));
    let ramble = ramble.unwrap_or("");
    let mut scored: Vec<(f64, String, usize)> = Vec::new();
    for (i, c) in list.iter().enumerate() {
        let r = recency(c, now_ms);
        let (evidence, reason) = match (&repo, &c.github) {
            (Some(want), Some(have)) if want.eq_ignore_ascii_case(have) => {
                let shown = page.repo.as_deref().and_then(owner_repo).is_some();
                (0.97, if shown { format!("page shows {want}") } else { format!("tab is {want}") })
            }
            _ => name_evidence(c, &title, ramble),
        };
        let score = if evidence > 0.0 { (evidence + 0.1 * r).min(0.99) } else { 0.35 * r };
        let reason = if evidence > 0.0 { reason } else { format!("most recent project ({})", ago(c, now_ms)) };
        scored.push((score, reason, i));
    }
    // Only one recent project has the file or definition the ramble names.
    if let Some(q) = q
        && let [i] = holds_named(list, q)[..]
        && let Some(s) = scored.iter_mut().find(|s| s.2 == i)
        && s.0 < 0.75
    {
        s.0 = 0.75;
        s.1 = format!("{} has the file you named", list[i].name);
    }
    scored.sort_by(|a, b| b.0.total_cmp(&a.0).then(a.2.cmp(&b.2)));
    if scored.is_empty() {
        // A repo the tab names with no clone here: GitHub only.
        let repo = repo?;
        return Some(ProjectPick {
            name: repo.rsplit('/').next().unwrap_or(&repo).to_string(),
            root: None,
            github: Some(repo.clone()),
            source: ProjectSource::Browser,
            confidence: 0.9,
            used: true,
            reason: format!("tab is {repo}; no local clone"),
            alternatives: Vec::new(),
        });
    }
    let (mut score, reason, i) = scored[0].clone();
    // Two projects with the same evidence: not sure which.
    if let Some(second) = scored.get(1)
        && score >= THRESHOLD
        && second.0 >= score - 0.05
    {
        score -= 0.25;
    }
    if let Some(repo) = repo.filter(|r| list[i].github.as_ref().is_none_or(|g| !g.eq_ignore_ascii_case(r)))
        && score < 0.9
    {
        return Some(ProjectPick {
            name: repo.rsplit('/').next().unwrap_or(&repo).to_string(),
            root: None,
            github: Some(repo.clone()),
            source: ProjectSource::Browser,
            confidence: 0.9,
            used: true,
            reason: format!("tab is {repo}; no local clone"),
            alternatives: alternatives(&scored, list, 0),
        });
    }
    let mut p = pick(&list[i], ProjectSource::Browser, score, reason);
    p.alternatives = alternatives(&scored, list, 1);
    Some(p)
}

fn alternatives(scored: &[(f64, String, usize)], list: &[Candidate], skip: usize) -> Vec<ProjectAlt> {
    scored
        .iter()
        .skip(skip)
        .take(3)
        .map(|(s, _, i)| ProjectAlt {
            name: list[*i].name.clone(),
            root: list[*i].root.clone(),
            confidence: (s.clamp(0.0, 1.0) * 100.0).round() / 100.0,
        })
        .collect()
}

/// The project the user chose: a root path, or a name among the candidates.
pub fn from_user(choice: &str, home: &str, list: &[Candidate]) -> Option<ProjectPick> {
    let root = if choice.starts_with('/') {
        find_root(choice, home)?
    } else {
        list.iter()
            .find(|c| c.name.eq_ignore_ascii_case(choice) || basename(&c.root).eq_ignore_ascii_case(choice))?
            .root
            .clone()
    };
    let c = list.iter().find(|c| c.root == root).cloned().unwrap_or_else(|| candidate_at(&root));
    Some(pick(&c, ProjectSource::User, 1.0, "you chose it".into()))
}

/// For a cwd that is a project.
pub fn from_cwd(root: &str) -> ProjectPick {
    pick(&candidate_at(root), ProjectSource::Cwd, 1.0, "terminal's working directory".into())
}
