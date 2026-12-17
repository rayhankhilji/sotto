//! The latest Claude Code or Codex session for a repo, as recent turns.

use super::fs::{dirname, join, list_dir, relative, resolve};
use super::text::{budget, clip, one_line, redact};
use crate::contracts::{AgentKind, Role, SessionContext, SessionTurn};
use crate::{js, js_re};
use serde_json::Value;
use std::collections::HashMap;
use std::io::{Read, Seek, SeekFrom};
use std::time::UNIX_EPOCH;

/// A session older than this is not what the user is reacting to.
pub const SESSION_MAX_AGE_MS: f64 = 6.0 * 60.0 * 60.0 * 1000.0;
/// Only the end of a transcript matters; transcripts grow to many megabytes.
const TAIL_BYTES: u64 = 768 * 1024;

pub struct SessionOptions<'a> {
    pub root: &'a str,
    pub home: &'a str,
    /// Which agent the user is talking to, when the app knows. Restricts the search to it.
    pub agent: Option<AgentKind>,
    pub env: &'a HashMap<String, String>,
    pub now_ms: f64,
    /// Rich context: dig deeper for the last asks when the tail is all tool output, and keep the last few
    /// asks and the agent's latest summary however busy the session was.
    pub rich: bool,
}

#[derive(Clone, Debug)]
pub(super) struct Found {
    pub agent: AgentKind,
    pub path: String,
    pub mtime_ms: f64,
}

pub fn read_session(options: &SessionOptions) -> Option<SessionContext> {
    let agent = options.agent;
    let want_claude = matches!(agent, None | Some(AgentKind::ClaudeCode) | Some(AgentKind::Other));
    let want_codex = matches!(agent, None | Some(AgentKind::Codex) | Some(AgentKind::Other));
    let claude_dir = claude_dir(options.home, options.env);
    let codex_dir = codex_dir(options.home, options.env);
    let claude = want_claude.then(|| find_claude_session(options.root, &claude_dir)).flatten();
    let codex = want_codex.then(|| find_codex_session(options.root, &codex_dir)).flatten();
    let mut found: Vec<Found> =
        [claude, codex].into_iter().flatten().filter(|f| options.now_ms - f.mtime_ms < SESSION_MAX_AGE_MS).collect();
    found.sort_by(|a, b| b.mtime_ms.total_cmp(&a.mtime_ms));
    let latest = found.first()?;
    let parse = |bytes: u64| {
        let lines = tail_lines(&latest.path, bytes);
        match latest.agent {
            AgentKind::ClaudeCode => claude_turns(&lines, options.root),
            _ => codex_turns(&lines, options.root),
        }
    };
    let mut turns = parse(TAIL_BYTES);
    if options.rich && !turns.iter().any(|t| t.role == Role::User) {
        turns = parse(DEEP_TAIL_BYTES);
    }
    if turns.is_empty() {
        return None;
    }
    let recent_turns = if options.rich { fit_turns_rich(turns) } else { fit_turns(turns) };
    Some(SessionContext { agent: latest.agent, recent_turns })
}

/// Claude Code's config dir: the first of CLAUDE_CONFIG_DIR's comma-separated dirs, else ~/.claude.
pub(super) fn claude_dir(home: &str, env: &HashMap<String, String>) -> String {
    env.get("CLAUDE_CONFIG_DIR")
        .and_then(|dirs| dirs.split(',').map(str::trim).find(|d| !d.is_empty()))
        .map(String::from)
        .unwrap_or_else(|| join(&[home, ".claude"]))
}

/// Codex's home: CODEX_HOME, else ~/.codex.
pub(super) fn codex_dir(home: &str, env: &HashMap<String, String>) -> String {
    env.get("CODEX_HOME").filter(|d| !d.is_empty()).cloned().unwrap_or_else(|| join(&[home, ".codex"]))
}

/// How far back rich context reads when the usual tail holds no user turn (long tool output).
pub(super) const DEEP_TAIL_BYTES: u64 = 4 * 1024 * 1024;
/// Asks always kept, newest first, whatever the agent did since.
const KEPT_ASKS: usize = 3;

