//! The model the user is running in their agent, so the compiled prompt is tuned for it rather than for the
//! harness's default. Local and read-only: one field from the agent's latest session line, Claude Code's
//! status line (when the user routed it through Sotto) or the agent's settings file. No network, and nothing
//! else from a transcript is kept.
//!
//! Freshest first: a session reply or status line from the last few hours wins (the newer of the two, since
//! `/model` changes the status line before the next reply). Otherwise the config file, which is what a new
//! session starts with. Otherwise an older session reply, then the catalog's default for the harness.

use super::fs::{dirname, join, read_text};
use super::sessions::{
    DEEP_TAIL_BYTES, claude_dir, codex_dir, field, find_claude_session, find_codex_session, head_text, parse, tail_text,
};
use crate::contracts::{ContextPack, ModelPick, ModelSource, Target};
use crate::js;
use serde_json::Value;
use std::collections::HashMap;
use std::path::Path;
use std::time::UNIX_EPOCH;

/// A reply or status line this recent is the model the user is on now.
pub const LIVE_MAX_AGE_MS: f64 = 6.0 * 60.0 * 60.0 * 1000.0;
/// Older than this, a reply says nothing about today's session.
pub const STALE_MAX_AGE_MS: f64 = 14.0 * 24.0 * 60.0 * 60.0 * 1000.0;
/// The end of a transcript that usually holds the latest reply.
const TAIL_BYTES: u64 = 256 * 1024;
/// Config files are small; anything bigger isn't one.
const CONFIG_MAX: u64 = 256 * 1024;

/// What the status-line hook keeps: per project (hashed, never the path), the model and when it was seen.
pub const STATUSLINE_MODELS_FILE: &str = "claude-statusline-models.json";
/// A status line repeats every few seconds; rewrite the file only when the model changes or this much later.
const STATUSLINE_REWRITE_MS: i64 = 60_000;
const STATUSLINE_KEEP: usize = 32;

/// Harnesses whose model Sotto can read locally, with where it reads it from.
pub const HARNESSES: &[&str] = &[
    "claude-code",
    "codex",
    "gemini-cli",
    "qwen-code",
    "opencode",
    "crush",
    "kimi-code",
    "copilot-cli",
    "grok-build-cli",
    "cursor",
    "cursor-cli",
    "t3-code",
    "paradev",
];

pub struct DetectOptions<'a> {
    /// Catalog harness id.
    pub harness: &'a str,
    /// The project the pack identified (a repo root), if any.
    pub root: Option<&'a str>,
    pub home: &'a str,
    pub env: &'a HashMap<String, String>,
    pub now_ms: f64,
    /// Read session transcripts (the user's read-sessions setting). Config files are read either way.
    pub read_sessions: bool,
    /// Sotto's usage dir, where the status-line hook writes; None skips the status line.
    pub statusline_dir: Option<&'a str>,
}

#[derive(Clone, Debug, PartialEq)]
struct Signal {
    id: String,
    source: ModelSource,
    at_ms: Option<f64>,
}

/// The model the harness is running for this project, or its catalog default; None for a harness with neither.
pub fn detect(o: &DetectOptions) -> Option<ModelPick> {
    let (live, config) = signals(o);
    let chosen = choose(live, config, o.now_ms).or_else(|| default_signal(o.harness));
    chosen.map(|s| ModelPick {
        id: s.id,
        source: s.source,
        harness: o.harness.to_string(),
        observed_at: s.at_ms.map(|ms| js::iso_time(ms as i64)),
    })
}

/// The model to compile for when the request names none: the pack's, if it was read for this target's harness.
pub fn for_target(pack: &ContextPack, target: &Target) -> Option<String> {
    let pick = pack.model.as_ref().filter(|m| m.source != ModelSource::Default)?;
    let harness = crate::core::catalog::resolve(target).harness;
    (pick.harness == harness.id).then(|| pick.id.clone())
}

