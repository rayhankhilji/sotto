//! Claude Code's status line, routed through Sotto: Claude Code pipes each status-line payload (with the plan's
//! rate limits) to `sotto usage-statusline -- <previous command>`, which keeps the limit numbers and hands the
//! payload on to the user's own status line. Installing edits Claude Code's settings.json, only when the user
//! asks: a backup next to it, the previous value kept so uninstalling puts it back exactly.

use super::config::{config_path, home, write_json_atomic};
use super::usage::usage_dir;
use crate::error::Error;
use serde_json::{Map, Value, json};
use std::collections::HashMap;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

const HOOK: &str = "usage-statusline";
/// What was in settings.json before Sotto's status line, for uninstall.
const PREVIOUS_FILE: &str = "claude-statusline-previous.json";

pub struct Paths {
    /// Claude Code's settings.json.
    pub settings: PathBuf,
    /// Sotto's own record of the status line it replaced.
    pub previous: PathBuf,
    /// Passed on in the command when Sotto runs from a non-default config dir, so the capture lands where the
    /// daemon reads it.
    pub config_dir: Option<String>,
}

impl Paths {
    pub fn for_env(env: &HashMap<String, String>, config_path: &str) -> Self {
        let claude = env
            .get("CLAUDE_CONFIG_DIR")
            .and_then(|dirs| dirs.split(',').map(str::trim).find(|d| !d.is_empty()))
            .map(PathBuf::from)
            .unwrap_or_else(|| Path::new(&home(env)).join(".claude"));
        Paths {
            settings: claude.join("settings.json"),
            previous: usage_dir(config_path).join(PREVIOUS_FILE),
            config_dir: env.get("SOTTO_CONFIG_DIR").filter(|d| !d.is_empty()).cloned(),
        }
    }
}

/// This binary, as Claude Code should run it.
pub fn own_path() -> String {
    std::env::current_exe().map(|p| p.to_string_lossy().into_owned()).unwrap_or_else(|_| "sotto".into())
}

/// A word the shell reads back unchanged.
fn quote(word: &str) -> String {
    let plain = |c: char| c.is_ascii_alphanumeric() || "_./:@%+=,-".contains(c);
    if !word.is_empty() && word.chars().all(plain) {
        word.to_string()
    } else {
        format!("'{}'", word.replace('\'', r"'\''"))
    }
}

/// The inverse of `quote`, for a command Sotto wrote.
fn unquote(word: &str) -> Option<String> {
    let mut out = String::new();
    let mut chars = word.chars();
    while let Some(c) = chars.next() {
        match c {
            '\'' => loop {
                match chars.next()? {
                    '\'' => break,
                    c => out.push(c),
                }
            },
            '\\' => out.push(chars.next()?),
            c if c.is_whitespace() => return None,
            c => out.push(c),
        }
    }
    Some(out)
}

fn is_ours(status_line: Option<&Value>) -> bool {
    status_line.and_then(|s| s.get("command")).and_then(Value::as_str).is_some_and(|c| c.contains(HOOK))
}

fn command_of(status_line: &Value) -> Option<&str> {
    match status_line.get("type").and_then(Value::as_str) {
        Some("command") | None => status_line.get("command").and_then(Value::as_str).filter(|c| !c.trim().is_empty()),
        Some(_) => None,
    }
}

fn read_settings(path: &Path) -> Result<(Map<String, Value>, bool), Error> {
    let text = match std::fs::read_to_string(path) {
        Ok(text) => text,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok((Map::new(), false)),
        Err(e) => return Err(e.into()),
    };
    match serde_json::from_str::<Value>(&text) {
        Ok(Value::Object(map)) => Ok((map, true)),
        _ => Err(Error::config(
            format!("Claude Code's settings ({}) aren't valid JSON.", path.display()),
            "Fix the file, then try again. Sotto left it as it was.",
        )),
    }
}

/// Atomic, keeping the file's permissions (it can hold keys) and any symlink to it; the old file is kept
/// as settings.json.sotto-backup.
fn write_settings(path: &Path, settings: &Map<String, Value>, existed: bool) -> Result<(), Error> {
    let real = if existed { std::fs::canonicalize(path)? } else { path.to_path_buf() };
    let dir = real.parent().map(Path::to_path_buf).unwrap_or_else(|| PathBuf::from("."));
    std::fs::create_dir_all(&dir)?;
    let name = real.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_else(|| "settings.json".into());
    if existed {
        std::fs::copy(&real, dir.join(format!("{name}.sotto-backup")))?;
    }
    let temp = dir.join(format!("{name}.{}.tmp", std::process::id()));
    let text = serde_json::to_string_pretty(settings).map_err(|e| Error::Other(e.to_string()))?;
    std::fs::write(&temp, format!("{text}\n"))?;
    if existed {
        std::fs::set_permissions(&temp, std::fs::metadata(&real)?.permissions())?;
    }
    std::fs::rename(&temp, &real)?;
    Ok(())
}

