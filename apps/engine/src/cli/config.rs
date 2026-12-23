//! config.json: where it lives, how it loads, and how untrusted patches (the app, `sotto config set`) are
//! validated field by field.

use crate::contracts::{AgentKind, AgentPrefs, ProviderKind, Target, Vocabulary};
use crate::error::Error;
use crate::js;
use indexmap::IndexMap;
use serde::Serialize;
use serde_json::{Map, Value, json};
use std::collections::HashMap;

/// SottoConfig as loaded: `endpoints` is always present (empty when nothing is overridden).
#[derive(Serialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct LocalConfig {
    pub compile_model: String,
    pub provider_order: Vec<ProviderKind>,
    pub learn: bool,
    /// "upgrade": write prompts in the field's precise vocabulary and record each replacement; "keep": keep the
    /// speaker's wording.
    pub vocabulary: Vocabulary,
    pub default_target: Target,
    pub read_sessions: bool,
    #[serde(rename = "readGitHub")]
    pub read_github: bool,
    /// Remember each compile's request per project (local only) and put the latest in the pack.
    pub memory: bool,
    pub endpoints: IndexMap<String, String>,
    /// Per-agent preferences, kept in the order they were set.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub agents: Option<IndexMap<String, Map<String, Value>>>,
    /// The Usage page's settings. Absent or empty means the defaults.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub usage: Option<UsageSettings>,
}

#[derive(Serialize, Clone, Debug, Default, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct UsageSettings {
    /// Opt-in: read Claude's plan limits with Claude Code's own sign-in (apps/usage/RPC.md). Default off.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub claude_limits_check: Option<bool>,
}

impl Default for LocalConfig {
    fn default() -> Self {
        LocalConfig {
            compile_model: "auto".into(),
            provider_order: Vec::new(),
            learn: false,
            vocabulary: Vocabulary::Upgrade,
            default_target: Target::agent(AgentKind::ClaudeCode),
            read_sessions: true,
            read_github: true,
            memory: true,
            endpoints: IndexMap::new(),
            agents: None,
            usage: None,
        }
    }
}

impl LocalConfig {
    pub fn to_value(&self) -> Value {
        serde_json::to_value(self).unwrap_or(Value::Null)
    }

    pub fn endpoints(&self) -> HashMap<ProviderKind, String> {
        self.endpoints.iter().filter_map(|(k, v)| ProviderKind::parse(k).map(|k| (k, v.clone()))).collect()
    }

    /// The prompt preferences set for an agent; Sotto's defaults when none are.
    /// The vocabulary setting is global; it rides along in the prefs the compiler reads.
    pub fn prefs(&self, agent: AgentKind) -> AgentPrefs {
        let prefs: AgentPrefs = self
            .agents
            .as_ref()
            .and_then(|a| a.get(agent.as_str()))
            .and_then(|p| serde_json::from_value(Value::Object(p.clone())).ok())
            .unwrap_or_default();
        AgentPrefs { vocabulary: Some(self.vocabulary), ..prefs }
    }

    pub fn claude_limits_check(&self) -> bool {
        self.usage.as_ref().and_then(|u| u.claude_limits_check).unwrap_or(false)
    }
}

const AGENTS: [&str; 5] = ["claude-code", "codex", "cursor", "gemini-cli", "other"];

pub fn config_path(env: &HashMap<String, String>) -> String {
    if let Some(dir) = env.get("SOTTO_CONFIG_DIR").filter(|d| !d.is_empty()) {
        return crate::context::fs::join(&[dir, "config.json"]);
    }
    let base = env
        .get("XDG_CONFIG_HOME")
        .filter(|d| !d.is_empty())
        .cloned()
        .unwrap_or_else(|| crate::context::fs::join(&[&home(env), ".config"]));
    crate::context::fs::join(&[&base, "sotto", "config.json"])
}

pub fn home(env: &HashMap<String, String>) -> String {
    env.get("HOME").filter(|h| !h.is_empty()).cloned().unwrap_or_else(|| "/".into())
}

