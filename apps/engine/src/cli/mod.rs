//! The `sotto` command: compile from a terminal, the daemon for the Mac app, the MCP server, and the
//! providers / config / cloud commands.

pub mod compile_cmd;
pub mod config;
pub mod daemon;
pub mod device;
pub mod mcp;
pub mod runtime;
pub mod statusline;
pub mod style;
pub mod terms;
pub mod usage;

use crate::contracts::ProviderInfo;
use crate::error::{Error, describe};
use crate::providers::catalog::spec;
use compile_cmd::{CompileFlags, run_compile, run_suggest};
use config::{config_path, get_setting, setting_patch};
use runtime::Runtime;
use serde_json::Value;
use std::collections::HashMap;
use std::io::{Read, Write};
use std::sync::{Arc, Mutex};
use style::{Style, is_tty};

/// Kept equal to apps/cli/package.json's version.
pub const VERSION: &str = env!("CARGO_PKG_VERSION");

fn help(config_path: &str) -> String {
    format!(
        r#"sotto {VERSION}: say what you want; get the prompt a specialist would write.

Usage
  sotto "make the room feel sunlit"         compile for the agent in this repo
  echo "…" | sotto                          read the request from stdin
  sotto compile "…" [options]
  sotto suggest "…" [options]               rewrite a typed prompt draft the way an expert would

Options
  --target <agent>    claude-code, codex, cursor, gemini-cli, other, or any catalog harness id
  --model <p/m>       compile with this model, e.g. ollama/qwen3:8b
  --learn             add a one-line gloss for each technical term
  --answer <text>     answer the clarifying question up front
  --json              print the full result as JSON
  --cwd <dir>         read context from another directory

Commands
  sotto providers [list]      what Sotto can use, and what auto picks
  sotto providers detect      probe this machine for local model servers
  sotto providers test [p/m]  make a real call to the compile model
  sotto config [get [key]]    show settings ({config_path})
  sotto config set <key> <v>  change a setting, e.g. compileModel ollama/qwen3:8b
  sotto cloud trial           get a free Sotto Cloud key for this machine
  sotto cloud status          plan, usage and devices for your Sotto Cloud key
  sotto daemon                JSON-RPC over stdio, for the Mac app
  sotto mcp                   MCP server; add to Claude Code: claude mcp add sotto -- sotto mcp

Keys come from OPENROUTER_API_KEY, ANTHROPIC_API_KEY, OPENAI_API_KEY, GROQ_API_KEY,
GEMINI_API_KEY or SOTTO_CLOUD_KEY (with SOTTO_CLOUD_URL). Sotto never saves keys.
"#
    )
}

#[derive(Debug, Default, PartialEq)]
pub struct Parsed {
    pub positional: Vec<String>,
    pub flags: HashMap<String, Option<String>>,
}

impl Parsed {
    fn value(&self, name: &str) -> Option<String> {
        self.flags.get(name).cloned().flatten()
    }
    fn on(&self, name: &str) -> bool {
        self.flags.contains_key(name)
    }
}

const VALUE_FLAGS: [&str; 4] = ["target", "model", "answer", "cwd"];
const BOOL_FLAGS: [&str; 4] = ["learn", "json", "help", "version"];

pub fn parse_args(argv: &[String]) -> Result<Parsed, Error> {
    let mut parsed = Parsed::default();
    let mut i = 0;
    while i < argv.len() {
        let arg = &argv[i];
        if arg == "--" {
            parsed.positional.extend(argv[i + 1..].iter().cloned());
            break;
        }
        if arg == "-h" {
            parsed.flags.insert("help".into(), None);
        } else if arg == "-v" {
            parsed.flags.insert("version".into(), None);
        } else if let Some(rest) = arg.strip_prefix("--") {
            let (name, inline) = match rest.split_once('=') {
                Some((n, v)) => (n, Some(v.to_string())),
                None => (rest, None),
            };
            if VALUE_FLAGS.contains(&name) {
                let value = match inline {
                    Some(v) => Some(v),
                    None => {
                        i += 1;
                        argv.get(i).cloned()
                    }
                };
                let Some(value) = value else {
                    return Err(Error::config(format!("--{name} needs a value."), "Run sotto --help."));
                };
                parsed.flags.insert(name.into(), Some(value));
            } else if BOOL_FLAGS.contains(&name) {
                parsed.flags.insert(name.into(), None);
            } else {
                return Err(Error::config(format!("Unknown option --{name}."), "Run sotto --help."));
            }
        } else {
            parsed.positional.push(arg.clone());
        }
        i += 1;
    }
    Ok(parsed)
}