/// Fills `pack.model` for the target's harness when the request names no model and the pack's model was read
/// for another harness (or not at all). A few small file reads.
pub fn ensure(pack: &mut ContextPack, target: &Target, o: &EnsureOptions) {
    if target.model.as_deref().is_some_and(|m| !js::trim(m).is_empty()) {
        return;
    }
    let harness = crate::core::catalog::resolve(target).harness.id.as_str();
    if pack.model.as_ref().is_some_and(|m| m.harness == harness) || !HARNESSES.contains(&harness) {
        return;
    }
    let root = pack_root(pack);
    let found = detect(&DetectOptions {
        harness,
        root: root.as_deref(),
        home: &o.home,
        env: &o.env,
        now_ms: js::now_ms() as f64,
        read_sessions: o.read_sessions,
        statusline_dir: o.statusline_dir.as_deref(),
    });
    if found.is_some() {
        pack.model = found;
    }
}

pub struct EnsureOptions {
    pub home: String,
    pub env: HashMap<String, String>,
    pub read_sessions: bool,
    pub statusline_dir: Option<String>,
}

/// The project the pack is about: the pick when it was used, else the repo it read.
pub fn pack_root(pack: &ContextPack) -> Option<String> {
    pack.project
        .as_ref()
        .filter(|p| p.used)
        .and_then(|p| p.root.clone())
        .or_else(|| pack.repo.as_ref().map(|r| r.root.clone()).filter(|r| !r.is_empty()))
}

/// Sotto's usage dir (beside config.json), where the status-line hook writes.
pub fn statusline_dir(env: &HashMap<String, String>) -> String {
    crate::cli::usage::usage_dir(&crate::cli::config::config_path(env)).to_string_lossy().into_owned()
}

fn choose(live: Vec<Signal>, config: Option<Signal>, now_ms: f64) -> Option<Signal> {
    let age = |s: &Signal| s.at_ms.map_or(f64::INFINITY, |at| now_ms - at);
    let newest = |max: f64| {
        live.iter()
            .filter(|s| age(s) < max)
            .max_by(|a, b| a.at_ms.unwrap_or(0.0).total_cmp(&b.at_ms.unwrap_or(0.0)))
            .cloned()
    };
    newest(LIVE_MAX_AGE_MS).or(config).or_else(|| newest(STALE_MAX_AGE_MS))
}

fn default_signal(harness: &str) -> Option<Signal> {
    let h = crate::core::catalog::catalog().harness(harness)?;
    let id = h.default_model.clone()?;
    Some(Signal { id, source: ModelSource::Default, at_ms: None })
}

/// Live signals (session replies, status line) and the config file's model, for one harness.
fn signals(o: &DetectOptions) -> (Vec<Signal>, Option<Signal>) {
    let root = o.root;
    let home = o.home;
    let env = o.env;
    let mut live = Vec::new();
    let config = match o.harness {
        "claude-code" => {
            let dir = claude_dir(home, env);
            if o.read_sessions
                && let Some(root) = root
            {
                live.extend(claude_session(root, &dir));
            }
            if let (Some(root), Some(state)) = (root, o.statusline_dir) {
                live.extend(statusline_model(Path::new(state), root));
            }
            claude_config(root, &dir)
        }
        "codex" => {
            let dir = codex_dir(home, env);
            if o.read_sessions
                && let Some(root) = root
            {
                live.extend(codex_session(root, &dir));
            }
            codex_config(&dir)
        }
        "gemini-cli" => settings_model(root, home, ".gemini"),
        "qwen-code" => settings_model(root, home, ".qwen"),
        "opencode" => opencode_config(root, home, env),
        "crush" => crush_config(root, home, env),
        "kimi-code" => kimi_config(home, env),
        "copilot-cli" => copilot_config(root, home, env),
        "grok-build-cli" => grok_config(home, env),
        "cursor" => cursor_app_config(home),
        "cursor-cli" => cursor_cli_config(home, env),
        // Orchestrators run Claude Code, Codex and others in their own homes; this project's latest session in
        // either says which model the inner agent runs. T3 Code also keeps a default model selection.
        "t3-code" | "paradev" => {
            if o.read_sessions
                && let Some(root) = root
            {
                live.extend(claude_session(root, &claude_dir(home, env)));
                live.extend(codex_session(root, &codex_dir(home, env)));
            }
            (o.harness == "t3-code").then(|| t3_config(home, env)).flatten()
        }
        _ => None,
    };
    (live, config)
}