/// The status line Sotto replaced: `Some(None)` when there was none, `None` when Sotto has no record.
fn read_previous(paths: &Paths) -> Option<Option<Value>> {
    let text = std::fs::read_to_string(&paths.previous).ok()?;
    let record: Value = serde_json::from_str(&text).ok()?;
    if record.get("settingsPath").and_then(Value::as_str) != Some(&paths.settings.to_string_lossy()) {
        return None;
    }
    Some(record.get("previous").cloned())
}

/// Without a record, the previous command is read back out of Sotto's own command.
fn previous_from_command(status_line: &Value) -> Option<Value> {
    let command = status_line.get("command").and_then(Value::as_str)?;
    let (_, tail) = command.split_once(&format!(" {HOOK} -- "))?;
    Some(json!({ "type": "command", "command": unquote(tail.trim())? }))
}

fn state(paths: &Paths, installed: bool, changed: Option<bool>) -> Value {
    let mut out = json!({ "installed": installed, "settingsPath": paths.settings.to_string_lossy() });
    if let Some(changed) = changed {
        out["changed"] = json!(changed);
    }
    out
}

pub fn status(paths: &Paths) -> Result<Value, Error> {
    let (settings, _) = read_settings(&paths.settings)?;
    Ok(state(paths, is_ours(settings.get("statusLine")), None))
}

/// Route Claude Code's status line through `<exe> usage-statusline`, chaining to whatever command was there.
/// Calling it again changes nothing (or only updates the path to this binary).
pub fn install(paths: &Paths, exe: &str) -> Result<Value, Error> {
    let (mut settings, existed) = read_settings(&paths.settings)?;
    let current = settings.get("statusLine").cloned();
    let previous = if is_ours(current.as_ref()) {
        read_previous(paths).unwrap_or_else(|| current.as_ref().and_then(previous_from_command))
    } else {
        let mut record = Map::new();
        record.insert("settingsPath".into(), json!(paths.settings.to_string_lossy()));
        if let Some(value) = &current {
            record.insert("previous".into(), value.clone());
        }
        write_json_atomic(&paths.previous.to_string_lossy(), &record)?;
        current.clone()
    };
    let env = paths.config_dir.as_deref().map(|d| format!("SOTTO_CONFIG_DIR={} ", quote(d))).unwrap_or_default();
    let mut command = format!("{env}{} {HOOK}", quote(exe));
    if let Some(chained) = previous.as_ref().and_then(command_of) {
        command.push_str(&format!(" -- {}", quote(chained)));
    }
    // Keep the user's other status-line options (padding) as they were.
    let mut next = match &previous {
        Some(Value::Object(map)) => map.clone(),
        _ => Map::new(),
    };
    next.insert("type".into(), json!("command"));
    next.insert("command".into(), json!(command));
    let next = Value::Object(next);
    if current.as_ref() == Some(&next) {
        return Ok(state(paths, true, Some(false)));
    }
    settings.insert("statusLine".into(), next);
    write_settings(&paths.settings, &settings, existed)?;
    Ok(state(paths, true, Some(true)))
}

/// Put back the status line Sotto replaced. A status line the user changed since is left alone.
pub fn uninstall(paths: &Paths) -> Result<Value, Error> {
    let (mut settings, existed) = read_settings(&paths.settings)?;
    let current = settings.get("statusLine").cloned();
    if !is_ours(current.as_ref()) {
        let _ = std::fs::remove_file(&paths.previous);
        return Ok(state(paths, false, Some(false)));
    }
    let previous = read_previous(paths).unwrap_or_else(|| current.as_ref().and_then(previous_from_command));
    match previous {
        Some(value) => {
            settings.insert("statusLine".into(), value);
        }
        None => {
            settings.shift_remove("statusLine");
        }
    }
    write_settings(&paths.settings, &settings, existed)?;
    let _ = std::fs::remove_file(&paths.previous);
    Ok(state(paths, false, Some(true)))
}