fn out(text: &str) {
    let mut stdout = std::io::stdout().lock();
    let _ = stdout.write_all(text.as_bytes());
    let _ = stdout.flush();
}

/// Lines to stdout, one write each, so concurrent replies never interleave.
fn line_writer() -> Arc<dyn Fn(&str) + Send + Sync> {
    let lock = Arc::new(Mutex::new(()));
    Arc::new(move |line: &str| {
        let _guard = lock.lock().unwrap_or_else(|e| e.into_inner());
        out(&format!("{line}\n"));
    })
}

/// Runs the command and returns the process exit code.
pub fn main(argv: Vec<String>) -> i32 {
    match run(&argv) {
        Ok(code) => code,
        Err(error) => {
            let problem = describe(&error);
            eprintln!("{}\n{}", Style::for_fd(2).bold(&problem.message), problem.hint);
            if std::env::var("SOTTO_DEBUG").is_ok_and(|v| !v.is_empty()) {
                eprintln!("{error:?}");
            }
            if problem.kind == "cancelled" { 130 } else { 1 }
        }
    }
}

fn run(argv: &[String]) -> Result<i32, Error> {
    // Claude Code's status-line hook: before anything that could fail, and with the rest left unparsed.
    if argv.first().is_some_and(|a| a == "usage-statusline") {
        return Ok(statusline::hook(&argv[1..]));
    }
    let parsed = parse_args(argv)?;
    if parsed.on("version") {
        out(&format!("{VERSION}\n"));
        return Ok(0);
    }
    let env: HashMap<String, String> = std::env::vars().collect();
    let command = parsed.positional.first().map(String::as_str);
    let rest: Vec<String> = parsed.positional.iter().skip(1).cloned().collect();
    if parsed.on("help") || command == Some("help") {
        out(&help(&config_path(&env)));
        return Ok(0);
    }

    let runtime = Arc::new(Runtime::new(env, None)?);
    match command {
        Some("daemon") => {
            daemon::serve(runtime, std::io::stdin().lock(), line_writer());
            Ok(0)
        }
        Some("mcp") => {
            mcp::serve(runtime, std::io::stdin().lock(), line_writer());
            Ok(0)
        }
        Some("providers") => providers_command(&runtime, &rest),
        Some("config") => config_command(&runtime, &rest),
        Some("cloud") => cloud_command(&runtime, &rest, parsed.on("json")),
        _ => {
            let suggesting = command == Some("suggest");
            let words = if command == Some("compile") || suggesting { &rest } else { &parsed.positional };
            let mut utterance = crate::js::trim(&words.join(" ")).to_string();
            if utterance.is_empty() && !is_tty(0) {
                let mut input = String::new();
                let _ = std::io::stdin().read_to_string(&mut input);
                utterance = crate::js::trim(&input).to_string();
            }
            if utterance.is_empty() {
                out(&help(runtime.config_path()));
                return Ok(1);
            }
            let target = parsed.value("target");
            if let Some(t) = &target
                && crate::core::catalog::target_for(t).is_none()
            {
                return Err(Error::config(
                    format!("Unknown target \"{t}\"."),
                    "Use claude-code, codex, cursor, gemini-cli or other, or a harness id from catalog/targets.json.",
                ));
            }
            let cwd = parsed.value("cwd").unwrap_or_else(|| {
                std::env::current_dir().map(|d| d.to_string_lossy().into_owned()).unwrap_or_else(|_| ".".into())
            });
            let flags = CompileFlags {
                utterance,
                target,
                model: parsed.value("model"),
                learn: parsed.on("learn"),
                json: parsed.on("json"),
                answer: parsed.value("answer"),
                cwd,
            };
            if suggesting {
                return run_suggest(&runtime, &flags);
            }
            run_compile(&runtime, &flags)
        }
    }
}