/// A model id worth using: not empty, not a placeholder the harness resolves itself, one short line.
fn usable(id: &str) -> Option<String> {
    let id = js::trim(id);
    let lower = id.to_lowercase();
    let placeholder = matches!(lower.as_str(), "" | "default" | "auto" | "<synthetic>" | "synthetic");
    (!placeholder && id.len() <= 120 && !id.chars().any(char::is_control)).then(|| id.to_string())
}

fn mtime_ms(path: &str) -> Option<f64> {
    let meta = std::fs::metadata(path).ok().filter(|m| m.is_file())?;
    meta.modified().ok()?.duration_since(UNIX_EPOCH).ok().map(|d| d.as_secs_f64() * 1000.0)
}

fn config_signal(id: Option<String>, path: &str) -> Option<Signal> {
    Some(Signal { id: usable(&id?)?, source: ModelSource::Config, at_ms: mtime_ms(path) })
}

// ── Session transcripts ─────────────────────────────────────────────────────

/// The newest line, from the end of a transcript, that passes `pick`; deeper if the tail has none.
fn latest_line<T>(path: &str, marker: &str, pick: impl Fn(&Value) -> Option<T>) -> Option<T> {
    for bytes in [TAIL_BYTES, DEEP_TAIL_BYTES] {
        let lines = tail_text(path, bytes);
        // Parse only lines that can be the one wanted: the rest is the conversation, which isn't read.
        if let Some(found) =
            lines.iter().rev().filter(|l| l.contains(marker)).filter_map(|l| parse(l)).find_map(|v| pick(&v))
        {
            return Some(found);
        }
        if std::fs::metadata(path).map(|m| m.len()).unwrap_or(0) <= bytes {
            break;
        }
    }
    None
}

fn line_time(line: &Value) -> Option<f64> {
    field(line, "timestamp").and_then(Value::as_str).and_then(js::parse_iso).map(|ms| ms as f64)
}

/// Claude Code: `message.model` of the latest main-thread assistant line.
fn claude_session(root: &str, claude_dir: &str) -> Option<Signal> {
    let found = find_claude_session(root, claude_dir)?;
    latest_line(&found.path, "\"assistant\"", |line| {
        if field(line, "type").and_then(Value::as_str) != Some("assistant")
            || field(line, "isSidechain") == Some(&Value::Bool(true))
        {
            return None;
        }
        let id = usable(field(line, "message").and_then(|m| field(m, "model")).and_then(Value::as_str)?)?;
        Some(Signal { id, source: ModelSource::Session, at_ms: line_time(line).or(Some(found.mtime_ms)) })
    })
}

/// Codex: `payload.model` of the latest `turn_context` line (one per turn); the head when a turn outgrew the tail.
fn codex_session(root: &str, codex_dir: &str) -> Option<Signal> {
    let found = find_codex_session(root, codex_dir)?;
    let pick = |line: &Value| {
        if field(line, "type").and_then(Value::as_str) != Some("turn_context") {
            return None;
        }
        let id = usable(field(line, "payload").and_then(|p| field(p, "model")).and_then(Value::as_str)?)?;
        Some(Signal { id, source: ModelSource::Session, at_ms: line_time(line).or(Some(found.mtime_ms)) })
    };
    latest_line(&found.path, "\"turn_context\"", pick).or_else(|| {
        let head = head_text(&found.path);
        head.split('\n').rev().filter(|l| l.contains("\"turn_context\"")).filter_map(parse).find_map(|v| pick(&v))
    })
}

// ── Claude Code's status line ───────────────────────────────────────────────

/// FNV-1a, so the capture file names projects without holding their paths.
fn dir_key(path: &str) -> String {
    let path = path.trim_end_matches('/');
    let mut h: u64 = 0xcbf29ce484222325;
    for b in path.bytes() {
        h ^= u64::from(b);
        h = h.wrapping_mul(0x100000001b3);
    }
    format!("{h:016x}")
}