/// Like `fit_turns`, but the last few user asks and the agent's latest text are kept first, then the
/// budget fills with the most recent turns around them. Oldest first.
pub fn fit_turns_rich(turns: Vec<SessionTurn>) -> Vec<SessionTurn> {
    let merged = merge_tool_runs(turns);
    let mut keep: Vec<usize> = Vec::new();
    if let Some(i) = merged.iter().rposition(|t| t.role == Role::Assistant) {
        keep.push(i);
    }
    keep.extend(merged.iter().enumerate().rev().filter(|(_, t)| t.role == Role::User).take(KEPT_ASKS).map(|(i, _)| i));
    let clip_turn = |t: &SessionTurn, summary: bool| {
        let max = match t.role {
            Role::Tool => budget::TOOL_LINE * 2,
            Role::Assistant if summary => budget::TURN_TEXT * 2,
            _ => budget::TURN_TEXT,
        };
        SessionTurn { role: t.role, text: clip(&t.text, max) }
    };
    let mut chosen: Vec<(usize, SessionTurn)> = Vec::new();
    let mut total = 0;
    for &i in &keep {
        let t = clip_turn(&merged[i], chosen.is_empty());
        total += js::len16(&t.text);
        chosen.push((i, t));
    }
    for (i, turn) in merged.iter().enumerate().rev() {
        if chosen.len() >= budget::SESSION_TURNS {
            break;
        }
        if keep.contains(&i) {
            continue;
        }
        let t = clip_turn(turn, false);
        let len = js::len16(&t.text);
        if total + len > budget::SESSION_TOTAL {
            break;
        }
        total += len;
        chosen.push((i, t));
    }
    chosen.sort_by_key(|(i, _)| *i);
    chosen.into_iter().map(|(_, t)| t).collect()
}

// ── Claude Code ──────────────────────────────────────────────────────────────
// Transcripts live in ~/.claude/projects/<launch dir with every non-alphanumeric char as "-">/<session>.jsonl.
// Lines carry the cwd at that moment, which can drift from the launch dir, so a transcript under an ancestor
// dir counts only if its recent cwd is inside this repo.

pub fn encode_claude_project(path: &str) -> String {
    // The TypeScript replaced each UTF-16 unit, so a character outside the BMP becomes two dashes.
    path.chars().flat_map(|c| if c.is_ascii_alphanumeric() { vec![c] } else { vec!['-'; c.len_utf16()] }).collect()
}

pub(super) fn find_claude_session(root: &str, claude_dir: &str) -> Option<Found> {
    let projects = join(&[claude_dir, "projects"]);
    let mut candidates: Vec<(String, bool)> = Vec::new();
    let mut dir = root.to_string();
    loop {
        candidates.push((join(&[&projects, &encode_claude_project(&dir)]), dir == root));
        let parent = dirname(&dir);
        if dir == parent {
            break;
        }
        dir = parent;
    }
    // Sessions launched inside the repo count too. The encoding is lossy ("app/two" and the sibling repo
    // "app-two" share a name), so these must prove their cwd like ancestor dirs do.
    let prefix = encode_claude_project(&format!("{root}/"));
    for name in list_dir(&projects) {
        if name.starts_with(&prefix) {
            candidates.push((join(&[&projects, &name]), false));
        }
    }
    let mut best: Option<Found> = None;
    for (dir, exact) in candidates {
        for (path, mtime_ms) in newest_jsonl(&dir, 3, false) {
            if best.as_ref().is_some_and(|b| mtime_ms <= b.mtime_ms) {
                continue;
            }
            if !exact && !claude_tail_inside(&path, root) {
                continue;
            }
            best = Some(Found { agent: AgentKind::ClaudeCode, path, mtime_ms });
        }
    }
    best
}

fn claude_tail_inside(path: &str, root: &str) -> bool {
    let lines = tail_lines(path, 64 * 1024);
    for line in lines.iter().rev() {
        if let Some(Value::String(cwd)) = field(line, "cwd") {
            return is_inside(cwd, root);
        }
    }
    false
}

pub fn claude_turns(lines: &[Value], root: &str) -> Vec<SessionTurn> {
    let mut turns = Vec::new();
    for line in lines {
        let kind = field(line, "type").and_then(Value::as_str);
        if !matches!(kind, Some("user" | "assistant")) || field(line, "isSidechain") == Some(&Value::Bool(true)) {
            continue;
        }
        if field(line, "isMeta") == Some(&Value::Bool(true)) {
            continue;
        }
        if kind == Some("user")
            && let Some(origin) = field(line, "origin")
            && field(origin, "kind").and_then(Value::as_str) != Some("human")
        {
            continue;
        }
        let content = field(line, "message").and_then(|m| field(m, "content"));
        if kind == Some("user") {
            let text = match content {
                Some(Value::String(s)) => s.clone(),
                other => blocks_text(other, "text"),
            };
            if is_human_text(&text) {
                turns.push(SessionTurn { role: Role::User, text: redact(&text) });
            }
            continue;
        }
        for block in content.and_then(Value::as_array).into_iter().flatten() {
            match field(block, "type").and_then(Value::as_str) {
                Some("text") => {
                    let text = js_string(present(field(block, "text")).unwrap_or(&Value::String(String::new())));
                    let text = js::trim(&text);
                    if !text.is_empty() {
                        turns.push(SessionTurn { role: Role::Assistant, text: redact(text) });
                    }
                }
                Some("tool_use") => {
                    turns.push(SessionTurn { role: Role::Tool, text: redact(&claude_tool(block, root)) })
                }
                _ => {}
            }
        }
    }
    turns
}