fn providers_command(runtime: &Runtime, args: &[String]) -> Result<i32, Error> {
    let sub = args.first().map_or("list", String::as_str);
    let s = Style::for_fd(1);
    if sub == "list" || sub == "detect" {
        let list = if sub == "detect" { runtime.detect(true) } else { runtime.providers() };
        if list.is_empty() {
            out("No local model servers found. Start Ollama or LM Studio, or set a provider key.\n");
            return Ok(0);
        }
        for p in &list {
            out(&provider_line(p, s));
        }
        if sub == "list" {
            let auto = match runtime.resolve_llm(Some("auto")) {
                Ok((llm, _)) => crate::contracts::Llm::id(&llm),
                Err(error) => describe(&error).message,
            };
            let configured = runtime.get_config().compile_model;
            let arrow = if configured == "auto" { format!(" → {auto}") } else { String::new() };
            out(&format!("\n{}  {configured}{arrow}\n", s.dim("compile model")));
        }
        return Ok(0);
    }
    if sub == "test" {
        let target = args.get(1).cloned().unwrap_or_else(|| runtime.get_config().compile_model);
        let (llm, _) = runtime.resolve_llm(Some(&target))?;
        let id = crate::contracts::Llm::id(&llm);
        eprint!("{}", Style::for_fd(2).dim(&format!("Calling {id}…\n")));
        let (kind, model) = id.split_once('/').unwrap_or((&id, ""));
        let Some(kind) = crate::contracts::ProviderKind::parse(kind) else { return Ok(1) };
        let result = runtime.test_provider(kind, model);
        if result.ok {
            out(&format!("{id} works ({} ms)\n", result.ms));
        } else {
            out(&format!("{id} failed: {}\n", result.error.unwrap_or_default()));
        }
        return Ok(if result.ok { 0 } else { 1 });
    }
    Err(Error::config(
        format!("Unknown command \"providers {sub}\"."),
        "Use: sotto providers list | detect | test [provider/model]",
    ))
}

fn pad(text: &str, width: usize) -> String {
    let len = crate::js::len16(text);
    if len >= width { text.to_string() } else { format!("{text}{}", " ".repeat(width - len)) }
}

fn provider_line(p: &ProviderInfo, s: Style) -> String {
    let env_key = spec(p.kind).env_key;
    let state = if p.available {
        "ready".to_string()
    } else if p.local {
        "not running".to_string()
    } else if p.base_url.is_none() {
        "no address (SOTTO_CLOUD_URL)".to_string()
    } else if let Some(key) = env_key {
        format!("no key ({key})")
    } else {
        "not set up".to_string()
    };
    let models = if p.local && !p.models.is_empty() {
        let ids: Vec<&str> = p.models.iter().take(4).map(|m| m.id.as_str()).collect();
        s.dim(&format!("  {}{}", ids.join(", "), if p.models.len() > 4 { ", …" } else { "" }))
    } else {
        String::new()
    };
    let place = match (&p.base_url, p.local) {
        (Some(url), true) => s.dim(&format!("  {url}")),
        _ => String::new(),
    };
    let label = pad(&p.label, 26);
    format!(
        "{} {}{place}{models}\n",
        if p.available { s.bold(&label) } else { s.dim(&label) },
        if p.available { state } else { s.dim(&state) }
    )
}

fn config_command(runtime: &Runtime, args: &[String]) -> Result<i32, Error> {
    let sub = args.first().map_or("get", String::as_str);
    let key = args.get(1).map(String::as_str);
    match sub {
        "get" => {
            let shown = match key {
                Some(k) if !k.is_empty() => get_setting(&runtime.get_config(), k),
                _ => Some(runtime.get_config().to_value()),
            };
            let Some(shown) = shown else {
                return Err(Error::config(
                    format!("\"{}\" isn't a setting.", key.unwrap_or("")),
                    "Run: sotto config get",
                ));
            };
            let text = match &shown {
                Value::String(s) => s.clone(),
                other => serde_json::to_string_pretty(other).unwrap_or_default(),
            };
            out(&format!("{text}\n"));
            Ok(0)
        }
        "set" => {
            let value = args.get(2..).unwrap_or_default();
            let (Some(key), false) = (key.filter(|k| !k.is_empty()), value.is_empty()) else {
                return Err(Error::config("Give a setting and a value.", "Example: sotto config set learn true"));
            };
            let next = runtime.set_config(&setting_patch(&runtime.get_config(), key, &value.join(" "))?)?;
            let shown = get_setting(&next, key).map(|v| v.to_string()).unwrap_or_else(|| "undefined".into());
            out(&format!("{key} = {shown}\n"));
            Ok(0)
        }
        "path" => {
            out(&format!("{}\n", runtime.config_path()));
            Ok(0)
        }
        _ => Err(Error::config(
            format!("Unknown command \"config {sub}\"."),
            "Use: sotto config get [key] | set <key> <value> | path",
        )),
    }
}