/// The nearest dir at or above `dir` holding `.git`, so a session launched in a subdir matches its repo.
fn git_root(dir: &str) -> Option<String> {
    let mut d = dir.trim_end_matches('/').to_string();
    for _ in 0..64 {
        if d.is_empty() {
            return None;
        }
        if std::fs::symlink_metadata(join(&[&d, ".git"])).is_ok() {
            return Some(d);
        }
        let parent = dirname(&d);
        if parent == d {
            return None;
        }
        d = parent;
    }
    None
}

/// Keeps the model id from a Claude Code status-line payload, for each dir it names (launch dir, current dir
/// and their repo root, hashed). Nothing else from the payload is kept. Ok(false) when there was nothing to keep.
pub fn capture_statusline(payload: &[u8], dir: &Path, now_ms: i64) -> std::io::Result<bool> {
    let Ok(v) = serde_json::from_slice::<Value>(payload) else { return Ok(false) };
    let Some(id) = field(&v, "model").and_then(|m| field(m, "id")).and_then(Value::as_str).and_then(usable) else {
        return Ok(false);
    };
    let workspace = field(&v, "workspace");
    let dirs: Vec<String> = [
        workspace.and_then(|w| field(w, "project_dir")),
        workspace.and_then(|w| field(w, "current_dir")),
        field(&v, "cwd"),
    ]
    .into_iter()
    .flatten()
    .filter_map(Value::as_str)
    .filter(|d| !d.is_empty())
    .map(String::from)
    .collect();
    let Some(first) = dirs.first() else { return Ok(false) };
    let mut keys: Vec<String> = dirs.iter().map(|d| dir_key(d)).collect();
    if let Some(root) = git_root(first) {
        keys.push(dir_key(&root));
    }
    keys.sort();
    keys.dedup();
    let path = dir.join(STATUSLINE_MODELS_FILE);
    let mut entries: Vec<Value> = std::fs::read(&path)
        .ok()
        .and_then(|b| serde_json::from_slice::<Value>(&b).ok())
        .and_then(|v| field(&v, "entries").and_then(Value::as_array).cloned())
        .unwrap_or_default();
    let fresh = |e: &Value| {
        let same = field(e, "model").and_then(Value::as_str) == Some(id.as_str());
        let at = field(e, "at").and_then(Value::as_i64).unwrap_or(0);
        same && now_ms - at < STATUSLINE_REWRITE_MS
    };
    let holds = |e: &Value, k: &str| field(e, "dir").and_then(Value::as_str) == Some(k);
    if keys.iter().all(|k| entries.iter().any(|e| holds(e, k) && fresh(e))) {
        return Ok(false);
    }
    entries.retain(|e| !keys.iter().any(|k| holds(e, k)));
    for k in &keys {
        entries.push(serde_json::json!({ "dir": k, "model": id, "at": now_ms }));
    }
    entries.sort_by_key(|e| std::cmp::Reverse(field(e, "at").and_then(Value::as_i64).unwrap_or(0)));
    entries.truncate(STATUSLINE_KEEP);
    std::fs::create_dir_all(dir)?;
    let temp = dir.join(format!("{STATUSLINE_MODELS_FILE}.{}.tmp", std::process::id()));
    std::fs::write(&temp, serde_json::to_vec(&serde_json::json!({ "v": 1, "entries": entries }))?)?;
    std::fs::rename(&temp, &path)?;
    Ok(true)
}

fn statusline_model(dir: &Path, root: &str) -> Option<Signal> {
    let text = read_text(&dir.join(STATUSLINE_MODELS_FILE).to_string_lossy(), CONFIG_MAX);
    let v: Value = serde_json::from_str(&text).ok()?;
    let key = dir_key(root);
    let entry =
        field(&v, "entries")?.as_array()?.iter().find(|e| field(e, "dir").and_then(Value::as_str) == Some(&key))?;
    Some(Signal {
        id: usable(field(entry, "model")?.as_str()?)?,
        source: ModelSource::Statusline,
        at_ms: field(entry, "at").and_then(Value::as_f64),
    })
}