fn claude_tool(block: &Value, root: &str) -> String {
    let name = present(field(block, "name")).map(js_string).unwrap_or_else(|| "tool".into());
    let input = field(block, "input");
    let get = |key: &str| present(input.and_then(|i| field(i, key)));
    let path = get("file_path").or_else(|| get("path")).or_else(|| get("notebook_path"));
    let relative_path = path.and_then(Value::as_str).map(|p| Value::String(relative_path(root, p)));
    let detail = get("description")
        .or_else(|| get("command"))
        .cloned()
        .or(relative_path)
        .or_else(|| get("pattern").cloned())
        .or_else(|| get("url").cloned())
        .or_else(|| get("query").cloned())
        .or_else(|| get("prompt").cloned());
    let line = match detail {
        Some(Value::String(d)) => format!("{name}: {d}"),
        _ => name,
    };
    one_line(&line, budget::TOOL_LINE)
}

/// Harness-injected user lines (reminders, command echoes, notifications) are not the person talking.
fn is_human_text(text: &str) -> bool {
    let t = js::trim(text);
    !(t.is_empty()
        || t.starts_with('<')
        || t.starts_with("[Request interrupted")
        || t.starts_with("Caveat: The messages below were generated"))
}

// ── Codex ────────────────────────────────────────────────────────────────────
// Rollouts live in ~/.codex/sessions/YYYY/MM/DD/rollout-<ts>-<id>.jsonl (older ones may be .jsonl.zst).
// Each line is {timestamp, type, payload}; "session_meta" carries cwd, "response_item" carries messages,
// function_call, local_shell_call and custom_tool_call.

pub(super) fn find_codex_session(root: &str, codex_dir: &str) -> Option<Found> {
    let sessions = join(&[codex_dir, "sessions"]);
    let mut files: Vec<(String, f64)> = Vec::new();
    // Walk newest day dirs first; stop once we have a few dozen candidates.
    'walk: for year in sorted_desc(&sessions) {
        for month in sorted_desc(&join(&[&sessions, &year])) {
            for day in sorted_desc(&join(&[&sessions, &year, &month])) {
                files.extend(newest_jsonl(&join(&[&sessions, &year, &month, &day]), 20, true));
                if files.len() >= 30 {
                    break 'walk;
                }
            }
        }
    }
    files.sort_by(|a, b| b.1.total_cmp(&a.1));
    for (path, mtime_ms) in files {
        let head = head_text(&path);
        let first = head.split('\n').next().unwrap_or("");
        let Some(meta) = parse(first) else { continue };
        let cwd = field(&meta, "payload").and_then(|p| field(p, "cwd"));
        if field(&meta, "type").and_then(Value::as_str) == Some("session_meta")
            && let Some(Value::String(cwd)) = cwd
            && is_inside(cwd, root)
        {
            return Some(Found { agent: AgentKind::Codex, path, mtime_ms });
        }
    }
    None
}

pub fn codex_turns(lines: &[Value], root: &str) -> Vec<SessionTurn> {
    let mut turns = Vec::new();
    for line in lines {
        if field(line, "type").and_then(Value::as_str) != Some("response_item") {
            continue;
        }
        let Some(item) = field(line, "payload") else { continue };
        match field(item, "type").and_then(Value::as_str) {
            Some("message") => {
                let role = field(item, "role").and_then(Value::as_str);
                let wanted = if role == Some("user") { "input_text" } else { "output_text" };
                let text = blocks_text(field(item, "content"), wanted);
                if role == Some("user") && is_human_text(&text) && !text.starts_with("# AGENTS.md instructions") {
                    turns.push(SessionTurn { role: Role::User, text: redact(&text) });
                } else if role == Some("assistant") && !js::trim(&text).is_empty() {
                    turns.push(SessionTurn { role: Role::Assistant, text: redact(js::trim(&text)) });
                }
            }
            Some("function_call" | "custom_tool_call" | "local_shell_call") => {
                turns.push(SessionTurn { role: Role::Tool, text: redact(&codex_tool(item, root)) });
            }
            _ => {}
        }
    }
    turns
}