/// Missing file → defaults. A broken file is an error with the path, not a silent reset.
pub fn load_config(path: &str) -> Result<LocalConfig, Error> {
    let text = match std::fs::read_to_string(path) {
        Ok(text) => text,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(LocalConfig::default()),
        Err(e) => return Err(e.into()),
    };
    let raw: Value = serde_json::from_str(&text).map_err(|_| {
        Error::config(format!("{path} isn't valid JSON."), "Fix the file, or delete it to start from defaults.")
    })?;
    apply_patch(&LocalConfig::default(), &raw, path)
}

/// Atomic write (temp file + rename) so a crash never leaves half a config.
pub fn write_json_atomic(path: &str, value: &impl Serialize) -> Result<(), Error> {
    let dir = crate::context::fs::dirname(path);
    std::fs::create_dir_all(&dir)?;
    let temp = format!("{path}.{}.tmp", std::process::id());
    let text = serde_json::to_string_pretty(value).map_err(|e| Error::Other(e.to_string()))?;
    std::fs::write(&temp, format!("{text}\n"))?;
    std::fs::rename(&temp, path)?;
    Ok(())
}

pub fn save_config(config: &LocalConfig, path: &str) -> Result<(), Error> {
    write_json_atomic(path, config)
}

fn stringify(value: &Value) -> String {
    serde_json::to_string(value).unwrap_or_default()
}