/// `sotto usage-statusline [-- <previous command>]`: what Claude Code runs. Keeps the plan limits from the
/// payload on stdin, then runs the user's own status-line command with the same payload and prints its output.
/// Never fails the status line over Sotto's part.
pub fn hook(args: &[String]) -> i32 {
    let mut payload = Vec::new();
    let _ = std::io::stdin().read_to_end(&mut payload);
    let env: HashMap<String, String> = std::env::vars().collect();
    let dir = usage_dir(&config_path(&env));
    let _ = sotto_usage::capture_statusline(&payload, &dir, crate::js::now_ms());
    let _ = crate::context::model::capture_statusline(&payload, &dir, crate::js::now_ms());
    let command: Vec<&String> = args.iter().skip_while(|a| *a != "--").skip(1).collect();
    let mut child = match command.as_slice() {
        [] => return 0,
        // Sotto writes the previous command as one word, as the shell command Claude Code would have run.
        [one] => {
            let mut c = Command::new("/bin/sh");
            c.arg("-c").arg(one);
            c
        }
        [program, rest @ ..] => {
            let mut c = Command::new(program);
            c.args(rest);
            c
        }
    };
    let Ok(mut child) = child.stdin(Stdio::piped()).spawn() else {
        eprintln!(
            "sotto usage-statusline: couldn't run {}",
            command.iter().map(|s| s.as_str()).collect::<Vec<_>>().join(" ")
        );
        return 1;
    };
    if let Some(mut stdin) = child.stdin.take() {
        let _ = stdin.write_all(&payload);
    }
    child.wait().ok().and_then(|s| s.code()).unwrap_or(1)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sandbox(name: &str) -> (PathBuf, Paths) {
        let home = std::env::temp_dir().join(format!("sotto-statusline-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&home);
        std::fs::create_dir_all(home.join(".claude")).unwrap();
        let env = HashMap::from([("HOME".to_string(), home.to_string_lossy().into_owned())]);
        let config = home.join(".config/sotto/config.json");
        let paths = Paths::for_env(&env, &config.to_string_lossy());
        (home, paths)
    }

    fn settings(paths: &Paths) -> Value {
        serde_json::from_str(&std::fs::read_to_string(&paths.settings).unwrap()).unwrap()
    }

    const EXE: &str = "/Applications/Sotto.app/Contents/MacOS/sotto";

    #[test]
    fn install_chains_the_previous_command_and_uninstall_restores_it_exactly() {
        let (home, paths) = sandbox("chain");
        let original = "{\n  \"model\": \"opus\",\n  \"statusLine\": {\n    \"type\": \"command\",\n    \"command\": \"~/bin/line.sh --short 'a b'\",\n    \"padding\": 0\n  },\n  \"env\": {\n    \"KEY\": \"x\"\n  }\n}\n";
        std::fs::write(&paths.settings, original).unwrap();
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            std::fs::set_permissions(&paths.settings, std::fs::Permissions::from_mode(0o600)).unwrap();
        }
        assert_eq!(status(&paths).unwrap()["installed"], false);

        let first = install(&paths, EXE).unwrap();
        assert_eq!(first["changed"], true);
        let line = &settings(&paths)["statusLine"];
        assert_eq!(line["command"], format!("{EXE} usage-statusline -- '~/bin/line.sh --short '\\''a b'\\'''"));
        assert_eq!(line["padding"], 0);
        assert_eq!(settings(&paths)["env"]["KEY"], "x");
        let backup = home.join(".claude/settings.json.sotto-backup");
        assert_eq!(std::fs::read_to_string(&backup).unwrap(), original);
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let mode = std::fs::metadata(&paths.settings).unwrap().permissions().mode();
            assert_eq!(mode & 0o777, 0o600);
        }
        assert_eq!(status(&paths).unwrap()["installed"], true);

        let again = install(&paths, EXE).unwrap();
        assert_eq!(again["changed"], false);

        let off = uninstall(&paths).unwrap();
        assert_eq!(off["changed"], true);
        assert_eq!(std::fs::read_to_string(&paths.settings).unwrap(), original);
        assert!(!paths.previous.exists());
        assert_eq!(uninstall(&paths).unwrap()["changed"], false);
        let _ = std::fs::remove_dir_all(home);
    }

    #[test]
    fn with_no_status_line_before_uninstall_removes_it_and_a_missing_file_is_created() {
        let (home, paths) = sandbox("none");
        install(&paths, "/opt/my sotto/sotto").unwrap();
        assert_eq!(settings(&paths)["statusLine"]["command"], "'/opt/my sotto/sotto' usage-statusline");
        uninstall(&paths).unwrap();
        assert_eq!(settings(&paths), json!({}));

        std::fs::write(&paths.settings, "{\"statusLine\": {\"type\": \"command\", \"command\": \"echo hi\"}}").unwrap();
        install(&paths, EXE).unwrap();
        // Sotto's record lost: the previous command is read back from Sotto's own command.
        std::fs::remove_file(&paths.previous).unwrap();
        uninstall(&paths).unwrap();
        assert_eq!(settings(&paths)["statusLine"], json!({ "type": "command", "command": "echo hi" }));
        let _ = std::fs::remove_dir_all(home);
    }

    #[test]
    fn a_status_line_the_user_changed_is_left_alone_and_broken_settings_are_not_touched() {
        let (home, paths) = sandbox("changed");
        install(&paths, EXE).unwrap();
        let mine = json!({ "statusLine": { "type": "command", "command": "my-own-line" } });
        std::fs::write(&paths.settings, mine.to_string()).unwrap();
        assert_eq!(uninstall(&paths).unwrap()["changed"], false);
        assert_eq!(settings(&paths), mine);

        std::fs::write(&paths.settings, "{ nope").unwrap();
        let error = install(&paths, EXE).unwrap_err();
        assert!(error.message().contains("aren't valid JSON"));
        assert_eq!(std::fs::read_to_string(&paths.settings).unwrap(), "{ nope");
        let _ = std::fs::remove_dir_all(home);
    }

    #[test]
    fn quoting_round_trips() {
        for word in ["plain", "~/x.sh --flag 'q'", "it's", "a\"b $HOME", ""] {
            assert_eq!(unquote(&quote(word)).as_deref(), Some(word), "{word}");
        }
    }
}