fn cloud_command(runtime: &Runtime, args: &[String], json: bool) -> Result<i32, Error> {
    let sub = args.first().map_or("status", String::as_str);
    let s = Style::for_fd(2);
    if sub == "trial" {
        let (api_key, account) = runtime.cloud_trial()?;
        if json {
            let both = serde_json::json!({ "apiKey": api_key, "account": account });
            out(&format!("{}\n", serde_json::to_string_pretty(&both).unwrap_or_default()));
        } else {
            out(&format!("{api_key}\n"));
        }
        let usage = &account["usage"];
        let quota = if usage["compiles"]["limit"].is_null() {
            "Pro".to_string()
        } else {
            let transcriptions = match &usage["transcriptions"]["limit"] {
                Value::Null => "unlimited".to_string(),
                n => n.to_string(),
            };
            format!("{} compiles and {transcriptions} transcriptions a week", usage["compiles"]["limit"])
        };
        eprint!(
            "{}\nSotto never saves keys: add export SOTTO_CLOUD_KEY=<the key above> to your shell profile.\n{}\n",
            s.bold(&format!("Sotto Cloud key for this machine ({quota}).")),
            s.dim("Running this again replaces the key; your usage carries over.")
        );
        return Ok(0);
    }
    if sub == "status" {
        let account = runtime.cloud_account()?;
        if json {
            out(&format!("{}\n", serde_json::to_string_pretty(&account).unwrap_or_default()));
            return Ok(0);
        }
        let o = Style::for_fd(1);
        let usage = |u: &Value| match &u["limit"] {
            Value::Null => format!("{} this week", u["used"]),
            limit => format!("{} of {limit} this week", u["used"]),
        };
        let text = |v: &Value| v.as_str().unwrap_or("").to_string();
        let mut lines = vec![
            ("plan", if account["plan"] == "pro" { "Pro".to_string() } else { "Free".to_string() }),
            ("compiles", usage(&account["usage"]["compiles"])),
            ("transcriptions", usage(&account["usage"]["transcriptions"])),
            ("resets", format_date(&text(&account["usage"]["resetsAt"]))),
            ("devices", format!("{} of {}", account["devices"].as_array().map_or(0, Vec::len), account["deviceLimit"])),
        ];
        let fair = &account["usage"]["fairUsePerDay"];
        if fair.as_f64().is_some_and(|f| f != 0.0) {
            lines.push(("fair use", format!("{fair} requests a day")));
        }
        if let Some(sub) = account["subscription"].as_object() {
            let end = sub.get("currentPeriodEnd").and_then(Value::as_str).filter(|e| !e.is_empty());
            let until = end.map(|e| format!(", until {}", format_date(e))).unwrap_or_default();
            lines.push(("subscription", format!("{}{until}", sub.get("status").and_then(Value::as_str).unwrap_or(""))));
        }
        for (label, value) in lines {
            out(&format!("{} {value}\n", o.dim(&pad(label, 15))));
        }
        return Ok(0);
    }
    Err(Error::config(format!("Unknown command \"cloud {sub}\"."), "Use: sotto cloud trial | status"))
}

fn format_date(iso: &str) -> String {
    match crate::js::parse_iso(iso) {
        Some(ms) => crate::js::en_gb_short(ms, 0, "UTC"),
        None => iso.to_string(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn args(list: &[&str]) -> Vec<String> {
        list.iter().map(|s| s.to_string()).collect()
    }

    #[test]
    fn flags_with_inline_or_separate_values_booleans_and_double_dash() {
        let parsed =
            parse_args(&args(&["compile", "make", "it", "--target=codex", "--model", "ollama/qwen3:8b", "--json"]))
                .unwrap();
        assert_eq!(parsed.positional, ["compile", "make", "it"]);
        assert_eq!(parsed.value("target").as_deref(), Some("codex"));
        assert_eq!(parsed.value("model").as_deref(), Some("ollama/qwen3:8b"));
        assert!(parsed.on("json"));
        assert_eq!(
            parse_args(&args(&["--", "--learn", "is", "a", "word"])).unwrap().positional,
            ["--learn", "is", "a", "word"]
        );
        assert_eq!(parse_args(&args(&["--colour"])).unwrap_err().message(), "Unknown option --colour.");
        assert_eq!(parse_args(&args(&["--model"])).unwrap_err().message(), "--model needs a value.");
    }
}