fn codex_tool(item: &Value, root: &str) -> String {
    let kind = field(item, "type").and_then(Value::as_str);
    if kind == Some("local_shell_call") {
        let command = field(item, "action").and_then(|a| field(a, "command"));
        let joined = command.and_then(Value::as_array).map(|c| shell_join(c)).unwrap_or_default();
        return one_line(&format!("shell: {joined}"), budget::TOOL_LINE);
    }
    let name = present(field(item, "name")).map(js_string).unwrap_or_else(|| "tool".into());
    let raw = field(item, if kind == Some("custom_tool_call") { "input" } else { "arguments" });
    let Some(Value::String(raw)) = raw else { return name };
    if name == "apply_patch" || raw.contains("*** Begin Patch") {
        let files: Vec<String> = js_re!(r"(?mR)^\*\*\* (?:Update|Add|Delete) File: (.+)$")
            .captures_iter(raw)
            .map(|m| relative_path(root, js::trim(&m[1])))
            .collect();
        let listed = if files.is_empty() { "patch".to_string() } else { files.join(", ") };
        return one_line(&format!("apply_patch: {listed}"), budget::TOOL_LINE);
    }
    let args = parse(raw);
    let command = args.as_ref().and_then(|a| present(field(a, "command")).or_else(|| present(field(a, "cmd"))));
    match command {
        Some(Value::Array(c)) => one_line(&format!("{name}: {}", shell_join(c)), budget::TOOL_LINE),
        Some(Value::String(c)) => one_line(&format!("{name}: {c}"), budget::TOOL_LINE),
        _ => one_line(&format!("{name}: {raw}"), budget::TOOL_LINE),
    }
}

/// ["bash", "-lc", "npm test"] → "npm test"; anything else joined with spaces.
fn shell_join(command: &[Value]) -> String {
    let parts: Vec<String> = command.iter().map(js_string).collect();
    if parts.len() == 3 && js_re!(r"(^|\/)(ba|z)?sh$").is_match(&parts[0]) && js_re!("^-l?c$").is_match(&parts[1]) {
        return parts[2].clone();
    }
    parts.join(" ")
}

// ── Shared ───────────────────────────────────────────────────────────────────

/// Keep the most recent turns within the per-turn and total budgets, oldest first.
pub fn fit_turns(turns: Vec<SessionTurn>) -> Vec<SessionTurn> {
    let merged = merge_tool_runs(turns);
    let mut out: Vec<SessionTurn> = Vec::new();
    let mut total = 0;
    for turn in merged.iter().rev() {
        if out.len() >= budget::SESSION_TURNS {
            break;
        }
        let max = if turn.role == Role::Tool { budget::TOOL_LINE * 2 } else { budget::TURN_TEXT };
        let text = clip(&turn.text, max);
        let len = js::len16(&text);
        if total + len > budget::SESSION_TOTAL {
            break;
        }
        total += len;
        out.push(SessionTurn { role: turn.role, text });
    }
    out.reverse();
    out
}

/// Runs of tool calls collapse into one line, so a busy agent doesn't push the conversation out of budget.
fn merge_tool_runs(turns: Vec<SessionTurn>) -> Vec<SessionTurn> {
    let mut out: Vec<SessionTurn> = Vec::new();
    for turn in turns {
        match out.last_mut() {
            Some(last) if turn.role == Role::Tool && last.role == Role::Tool => {
                last.text = format!("{} · {}", last.text, turn.text);
            }
            _ => out.push(turn),
        }
    }
    out
}

fn mtime_ms(meta: &std::fs::Metadata) -> f64 {
    meta.modified().ok().and_then(|t| t.duration_since(UNIX_EPOCH).ok()).map_or(0.0, |d| d.as_secs_f64() * 1000.0)
}

/// The newest transcript files in a directory, newest first.
fn newest_jsonl(dir: &str, limit: usize, allow_zst: bool) -> Vec<(String, f64)> {
    let mut files: Vec<(String, f64)> = list_dir(dir)
        .into_iter()
        .filter(|n| n.ends_with(".jsonl") || (allow_zst && n.ends_with(".jsonl.zst")))
        .filter_map(|name| {
            let path = join(&[dir, &name]);
            let meta = std::fs::metadata(&path).ok().filter(|m| m.is_file())?;
            Some((path, mtime_ms(&meta)))
        })
        .collect();
    files.sort_by(|a, b| b.1.total_cmp(&a.1));
    files.truncate(limit);
    files
}