/// Validate an untrusted partial config field by field; unknown keys are rejected so typos surface.
pub fn apply_patch(base: &LocalConfig, patch: &Value, source: &str) -> Result<LocalConfig, Error> {
    let Value::Object(patch) = patch else {
        return Err(Error::config(format!("{source} must be a JSON object."), r#"Example: {"compileModel": "auto"}"#));
    };
    let mut next = base.clone();
    for (key, value) in patch {
        let bad = |expected: &str| {
            Error::config(format!("{source}: {key} must be {expected}."), format!("Got {}.", stringify(value)))
        };
        match key.as_str() {
            "compileModel" => {
                let expected = r#""auto" or "<provider>/<model>""#;
                let Some(model) = value.as_str().filter(|v| !js::trim(v).is_empty()) else { return Err(bad(expected)) };
                let provider = model.split('/').next().unwrap_or("");
                if model != "auto" && ProviderKind::parse(provider).is_none() {
                    return Err(bad(expected));
                }
                next.compile_model = js::trim(model).to_string();
            }
            "providerOrder" => {
                let kinds: Option<Vec<ProviderKind>> = value
                    .as_array()
                    .and_then(|list| list.iter().map(|v| v.as_str().and_then(ProviderKind::parse)).collect());
                next.provider_order = kinds.ok_or_else(|| bad("a list of provider names"))?;
            }
            "learn" | "readSessions" | "readGitHub" | "memory" => {
                let flag = value.as_bool().ok_or_else(|| bad("true or false"))?;
                match key.as_str() {
                    "learn" => next.learn = flag,
                    "readSessions" => next.read_sessions = flag,
                    "memory" => next.memory = flag,
                    _ => next.read_github = flag,
                }
            }
            "vocabulary" => {
                next.vocabulary =
                    value.as_str().and_then(Vocabulary::parse).ok_or_else(|| bad(r#""upgrade" or "keep""#))?;
            }
            "defaultTarget" => next.default_target = parse_target(value, &bad)?,
            "endpoints" => {
                let Value::Object(map) = value else { return Err(bad("an object of provider → URL")) };
                for (kind, url) in map {
                    if ProviderKind::parse(kind).is_none() {
                        return Err(bad(&format!("keyed by provider names ({kind} isn't one)")));
                    }
                    match url {
                        Value::Null => {
                            next.endpoints.shift_remove(kind);
                        }
                        Value::String(u) if u.is_empty() => {
                            next.endpoints.shift_remove(kind);
                        }
                        Value::String(u) if js::re(r"^https?://[^\s]+$").is_match(u) => {
                            next.endpoints.insert(kind.clone(), u.trim_end_matches('/').to_string());
                        }
                        _ => return Err(bad("http(s) URLs")),
                    }
                }
            }
            "agents" => {
                let agents = parse_agents(base.agents.as_ref(), value, &bad)?;
                next.agents = if agents.is_empty() { None } else { Some(agents) };
            }
            "usage" => {
                let shape = "an object like { claudeLimitsCheck: true | false }";
                let check = match value {
                    Value::Null => None,
                    Value::Object(fields) => {
                        let mut check = base.usage.as_ref().and_then(|u| u.claude_limits_check);
                        for (field, v) in fields {
                            match (field.as_str(), v) {
                                ("claudeLimitsCheck", Value::Null) => check = None,
                                ("claudeLimitsCheck", Value::Bool(on)) => check = Some(*on),
                                ("claudeLimitsCheck", _) => {
                                    return Err(bad(&format!(
                                        "{shape}; usage.claudeLimitsCheck must be true or false"
                                    )));
                                }
                                _ => return Err(bad(&format!("{shape}; usage.{field} isn't a setting"))),
                            }
                        }
                        check
                    }
                    _ => return Err(bad(shape)),
                };
                next.usage = check.map(|on| UsageSettings { claude_limits_check: Some(on) });
            }
            _ => {
                return Err(Error::config(
                    format!("{source}: unknown setting \"{key}\"."),
                    "Settings: compileModel, providerOrder, learn, vocabulary, defaultTarget, readSessions, readGitHub, memory, endpoints, agents, usage.",
                ));
            }
        }
    }
    Ok(next)
}

const PREF_FLAGS: [&str; 3] = ["askQuestion", "doneWhen", "keepVerbatim"];

/// Per-agent prompt preferences, merged into what is set: `{ codex: { doneWhen: false } }` changes one
/// flag, a null field clears it back to the default, a null agent clears all of that agent's.
fn parse_agents(
    base: Option<&IndexMap<String, Map<String, Value>>>,
    value: &Value,
    bad: &dyn Fn(&str) -> Error,
) -> Result<IndexMap<String, Map<String, Value>>, Error> {
    let shape = format!("an object of agent → {{ {}: true | false, model: string }}", PREF_FLAGS.join(", "));
    let Value::Object(patch) = value else { return Err(bad(&shape)) };
    let mut next = base.cloned().unwrap_or_default();
    for (agent, agent_patch) in patch {
        if !AGENTS.contains(&agent.as_str()) {
            return Err(bad(&format!("keyed by agents: {} ({agent} isn't one)", AGENTS.join(", "))));
        }
        let fields = match agent_patch {
            Value::Null => {
                next.shift_remove(agent);
                continue;
            }
            Value::Object(fields) => fields,
            _ => return Err(bad(&shape)),
        };
        let mut prefs = next.get(agent).cloned().unwrap_or_default();
        for (field, v) in fields {
            if v.is_null() {
                prefs.shift_remove(field);
            } else if PREF_FLAGS.contains(&field.as_str()) {
                if !v.is_boolean() {
                    return Err(bad(&format!("{shape}; {agent}.{field} must be true or false")));
                }
                prefs.insert(field.clone(), v.clone());
            } else if field == "model" {
                let Some(model) = v.as_str() else {
                    return Err(bad(&format!("{shape}; {agent}.model must be a string")));
                };
                if js::trim(model).is_empty() {
                    prefs.shift_remove("model");
                } else {
                    prefs.insert("model".into(), json!(js::trim(model)));
                }
            } else {
                return Err(bad(&format!("{shape}; {agent}.{field} isn't a preference")));
            }
        }
        if prefs.is_empty() {
            next.shift_remove(agent);
        } else {
            next.insert(agent.clone(), prefs);
        }
    }
    Ok(next)
}

fn parse_target(value: &Value, bad: &dyn Fn(&str) -> Error) -> Result<Target, Error> {
    let value = match value {
        Value::String(s) => json!({ "agent": s }),
        other => other.clone(),
    };
    let Value::Object(map) = &value else {
        return Err(bad(&format!("{{ \"agent\": {} }}", AGENTS.join(" | "))));
    };
    let agent = map
        .get("agent")
        .and_then(Value::as_str)
        .and_then(AgentKind::parse)
        .ok_or_else(|| bad(&format!("an agent: {}", AGENTS.join(", "))))?;
    let text = |k: &str| map.get(k).and_then(Value::as_str).filter(|m| !m.is_empty()).map(String::from);
    Ok(Target { agent, model: text("model"), harness: text("harness"), work_type: text("workType") })
}

/// Read one setting by dotted path ("endpoints.ollama", "defaultTarget.agent").
pub fn get_setting(config: &LocalConfig, path: &str) -> Option<Value> {
    let mut value = config.to_value();
    for part in path.split('.') {
        value = match value {
            Value::Object(mut map) => map.shift_remove(part)?,
            Value::Array(list) => part.parse::<usize>().ok().and_then(|i| list.into_iter().nth(i))?,
            _ => return None,
        };
    }
    Some(value)
}

/// Turn `sotto config set <path> <value>` into a patch. Values parse as JSON when they can
/// (true, ["ollama"], {"agent":"codex"}), else stay strings; lists also accept "a,b".
pub fn setting_patch(config: &LocalConfig, path: &str, raw: &str) -> Result<Value, Error> {
    let value = match serde_json::from_str::<Value>(raw) {
        Ok(v) => v,
        Err(_) if path == "providerOrder" => {
            Value::Array(raw.split(',').map(js::trim).filter(|s| !s.is_empty()).map(|s| json!(s)).collect())
        }
        Err(_) => json!(raw),
    };
    let parts: Vec<&str> = path.split('.').collect();
    let (head, rest) = (parts[0], &parts[1..]);
    if head.is_empty() {
        return Err(Error::config("Name a setting.", "Example: sotto config set compileModel auto"));
    }
    if rest.is_empty() {
        return Ok(Value::Object(Map::from_iter([(head.to_string(), value)])));
    }
    if head == "endpoints" && rest.len() == 1 {
        return Ok(json!({ "endpoints": { rest[0]: value } }));
    }
    if head == "usage" && rest.len() == 1 {
        return Ok(json!({ "usage": { rest[0]: value } }));
    }
    if head == "agents" && (rest.len() == 1 || rest.len() == 2) {
        let inner = if rest.len() == 2 { json!({ rest[1]: value }) } else { value };
        return Ok(json!({ "agents": { rest[0]: inner } }));
    }
    if head == "defaultTarget" && rest.len() == 1 {
        let mut target = serde_json::to_value(&config.default_target).unwrap_or_default();
        if let Value::Object(map) = &mut target {
            map.insert(rest[0].to_string(), value);
        }
        return Ok(json!({ "defaultTarget": target }));
    }
    Err(Error::config(format!("\"{path}\" isn't a setting."), "Run: sotto config get"))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn message(result: Result<LocalConfig, Error>) -> String {
        result.unwrap_err().message()
    }

    #[test]
    fn patches_are_validated_field_by_field() {
        let next = apply_patch(
            &LocalConfig::default(),
            &json!({
                "compileModel": "ollama/qwen3:8b",
                "providerOrder": ["ollama", "openrouter"],
                "endpoints": { "openai-compatible": "http://box:8080/v1/" },
            }),
            "config",
        )
        .unwrap();
        assert_eq!(next.compile_model, "ollama/qwen3:8b");
        assert_eq!(
            serde_json::to_value(&next.endpoints).unwrap(),
            json!({ "openai-compatible": "http://box:8080/v1" })
        );
        let base = LocalConfig::default();
        assert!(
            message(apply_patch(&base, &json!({ "compileModle": "auto" }), "config"))
                .contains(r#"unknown setting "compileModle""#)
        );
        assert!(matches!(
            apply_patch(&base, &json!({ "providerOrder": ["mistral"] }), "config"),
            Err(Error::Config { .. })
        ));
        assert!(
            message(apply_patch(&base, &json!({ "endpoints": { "ollama": "ftp://x" } }), "config"))
                .contains("http(s) URLs")
        );
        let cleared = apply_patch(&next, &json!({ "endpoints": { "openai-compatible": "" } }), "config").unwrap();
        assert!(cleared.endpoints.is_empty());
    }

    #[test]
    fn set_style_values_parse_as_json_lists_accept_commas_sub_keys_merge() {
        let base = LocalConfig::default();
        assert_eq!(setting_patch(&base, "learn", "true").unwrap(), json!({ "learn": true }));
        assert_eq!(
            setting_patch(&base, "providerOrder", "ollama, groq").unwrap(),
            json!({ "providerOrder": ["ollama", "groq"] })
        );
        assert_eq!(
            setting_patch(&base, "endpoints.ollama", "http://mac-mini:11434").unwrap(),
            json!({ "endpoints": { "ollama": "http://mac-mini:11434" } })
        );
        let codex = LocalConfig { default_target: Target::agent(AgentKind::Codex), ..base };
        assert_eq!(
            setting_patch(&codex, "defaultTarget.model", "gpt-6.2-sol").unwrap(),
            json!({ "defaultTarget": { "agent": "codex", "model": "gpt-6.2-sol" } })
        );
    }

    #[test]
    fn agents_merge_and_clear() {
        let base = LocalConfig::default();
        let one = apply_patch(&base, &json!({ "agents": { "codex": { "doneWhen": false, "model": " gpt " } } }), "c")
            .unwrap();
        assert_eq!(
            serde_json::to_value(&one.agents).unwrap(),
            json!({ "codex": { "doneWhen": false, "model": "gpt" } })
        );
        assert_eq!(one.prefs(AgentKind::Codex).done_when, Some(false));
        let cleared = apply_patch(&one, &json!({ "agents": { "codex": null } }), "c").unwrap();
        assert_eq!(cleared.agents, None);
    }

    #[test]
    fn vocabulary_upgrades_by_default_and_can_be_kept() {
        let base = LocalConfig::default();
        assert_eq!(base.to_value()["vocabulary"], json!("upgrade"));
        assert_eq!(base.prefs(AgentKind::Codex).vocabulary, Some(Vocabulary::Upgrade));
        let patch = setting_patch(&base, "vocabulary", "keep").unwrap();
        assert_eq!(patch, json!({ "vocabulary": "keep" }));
        let kept = apply_patch(&base, &patch, "c").unwrap();
        assert_eq!(kept.prefs(AgentKind::Cursor).vocabulary, Some(Vocabulary::Keep));
        assert!(message(apply_patch(&base, &json!({ "vocabulary": "fancy" }), "c")).contains(r#""upgrade" or "keep""#));
        let Err(Error::Config { hint, .. }) = apply_patch(&base, &json!({ "vocab": "keep" }), "c") else { panic!() };
        assert!(hint.contains("vocabulary"));
    }

    #[test]
    fn memory_is_on_until_switched_off() {
        let base = LocalConfig::default();
        assert!(base.memory);
        assert_eq!(base.to_value()["memory"], json!(true));
        let off = apply_patch(&base, &setting_patch(&base, "memory", "false").unwrap(), "config set").unwrap();
        assert!(!off.memory);
        let bad = apply_patch(&base, &json!({ "memory": "no" }), "config.set").unwrap_err();
        assert!(message(Err(bad)).contains("memory must be true or false"));
    }

    #[test]
    fn the_claude_limits_check_is_off_until_set() {
        let base = LocalConfig::default();
        assert!(!base.claude_limits_check());
        assert_eq!(base.to_value().get("usage"), None);
        let patch = setting_patch(&base, "usage.claudeLimitsCheck", "true").unwrap();
        assert_eq!(patch, json!({ "usage": { "claudeLimitsCheck": true } }));
        let on = apply_patch(&base, &patch, "c").unwrap();
        assert!(on.claude_limits_check());
        assert_eq!(on.to_value()["usage"], json!({ "claudeLimitsCheck": true }));
        assert!(
            message(apply_patch(&on, &json!({ "usage": { "claudeLimitsCheck": "yes" } }), "c"))
                .contains("usage.claudeLimitsCheck must be true or false")
        );
        assert!(message(apply_patch(&on, &json!({ "usage": { "other": true } }), "c")).contains("isn't a setting"));
        let cleared = apply_patch(&on, &json!({ "usage": { "claudeLimitsCheck": null } }), "c").unwrap();
        assert_eq!(cleared.usage, None);
        assert_eq!(apply_patch(&on, &json!({ "usage": null }), "c").unwrap().usage, None);
    }

    #[test]
    fn round_trips_through_disk_and_a_broken_file_is_an_error() {
        let dir = std::env::temp_dir().join(format!("sotto-config-{}", std::process::id()));
        let path = dir.join("nested").join("config.json");
        let path = path.to_str().unwrap();
        assert_eq!(load_config(path).unwrap(), LocalConfig::default());
        save_config(&apply_patch(&LocalConfig::default(), &json!({ "learn": true }), "c").unwrap(), path).unwrap();
        assert!(load_config(path).unwrap().learn);
        std::fs::write(path, "{ nope").unwrap();
        assert!(load_config(path).unwrap_err().message().contains("isn't valid JSON"));
        let _ = std::fs::remove_dir_all(dir);
    }
}