// ── Grok Build (formerly Cursor), T3 Code ───────────────────────────────────

/// Cursor's "Auto" modes (`auto`, `auto-smart`, …) let Cursor pick: no model to tune for.
fn cursor_model(id: Option<&str>) -> Option<String> {
    let id = usable(id?)?;
    (!id.to_lowercase().starts_with("auto")).then_some(id)
}

/// The editor's settings blob in its global `state.vscdb`; the rest of the file (chats, auth) is never read.
const CURSOR_SETTINGS_KEY: &str =
    "src.vs.platform.reactivestorage.browser.reactiveStorageServiceImpl.persistentStorage.applicationUser";
/// The settings blob is tens of KB; anything past this isn't it.
const CURSOR_SETTINGS_MAX: usize = 4 * 1024 * 1024;
/// Reading `state.vscdb` gives up after this, whatever the gather's budget.
const SQLITE_BUDGET: std::time::Duration = std::time::Duration::from_millis(60);

type CursorCache = std::sync::Mutex<HashMap<String, ((f64, f64, u64, u64), Option<String>)>>;
static CURSOR_CACHE: std::sync::LazyLock<CursorCache> = std::sync::LazyLock::new(Default::default);

fn stamp(path: &str) -> (f64, u64) {
    let meta = std::fs::metadata(path).ok();
    (mtime_ms(path).unwrap_or(0.0), meta.map_or(0, |m| m.len()))
}

/// The Grok Build app (still Cursor's data dir): the Agent's model, `aiSettings.modelConfig.composer.modelName`,
/// else `aiSettings.composerModel`, in the settings value of `User/globalStorage/state.vscdb`. Cached per file
/// stamp, so a press reads the file only after the app wrote it.
fn cursor_app_config(home: &str) -> Option<Signal> {
    let bases = [join(&[home, "Library", "Application Support"]), join(&[home, ".config"])];
    bases.iter().find_map(|base| {
        let db = join(&[base, "Cursor", "User", "globalStorage", "state.vscdb"]);
        let (db_at, db_len) = stamp(&db);
        if db_len == 0 {
            return None;
        }
        let (wal_at, wal_len) = stamp(&format!("{db}-wal"));
        let key = (db_at, wal_at, db_len, wal_len);
        let cached =
            CURSOR_CACHE.lock().ok().and_then(|c| c.get(&db).filter(|(k, _)| *k == key).map(|(_, v)| v.clone()));
        let id = match cached {
            Some(id) => id,
            None => {
                let limits = super::sqlite::Limits {
                    deadline: std::time::Instant::now() + SQLITE_BUDGET,
                    max_value: CURSOR_SETTINGS_MAX,
                };
                let value = super::sqlite::lookup(&db, "ItemTable", CURSOR_SETTINGS_KEY, &limits);
                let id = value.and_then(|v| serde_json::from_slice::<Value>(&v).ok()).and_then(|v| {
                    let ai = field(&v, "aiSettings")?;
                    let composer = json_str(ai, &["modelConfig", "composer", "modelName"]);
                    cursor_model(composer.as_deref())
                        .or_else(|| cursor_model(json_str(ai, &["composerModel"]).as_deref()))
                });
                if let Ok(mut c) = CURSOR_CACHE.lock() {
                    c.insert(db.clone(), (key, id.clone()));
                }
                id
            }
        };
        Some(Signal { id: id?, source: ModelSource::Config, at_ms: Some(db_at.max(wal_at)) })
    })
}

/// Cursor CLI (`cursor-agent`): `model.displayModelId`, else `model.modelId`, in `cli-config.json` under
/// CURSOR_CONFIG_DIR or ~/.cursor. The file also holds the login; only `model` is looked at.
fn cursor_cli_config(home: &str, env: &HashMap<String, String>) -> Option<Signal> {
    let dir = env_dir(env, "CURSOR_CONFIG_DIR").unwrap_or_else(|| join(&[home, ".cursor"]));
    let path = join(&[&dir, "cli-config.json"]);
    let v = read_json(&path)?;
    let model = field(&v, "model")?;
    let id = cursor_model(json_str(model, &["displayModelId"]).as_deref())
        .or_else(|| cursor_model(json_str(model, &["modelId"]).as_deref()))?;
    Some(Signal { id, source: ModelSource::Config, at_ms: mtime_ms(&path) })
}