fn sorted_desc(dir: &str) -> Vec<String> {
    let mut names: Vec<String> =
        list_dir(dir).into_iter().filter(|n| !n.is_empty() && n.bytes().all(|b| b.is_ascii_digit())).collect();
    names.sort();
    names.reverse();
    names
}

/// A whole zstd file, decompressed (every frame); empty if it isn't one.
fn read_zst(path: &str) -> Vec<u8> {
    let Ok(bytes) = std::fs::read(path) else { return Vec::new() };
    let mut input: &[u8] = &bytes;
    let mut out = Vec::new();
    while !input.is_empty() {
        let Ok(mut decoder) = ruzstd::decoding::StreamingDecoder::new(&mut input) else { break };
        if decoder.read_to_end(&mut out).is_err() {
            break;
        }
    }
    out
}

pub(super) fn head_text(path: &str) -> String {
    const HEAD: usize = 64 * 1024;
    if path.ends_with(".zst") {
        let all = read_zst(path);
        return String::from_utf8_lossy(&all[..all.len().min(HEAD)]).into_owned();
    }
    let mut bytes = Vec::new();
    if let Ok(file) = std::fs::File::open(path) {
        let _ = file.take(HEAD as u64).read_to_end(&mut bytes);
    }
    String::from_utf8_lossy(&bytes).into_owned()
}

/// Parsed JSON lines from the end of a transcript; the first partial line is dropped.
fn tail_lines(path: &str, bytes: u64) -> Vec<Value> {
    tail_text(path, bytes).into_iter().filter_map(|l| parse(&l)).collect()
}

/// The raw lines at the end of a transcript, unparsed; the first partial line is dropped.
pub(super) fn tail_text(path: &str, bytes: u64) -> Vec<String> {
    let (text, partial) = if path.ends_with(".zst") {
        let all = read_zst(path);
        let start = all.len().saturating_sub(bytes as usize);
        (String::from_utf8_lossy(&all[start..]).into_owned(), all.len() as u64 > bytes)
    } else {
        let Ok(mut file) = std::fs::File::open(path) else { return Vec::new() };
        let size = file.metadata().map(|m| m.len()).unwrap_or(0);
        let start = size.saturating_sub(bytes);
        let mut buf = Vec::new();
        if file.seek(SeekFrom::Start(start)).is_err() || file.take(bytes).read_to_end(&mut buf).is_err() {
            return Vec::new();
        }
        (String::from_utf8_lossy(&buf).into_owned(), size > bytes)
    };
    text.split('\n').skip(usize::from(partial)).map(String::from).collect()
}

pub(super) fn parse(line: &str) -> Option<Value> {
    if js::trim(line).is_empty() {
        return None;
    }
    serde_json::from_str(line).ok()
}

fn blocks_text(content: Option<&Value>, kind: &str) -> String {
    match content {
        Some(Value::String(s)) => s.clone(),
        Some(Value::Array(blocks)) => {
            let texts: Vec<String> = blocks
                .iter()
                .filter(|b| field(b, "type").and_then(Value::as_str) == Some(kind))
                .map(|b| present(field(b, "text")).map(js_string).unwrap_or_default())
                .collect();
            js::trim(&texts.join("\n")).to_string()
        }
        _ => String::new(),
    }
}

fn is_inside(path: &str, root: &str) -> bool {
    let rel = relative(&resolve(&[root]), &resolve(&[path]));
    rel.is_empty() || (!rel.starts_with("..") && !rel.starts_with('/'))
}

fn relative_path(root: &str, path: &str) -> String {
    if !is_inside(path, root) {
        return path.to_string();
    }
    let rel = relative(root, &resolve(&[root, path]));
    if rel.is_empty() { ".".into() } else { rel }
}

/// `value[key]` for an object; None for anything else or a missing key.
pub(super) fn field<'a>(value: &'a Value, key: &str) -> Option<&'a Value> {
    value.as_object()?.get(key)
}

/// `?? ` treats null like a missing key.
fn present(value: Option<&Value>) -> Option<&Value> {
    value.filter(|v| !v.is_null())
}

/// `String(value)`.
fn js_string(value: &Value) -> String {
    match value {
        Value::String(s) => s.clone(),
        Value::Null => "null".into(),
        Value::Bool(b) => b.to_string(),
        Value::Number(n) => match n.as_f64() {
            Some(f) if f.fract() == 0.0 && f.abs() < 1e21 => format!("{f:.0}"),
            _ => n.to_string(),
        },
        Value::Array(items) => {
            items.iter().map(|v| if v.is_null() { String::new() } else { js_string(v) }).collect::<Vec<_>>().join(",")
        }
        Value::Object(_) => "[object Object]".into(),
    }
}