/// T3 Code: the server's `defaultModelSelection.model` in `<T3CODE_HOME or ~/.t3>/userdata/settings.json`.
fn t3_config(home: &str, env: &HashMap<String, String>) -> Option<Signal> {
    let base = env_dir(env, "T3CODE_HOME").unwrap_or_else(|| join(&[home, ".t3"]));
    let path = join(&[&base, "userdata", "settings.json"]);
    first_config(&[path], |v| json_str(v, &["defaultModelSelection", "model"]))
}

// ── Config files ────────────────────────────────────────────────────────────

/// A JSON or JSONC file (comments, trailing commas), or None.
fn read_json(path: &str) -> Option<Value> {
    let text = read_text(path, CONFIG_MAX);
    if text.is_empty() {
        return None;
    }
    serde_json::from_str(&text).ok().or_else(|| serde_json::from_str(&strip_jsonc(&text)).ok())
}

/// JSONC to JSON: drops `//` and `/* */` comments outside strings and commas before `}` or `]`.
fn strip_jsonc(text: &str) -> String {
    let chars: Vec<char> = text.chars().collect();
    let mut out = String::with_capacity(text.len());
    let (mut i, mut in_str) = (0, false);
    while i < chars.len() {
        let c = chars[i];
        if in_str {
            out.push(c);
            if c == '\\' && i + 1 < chars.len() {
                out.push(chars[i + 1]);
                i += 1;
            } else if c == '"' {
                in_str = false;
            }
        } else if c == '"' {
            in_str = true;
            out.push(c);
        } else if c == '/' && chars.get(i + 1) == Some(&'/') {
            while i < chars.len() && chars[i] != '\n' {
                i += 1;
            }
            continue;
        } else if c == '/' && chars.get(i + 1) == Some(&'*') {
            i += 2;
            while i < chars.len() && !(chars[i] == '*' && chars.get(i + 1) == Some(&'/')) {
                i += 1;
            }
            i += 2;
            continue;
        } else if c == ',' {
            let next = chars[i + 1..].iter().find(|c| !c.is_whitespace());
            if !matches!(next, Some('}' | ']')) {
                out.push(c);
            }
        } else {
            out.push(c);
        }
        i += 1;
    }
    out
}

/// `value.a.b.c` as a string.
fn json_str(v: &Value, path: &[&str]) -> Option<String> {
    let mut cur = v;
    for key in path {
        cur = field(cur, key)?;
    }
    cur.as_str().map(String::from)
}

/// The first file, in precedence order, whose `pick` gives a usable model.
fn first_config(paths: &[String], pick: impl Fn(&Value) -> Option<String>) -> Option<Signal> {
    paths.iter().find_map(|p| config_signal(read_json(p).as_ref().and_then(&pick), p))
}

/// Claude Code: `env.ANTHROPIC_MODEL` (which outranks the setting), then `model`; local, project, then user
/// settings.
fn claude_config(root: Option<&str>, claude_dir: &str) -> Option<Signal> {
    let mut paths = Vec::new();
    if let Some(root) = root {
        paths.push(join(&[root, ".claude", "settings.local.json"]));
        paths.push(join(&[root, ".claude", "settings.json"]));
    }
    paths.push(join(&[claude_dir, "settings.json"]));
    first_config(&paths, |v| json_str(v, &["env", "ANTHROPIC_MODEL"]))
        .or_else(|| first_config(&paths, |v| json_str(v, &["model"])))
}

/// Gemini CLI and Qwen Code: `model.name` (older files: a `model` string); the project's settings first.
fn settings_model(root: Option<&str>, home: &str, dir: &str) -> Option<Signal> {
    let mut paths = Vec::new();
    if let Some(root) = root {
        paths.push(join(&[root, dir, "settings.json"]));
    }
    paths.push(join(&[home, dir, "settings.json"]));
    first_config(&paths, |v| json_str(v, &["model", "name"]).or_else(|| json_str(v, &["model"])))
}

fn env_dir(env: &HashMap<String, String>, key: &str) -> Option<String> {
    env.get(key).filter(|d| !d.is_empty()).cloned()
}

fn xdg(env: &HashMap<String, String>, key: &str, home: &str, fallback: &[&str]) -> String {
    env_dir(env, key).unwrap_or_else(|| join(&[&[home][..], fallback].concat()))
}

/// OpenCode: `model` ("provider/model"); `.opencode/opencode.json(c)` outranks the project's direct file, which
/// outranks the global one.
fn opencode_config(root: Option<&str>, home: &str, env: &HashMap<String, String>) -> Option<Signal> {
    let mut dirs = Vec::new();
    if let Some(root) = root {
        dirs.push(join(&[root, ".opencode"]));
        dirs.push(root.to_string());
    }
    dirs.push(join(&[&xdg(env, "XDG_CONFIG_HOME", home, &[".config"]), "opencode"]));
    let paths: Vec<String> =
        dirs.iter().flat_map(|d| [join(&[d, "opencode.jsonc"]), join(&[d, "opencode.json"])]).collect();
    first_config(&paths, |v| json_str(v, &["model"]))
}

/// Crush: `models.large.model`; the workspace data file, project files, then the global data and config files.
fn crush_config(root: Option<&str>, home: &str, env: &HashMap<String, String>) -> Option<Signal> {
    let mut paths = Vec::new();
    if let Some(root) = root {
        paths.push(join(&[root, ".crush", "crush.json"]));
        paths.push(join(&[root, ".crush.json"]));
        paths.push(join(&[root, "crush.json"]));
    }
    let data = env_dir(env, "CRUSH_GLOBAL_DATA")
        .unwrap_or_else(|| join(&[&xdg(env, "XDG_DATA_HOME", home, &[".local", "share"]), "crush"]));
    paths.push(join(&[&data, "crush.json"]));
    let config = env_dir(env, "CRUSH_GLOBAL_CONFIG")
        .unwrap_or_else(|| join(&[&xdg(env, "XDG_CONFIG_HOME", home, &[".config"]), "crush"]));
    paths.push(join(&[&config, "crush.json"]));
    first_config(&paths, |v| json_str(v, &["models", "large", "model"]))
}

/// Copilot CLI: `model` ("auto" lets Copilot pick, so it says nothing); the repo's settings take precedence.
fn copilot_config(root: Option<&str>, home: &str, env: &HashMap<String, String>) -> Option<Signal> {
    let mut paths = Vec::new();
    if let Some(root) = root {
        paths.push(join(&[root, ".github", "copilot", "settings.json"]));
    }
    let dir = env_dir(env, "COPILOT_HOME").unwrap_or_else(|| join(&[home, ".copilot"]));
    paths.push(join(&[&dir, "settings.json"]));
    first_config(&paths, |v| json_str(v, &["model"]))
}

/// Codex: the active profile's `model`, else the top-level `model`, in config.toml.
fn codex_config(codex_dir: &str) -> Option<Signal> {
    let path = join(&[codex_dir, "config.toml"]);
    let toml = Toml::read(&path)?;
    let profile = toml.get(&["profile"]);
    let id = profile.and_then(|p| toml.get(&["profiles", p, "model"])).or_else(|| toml.get(&["model"]));
    config_signal(id.map(String::from), &path)
}

/// Kimi Code (`~/.kimi-code`, else the older Kimi CLI's `~/.kimi`): `default_model` names an entry in
/// `[models."<alias>"]`, whose `model` is the id sent to the API.
fn kimi_config(home: &str, env: &HashMap<String, String>) -> Option<Signal> {
    let dirs = [
        env_dir(env, "KIMI_CODE_HOME").unwrap_or_else(|| join(&[home, ".kimi-code"])),
        env_dir(env, "KIMI_SHARE_DIR").unwrap_or_else(|| join(&[home, ".kimi"])),
    ];
    dirs.iter().find_map(|d| {
        let path = join(&[d, "config.toml"]);
        let toml = Toml::read(&path)?;
        let alias = toml.get(&["default_model"])?;
        let id = toml.get(&["models", alias, "model"]).unwrap_or(alias);
        config_signal(Some(id.to_string()), &path)
    })
}

/// Grok Build CLI: `[models] default` in config.toml, through `[model."<name>"] model` when it's defined there.
fn grok_config(home: &str, env: &HashMap<String, String>) -> Option<Signal> {
    let dir = env_dir(env, "GROK_HOME").unwrap_or_else(|| join(&[home, ".grok"]));
    let path = join(&[&dir, "config.toml"]);
    let toml = Toml::read(&path)?;
    let name = toml.get(&["models", "default"])?;
    let id = toml.get(&["model", name, "model"]).unwrap_or(name);
    config_signal(Some(id.to_string()), &path)
}

/// The string values of a TOML file, by full key path: `[table."quoted.name"]` headers, dotted and quoted
/// keys, basic and literal strings. Everything else (numbers, arrays, inline tables) is skipped.
struct Toml {
    values: Vec<(Vec<String>, String)>,
}

impl Toml {
    fn read(path: &str) -> Option<Toml> {
        let text = read_text(path, CONFIG_MAX);
        (!text.is_empty()).then(|| Toml::parse(&text))
    }

    fn parse(text: &str) -> Toml {
        let mut values = Vec::new();
        let mut table: Vec<String> = Vec::new();
        for raw in text.lines() {
            let line = raw.trim();
            if line.is_empty() || line.starts_with('#') {
                continue;
            }
            if let Some(header) = line.strip_prefix('[') {
                if header.starts_with('[') {
                    // An array of tables: nothing Sotto reads lives there.
                    table = vec!["[]".into()];
                    continue;
                }
                let (keys, _) = toml_keys(header, ']');
                table = keys;
                continue;
            }
            let (keys, rest) = toml_keys(line, '=');
            if keys.is_empty() {
                continue;
            }
            if let Some(value) = toml_string(rest.trim_start()) {
                values.push(([table.clone(), keys].concat(), value));
            }
        }
        Toml { values }
    }

    fn get(&self, path: &[&str]) -> Option<&str> {
        self.values
            .iter()
            .rev()
            .find(|(k, _)| k.len() == path.len() && k.iter().zip(path).all(|(a, b)| a == b))
            .map(|(_, v)| v.as_str())
    }
}

/// Dotted, possibly quoted, keys up to `end`; returns them and what follows `end`.
fn toml_keys(s: &str, end: char) -> (Vec<String>, &str) {
    let mut keys = Vec::new();
    let mut cur = String::new();
    let mut chars = s.char_indices().peekable();
    while let Some((i, c)) = chars.next() {
        match c {
            '"' | '\'' => {
                for (_, q) in chars.by_ref() {
                    if q == c {
                        break;
                    }
                    cur.push(q);
                }
            }
            '.' => keys.push(std::mem::take(&mut cur)),
            c if c == end => {
                keys.push(std::mem::take(&mut cur));
                let keys: Vec<String> = keys.into_iter().map(|k| k.trim().to_string()).collect();
                if keys.iter().any(String::is_empty) {
                    return (Vec::new(), "");
                }
                return (keys, &s[i + c.len_utf8()..]);
            }
            c if c.is_whitespace() => {}
            c => cur.push(c),
        }
    }
    (Vec::new(), "")
}

/// A basic ("…", with escapes) or literal ('…') TOML string at the start of `s`.
fn toml_string(s: &str) -> Option<String> {
    let mut chars = s.chars();
    let quote = chars.next().filter(|c| *c == '"' || *c == '\'')?;
    if s.starts_with("\"\"\"") || s.starts_with("'''") {
        return None;
    }
    let mut out = String::new();
    while let Some(c) = chars.next() {
        match c {
            c if c == quote => return Some(out),
            '\\' if quote == '"' => match chars.next()? {
                'n' => out.push('\n'),
                't' => out.push('\t'),
                other => out.push(other),
            },
            c => out.push(c),
        }
    }
    None
}

#[cfg(test)]
#[path = "model_tests.rs"]
mod tests;
