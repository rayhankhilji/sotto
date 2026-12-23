//! `sotto daemon`: newline-delimited JSON-RPC 2.0 over stdio (packages/contracts/src/rpc.ts).
//! One JSON object per line. Requests run concurrently; responses can arrive out of order.
//! stdout carries protocol only; logs go to stderr. A bad line gets an error reply, never a crash.

use super::runtime::{CompileRun, Runtime};
use super::usage::Usage;
use crate::cancel::Cancel;
use crate::contracts::*;
use crate::core::compile::Stage;
use crate::error::{Error, describe};
use indexmap::IndexMap;
use serde_json::{Map, Value, json};
use std::collections::HashMap;
use std::io::BufRead;
use std::sync::{Arc, Mutex};

pub const PARSE: i64 = -32700;
pub const INVALID_REQUEST: i64 = -32600;
pub const METHOD_NOT_FOUND: i64 = -32601;
pub const INVALID_PARAMS: i64 = -32602;
pub const INTERNAL: i64 = -32603;
/// A provider failed: data.kind is auth | rate_limit | unreachable | bad_output | config.
pub const PROVIDER: i64 = -32001;
/// The compiler refused: data.kind is empty_utterance | intent_invalid | model_failed.
pub const COMPILE: i64 = -32002;
/// compile.cancel (or shutdown) stopped the request.
pub const CANCELLED: i64 = -32003;
/// compile.retarget for a requestId the daemon doesn't hold (or that ended in a question).
pub const UNKNOWN_REQUEST: i64 = -32004;
/// Settings were invalid.
pub const CONFIG: i64 = -32005;

/// Results kept for compile.retarget. The app only retargets the card on screen, so a few suffice.
const HELD_MAX: usize = 32;

pub enum Failure {
    Rpc {
        code: i64,
        message: String,
        data: Option<(&'static str, &'static str)>,
    },
    Engine(Error),
    /// Bad usage.* params: -32602 with data { message, hint } (apps/usage/RPC.md).
    Usage(sotto_usage::UsageError),
}

impl From<Error> for Failure {
    fn from(e: Error) -> Self {
        Failure::Engine(e)
    }
}

pub fn invalid(message: impl Into<String>) -> Failure {
    Failure::Rpc { code: INVALID_PARAMS, message: message.into(), data: None }
}

type Handled = Result<Value, Failure>;

#[derive(Clone)]
struct Held {
    request: CompileRequest,
    result: CompileResult,
}

pub type Write = Arc<dyn Fn(&str) + Send + Sync>;

struct Daemon {
    runtime: Arc<Runtime>,
    usage: Arc<Usage>,
    write: Write,
    running: Mutex<HashMap<String, Cancel>>,
    held: Mutex<IndexMap<String, Held>>,
}

fn lock<T>(m: &Mutex<T>) -> std::sync::MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

fn log(message: &str) {
    eprintln!("[sotto daemon] {message}");
}

impl Daemon {
    fn send(&self, message: &Value) {
        (self.write)(&message.to_string());
    }

    fn notify(&self, method: &str, params: Value) {
        self.send(&json!({ "jsonrpc": "2.0", "method": method, "params": params }));
    }

    fn hold(&self, request_id: &str, entry: Held) {
        let mut held = lock(&self.held);
        held.shift_remove(request_id);
        held.insert(request_id.to_string(), entry);
        while held.len() > HELD_MAX {
            held.shift_remove_index(0);
        }
    }

    fn dispatch(&self, method: &str, p: &Map<String, Value>) -> Option<Handled> {
        let rt = &self.runtime;
        Some(match method {
            "sotto.hello" => Ok(json!({ "version": super::VERSION, "protocol": 1 })),
            "context.gather" => (|| {
                let text = |key: &str| optional_string(p, key).map(|v| v.map(String::from));
                let page = match p.get("page") {
                    None | Some(Value::Null) => None,
                    Some(Value::Object(m)) => Some(PageRef {
                        url: m.get("url").and_then(Value::as_str).map(String::from),
                        title: m.get("title").and_then(Value::as_str).map(String::from),
                        repo: m.get("repo").and_then(Value::as_str).map(String::from),
                    }),
                    Some(_) => return Err(invalid("page must be { url?, title? }.")),
                };
                let logged = page.clone();
                let pack = rt.gather_with(crate::context::GatherOptions {
                    cwd: text("cwd")?,
                    app: optional_app(p.get("app"))?,
                    window_title: text("windowTitle")?,
                    project: text("project")?,
                    harness: text("harness")?,
                    page,
                    ..Default::default()
                });
                // Which repo each browser request resolved to, to check it against the tab that sent it.
                if let Some(page) = logged {
                    log(&crate::context::project::describe_pick(&page, pack.project.as_ref()));
                }
                Ok(json(&pack))
            })(),
            "compile.run" => self.compile_run(p),
            "compile.cancel" => (|| {
                let id = required_string(p, "requestId")?;
                let cancel = lock(&self.running).get(id).cloned();
                if let Some(c) = &cancel {
                    c.cancel();
                }
                Ok(json!({ "cancelled": cancel.is_some() }))
            })(),
            "compile.retarget" => self.retarget(p),
            "prompt.suggest" => self.suggest(p),
            "transcribe.run" => (|| {
                let audio = required_string(p, "audioBase64")?;
                let provider = match optional_string(p, "provider")? {
                    None => None,
                    Some(name) => Some(
                        ProviderKind::parse(name).ok_or_else(|| invalid(format!("Unknown provider \"{name}\".")))?,
                    ),
                };
                let audio = decode_base64(audio)?;
                let mime = required_string(p, "mimeType")?;
                let prompt = optional_string(p, "prompt")?;
                let language = optional_string(p, "language")?;
                let heard = rt.transcribe(&audio, mime, provider, prompt, language)?;
                Ok(json!({ "text": heard.text, "ms": heard.ms }))
            })(),
            // params.target is accepted for the contract; which model compiles doesn't depend on the agent today.
            "provider.warm" => {
                let (warmed, ms) = rt.warm();
                Ok(json!({ "warmed": warmed, "ms": ms }))
            }
            "providers.list" => Ok(json(&rt.providers())),
            "providers.detectLocal" => Ok(json(&rt.detect(true))),
            "providers.test" => (|| {
                let kind = required_string(p, "kind")?;
                let kind = ProviderKind::parse(kind).ok_or_else(|| invalid(format!("Unknown provider \"{kind}\".")))?;
                let check = rt.test_provider(kind, optional_string(p, "model")?.unwrap_or(""));
                let mut out = Map::new();
                out.insert("ok".into(), json!(check.ok));
                out.insert("ms".into(), json!(check.ms));
                if let Some(error) = check.error {
                    out.insert("error".into(), json!(error));
                }
                Ok(Value::Object(out))
            })(),
            "config.setSecrets" => (|| {
                let Some(Value::Object(secrets)) = p.get("secrets") else {
                    return Err(invalid("secrets must be an object of provider → key."));
                };
                let mut clean = Vec::new();
                for (kind, value) in secrets {
                    match (ProviderKind::parse(kind), value) {
                        (Some(k), Value::String(v)) => clean.push((k, v.clone())),
                        _ => return Err(invalid(format!("secrets.{kind} must be a string for a known provider."))),
                    }
                }
                rt.set_secrets(&clean);
                Ok(json!({ "ok": true }))
            })(),
            "config.get" => Ok(rt.get_config().to_value()),
            "lexicon.list" => (|| {
                Ok(rt.lexicon_list(
                    optional_string(p, "field")?,
                    optional_string(p, "query")?,
                    optional_count(p, "offset")?,
                    optional_count(p, "limit")?,
                    optional_string(p, "cwd")?,
                )?)
            })(),
            "lexicon.setUserTerms" => (|| {
                let terms = p.get("terms").filter(|t| t.is_array());
                let terms = terms.ok_or_else(|| invalid("terms must be a list of { term, definition? }."))?;
                Ok(json!({ "terms": rt.set_user_terms(terms)? }))
            })(),
            "account.usage" => rt.account_usage().map_err(Failure::from),
            "config.set" => (|| {
                let patch = p.get("patch").filter(|v| v.is_object() || v.is_array());
                let patch = patch.ok_or_else(|| invalid("patch must be an object."))?;
                Ok(rt.set_config(patch)?.to_value())
            })(),
            _ => return self.usage.dispatch(rt, &self.write, method, p),
        })
    }

    fn compile_run(&self, p: &Map<String, Value>) -> Handled {
        let request_id = required_string(p, "requestId")?.to_string();
        let mut rest = p.clone();
        rest.shift_remove("requestId");
        let request = compile_request(&rest)?;
        let cancel = {
            let mut running = lock(&self.running);
            if running.contains_key(&request_id) {
                return Err(invalid(format!("A compile with requestId \"{request_id}\" is already running.")));
            }
            let cancel = Cancel::new();
            running.insert(request_id.clone(), cancel.clone());
            cancel
        };
        let on_stage = |stage: Stage, detail: Option<&str>| {
            let mut params = Map::new();
            params.insert("requestId".into(), json!(request_id));
            params.insert("stage".into(), json!(stage.as_str()));
            if let Some(d) = detail.filter(|d| !d.is_empty()) {
                params.insert("detail".into(), json!(d));
            }
            self.notify("compile.progress", Value::Object(params));
        };
        // The prompt so far while the model's reply streams in; the result replaces it.
        let on_partial = |prompt: &str| {
            self.notify("compile.partial", json!({ "requestId": request_id, "prompt": prompt }));
        };
        let run =
            CompileRun { model: None, cancel: Some(&cancel), on_stage: Some(&on_stage), on_partial: Some(&on_partial) };
        let outcome = self.runtime.compile(&request, &run);
        lock(&self.running).remove(&request_id);
        if cancel.is_cancelled() {
            return Err(Failure::Rpc {
                code: CANCELLED,
                message: "Cancelled.".into(),
                data: Some(("cancelled", "Speak again when ready.")),
            });
        }
        let (result, _) = outcome?;
        self.hold(&request_id, Held { request, result: result.clone() });
        self.notify("compile.progress", json!({ "requestId": request_id, "stage": "done" }));
        Ok(json(&result))
    }

    /// prompt.suggest: shares compile.run's requestId space, so compile.cancel stops it and compile.partial previews it.
    fn suggest(&self, p: &Map<String, Value>) -> Handled {
        let request_id = required_string(p, "requestId")?.to_string();
        let Some(text) = p.get("text").and_then(Value::as_str) else {
            return Err(invalid("text must be a string."));
        };
        let target = parse_target(p.get("target"))?;
        let context_error = || invalid("context must be a ContextPack (call context.gather first).");
        let context: ContextPack = match p.get("context") {
            None | Some(Value::Null) => ContextPack::default(),
            Some(c) if c.is_object() => serde_json::from_value(c.clone()).map_err(|_| context_error())?,
            Some(_) => return Err(context_error()),
        };
        let cancel = {
            let mut running = lock(&self.running);
            if running.contains_key(&request_id) {
                return Err(invalid(format!("A request with requestId \"{request_id}\" is already running.")));
            }
            let cancel = Cancel::new();
            running.insert(request_id.clone(), cancel.clone());
            cancel
        };
        let on_partial = |prompt: &str| {
            self.notify("compile.partial", json!({ "requestId": request_id, "prompt": prompt }));
        };
        let run = CompileRun { model: None, cancel: Some(&cancel), on_stage: None, on_partial: Some(&on_partial) };
        let outcome = self.runtime.suggest(text, &target, context, &run);
        lock(&self.running).remove(&request_id);
        if cancel.is_cancelled() {
            return Err(Failure::Rpc {
                code: CANCELLED,
                message: "Cancelled.".into(),
                data: Some(("cancelled", "Keep typing; a new suggestion follows.")),
            });
        }
        Ok(json(&outcome?))
    }

    fn retarget(&self, p: &Map<String, Value>) -> Handled {
        let request_id = required_string(p, "requestId")?;
        let target = parse_target(p.get("target"))?;
        let entry = match lock(&self.held).get(request_id).cloned() {
            Some(entry) => Some(entry),
            None => restored(p.get("restore"))?,
        };
        let Some(Held { request, result: CompileResult::Prompt(previous) }) = entry.clone() else {
            return Err(Failure::Rpc {
                code: UNKNOWN_REQUEST,
                message: if entry.is_some() {
                    "That request ended in a question, so there's no prompt to retarget.".into()
                } else {
                    format!("No compiled prompt for requestId \"{request_id}\".")
                },
                data: Some(("unknown_request", "Run compile.run first, then retarget its requestId.")),
            });
        };
        let request = CompileRequest { target, ..request };
        let result = self.runtime.retarget(&previous, &request)?;
        let result = CompileResult::Prompt(result);
        self.hold(request_id, Held { request, result: result.clone() });
        Ok(json(&result))
    }

    fn handle(&self, line: &str) {
        let Ok(message) = serde_json::from_str::<Value>(line) else {
            self.send(&json!({ "jsonrpc": "2.0", "id": null, "error": { "code": PARSE, "message": "That line isn't valid JSON." } }));
            return;
        };
        let Value::Object(message) = message else {
            self.send(&json!({ "jsonrpc": "2.0", "id": null, "error": { "code": INVALID_REQUEST, "message": "Send one JSON-RPC object per line." } }));
            return;
        };
        let has_id = message.contains_key("id");
        let id = match message.get("id") {
            Some(v @ (Value::String(_) | Value::Number(_))) => v.clone(),
            _ => Value::Null,
        };
        let reply = |body: (&str, Value)| {
            // Notifications (no id) get no reply, per JSON-RPC 2.0.
            if has_id {
                let mut out = Map::new();
                out.insert("jsonrpc".into(), json!("2.0"));
                out.insert("id".into(), id.clone());
                out.insert(body.0.into(), body.1);
                self.send(&Value::Object(out));
            }
        };
        let method = message.get("method").and_then(Value::as_str);
        let (Some(method), Some("2.0")) = (method, message.get("jsonrpc").and_then(Value::as_str)) else {
            let error =
                json!({ "code": INVALID_REQUEST, "message": "Requests need \"jsonrpc\": \"2.0\" and a method." });
            self.send(&json!({ "jsonrpc": "2.0", "id": id, "error": error }));
            return;
        };
        let params = match message.get("params") {
            None => Map::new(),
            Some(Value::Object(p)) => p.clone(),
            Some(_) => {
                if self.known(method) {
                    reply(("error", json!({ "code": INVALID_PARAMS, "message": "params must be an object." })));
                } else {
                    reply((
                        "error",
                        json!({ "code": METHOD_NOT_FOUND, "message": format!("Unknown method \"{method}\".") }),
                    ));
                }
                return;
            }
        };
        match self.dispatch(method, &params) {
            None => reply((
                "error",
                json!({ "code": METHOD_NOT_FOUND, "message": format!("Unknown method \"{method}\".") }),
            )),
            Some(Ok(result)) => reply(("result", result)),
            Some(Err(failure)) => {
                if let Failure::Engine(error) = &failure {
                    log(&format!("{method} failed: {}", describe(error).message));
                }
                reply(("error", to_rpc_error(&failure)));
            }
        }
    }

    fn known(&self, method: &str) -> bool {
        METHODS.contains(&method) || super::usage::METHODS.contains(&method)
    }
}

const METHODS: [&str; 17] = [
    "sotto.hello",
    "context.gather",
    "compile.run",
    "compile.cancel",
    "compile.retarget",
    "prompt.suggest",
    "transcribe.run",
    "provider.warm",
    "providers.list",
    "providers.detectLocal",
    "providers.test",
    "config.setSecrets",
    "config.get",
    "lexicon.list",
    "lexicon.setUserTerms",
    "account.usage",
    "config.set",
];

pub fn json(value: &impl serde::Serialize) -> Value {
    serde_json::to_value(value).unwrap_or(Value::Null)
}

pub fn to_rpc_error(failure: &Failure) -> Value {
    match failure {
        Failure::Rpc { code, message, data } => match data {
            Some((kind, hint)) => json!({ "code": code, "message": message, "data": { "kind": kind, "hint": hint } }),
            None => json!({ "code": code, "message": message }),
        },
        Failure::Usage(error) => json!({
            "code": INVALID_PARAMS,
            "message": error.message,
            "data": { "message": error.message, "hint": error.hint },
        }),
        Failure::Engine(error) => {
            let problem = describe(error);
            let code = match problem.kind.as_str() {
                "cancelled" => CANCELLED,
                "config" if matches!(error, Error::Config { .. }) => CONFIG,
                "auth" | "rate_limit" | "unreachable" | "bad_output" | "config" => PROVIDER,
                "empty_utterance" | "intent_invalid" | "model_failed" => COMPILE,
                _ => INTERNAL,
            };
            let mut data = Map::new();
            data.insert("kind".into(), json!(problem.kind));
            data.insert("hint".into(), json!(problem.hint));
            if let Some(provider) = problem.provider {
                data.insert("provider".into(), json!(provider.as_str()));
            }
            json!({ "code": code, "message": problem.message, "data": data })
        }
    }
}

/// Serve until stdin closes, then stop work nobody will read and let replies already computed go out.
pub fn serve(runtime: Arc<Runtime>, input: impl BufRead, write: Write) {
    let usage = Arc::new(Usage::for_runtime(&runtime));
    let daemon = Arc::new(Daemon { runtime, usage, write, running: Mutex::default(), held: Mutex::default() });
    let mut tasks = Vec::new();
    let mut input = input;
    loop {
        let mut raw = Vec::new();
        match input.read_until(b'\n', &mut raw) {
            Ok(0) | Err(_) => break,
            Ok(_) => {}
        }
        let line = String::from_utf8_lossy(&raw).trim_end_matches(['\n', '\r']).to_string();
        if line.trim().is_empty() {
            continue;
        }
        let daemon = daemon.clone();
        tasks.retain(|t: &std::thread::JoinHandle<()>| !t.is_finished());
        tasks.push(std::thread::spawn(move || daemon.handle(&line)));
    }
    daemon.usage.stop();
    for cancel in lock(&daemon.running).values() {
        cancel.cancel();
    }
    for task in tasks {
        let _ = task.join();
    }
}

// ── Param parsing: the app is trusted, but a malformed call must fail clearly ──

pub fn required_string<'a>(p: &'a Map<String, Value>, key: &str) -> Result<&'a str, Failure> {
    p.get(key)
        .and_then(Value::as_str)
        .filter(|v| !v.is_empty())
        .ok_or_else(|| invalid(format!("{key} must be a non-empty string.")))
}

pub fn optional_string<'a>(p: &'a Map<String, Value>, key: &str) -> Result<Option<&'a str>, Failure> {
    match p.get(key) {
        None | Some(Value::Null) => Ok(None),
        Some(Value::String(s)) => Ok(Some(s)),
        Some(_) => Err(invalid(format!("{key} must be a string."))),
    }
}

pub fn optional_count(p: &Map<String, Value>, key: &str) -> Result<Option<u64>, Failure> {
    match p.get(key) {
        None | Some(Value::Null) => Ok(None),
        Some(v) => match v.as_f64() {
            Some(n) if n.fract() == 0.0 && n >= 0.0 => Ok(Some(n as u64)),
            _ => Err(invalid(format!("{key} must be a whole number ≥ 0."))),
        },
    }
}

const AGENTS: [&str; 5] = ["claude-code", "codex", "cursor", "gemini-cli", "other"];

fn optional_app(value: Option<&Value>) -> Result<Option<AppContext>, Failure> {
    let map = match value {
        None | Some(Value::Null) => return Ok(None),
        Some(Value::Object(map)) => map,
        Some(_) => return Err(invalid("app must be an object.")),
    };
    let text = |key: &str| map.get(key).and_then(Value::as_str).map(String::from);
    Ok(Some(AppContext {
        bundle_id: text("bundleId"),
        name: text("name"),
        agent: text("agent").and_then(|a| AgentKind::parse(&a)),
    }))
}

fn parse_target(value: Option<&Value>) -> Result<Target, Failure> {
    let Some(map) = value.and_then(Value::as_object) else {
        return Err(invalid("target must be { agent, model?, harness?, workType? }."));
    };
    let agent = map
        .get("agent")
        .and_then(Value::as_str)
        .and_then(AgentKind::parse)
        .ok_or_else(|| invalid(format!("target.agent must be one of {}.", AGENTS.join(", "))))?;
    let text = |k: &str| map.get(k).and_then(Value::as_str).filter(|m| !m.is_empty()).map(String::from);
    Ok(Target { agent, model: text("model"), harness: text("harness"), work_type: text("workType") })
}

/// A prompt the client kept (history) and hands back so it can be retargeted after a daemon restart.
/// Only the shape retarget reads is checked; the content came from this daemon in the first place.
fn restored(raw: Option<&Value>) -> Result<Option<Held>, Failure> {
    let Some(raw) = raw else { return Ok(None) };
    let Some(map) = raw.as_object() else { return Err(invalid("restore must be an object.")) };
    let Some(request) = map.get("request").and_then(Value::as_object) else {
        return Err(invalid("restore.request must be the CompileRequest that was compiled."));
    };
    let bad = || invalid("restore.result must be the compiled prompt compile.run returned.");
    let r = map.get("result").and_then(Value::as_object).ok_or_else(bad)?;
    let shaped = r.get("kind") == Some(&json!("prompt"))
        && r.get("prompt").is_some_and(Value::is_string)
        && r.get("profile").is_some_and(Value::is_string)
        && r.get("intent").is_some_and(Value::is_object)
        && r.get("terms").is_some_and(Value::is_array);
    if !shaped {
        return Err(bad());
    }
    let result: CompileResult = serde_json::from_value(Value::Object(r.clone())).map_err(|_| bad())?;
    Ok(Some(Held { request: compile_request(request)?, result }))
}

fn compile_request(p: &Map<String, Value>) -> Result<CompileRequest, Failure> {
    let Some(utterance) = p.get("utterance").and_then(Value::as_str) else {
        return Err(invalid("utterance must be a string."));
    };
    let context_error = || invalid("context must be a ContextPack (call context.gather first).");
    let context = p.get("context").filter(|c| c.is_object()).ok_or_else(context_error)?;
    let target = parse_target(p.get("target"))?;
    // The pack comes from our own context.gather, round-tripped through the app.
    let context: ContextPack = serde_json::from_value(context.clone()).map_err(|_| context_error())?;
    let mut request =
        CompileRequest { utterance: utterance.into(), target, context, mode: None, learn: None, answers: None };
    if let Some(mode) = p.get("mode") {
        request.mode = Some(match mode.as_str() {
            Some("compile") => CompileMode::Compile,
            Some("followup") => CompileMode::Followup,
            Some("verbatim") => CompileMode::Verbatim,
            _ => return Err(invalid("mode must be compile, followup or verbatim.")),
        });
    }
    if let Some(Value::Bool(learn)) = p.get("learn") {
        request.learn = Some(*learn);
    }
    if let Some(answers) = p.get("answers") {
        let error = || invalid("answers must map question ids to strings.");
        let map = answers.as_object().ok_or_else(error)?;
        let mut out = IndexMap::new();
        for (k, v) in map {
            out.insert(k.clone(), v.as_str().ok_or_else(error)?.to_string());
        }
        request.answers = Some(out);
    }
    Ok(request)
}

/// `Buffer.from(value, "base64")`: lenient about padding, URL-safe letters and stray characters.
pub fn decode_base64(value: &str) -> Result<Vec<u8>, Failure> {
    let mut bytes = Vec::new();
    let (mut acc, mut bits) = (0u32, 0);
    for c in value.bytes() {
        let v = match c {
            b'A'..=b'Z' => c - b'A',
            b'a'..=b'z' => c - b'a' + 26,
            b'0'..=b'9' => c - b'0' + 52,
            b'+' | b'-' => 62,
            b'/' | b'_' => 63,
            b'=' => break,
            _ => continue,
        };
        acc = (acc << 6) | u32::from(v);
        bits += 6;
        if bits >= 8 {
            bits -= 8;
            bytes.push((acc >> bits) as u8);
        }
    }
    if bytes.is_empty() {
        return Err(invalid("audioBase64 is empty or not base64."));
    }
    Ok(bytes)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn usage_methods_answer_through_the_daemon() {
        let home = std::env::temp_dir().join(format!("sotto-daemon-usage-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&home);
        let env = HashMap::from([("HOME".to_string(), home.to_string_lossy().into_owned())]);
        let config = home.join(".config/sotto/config.json").to_string_lossy().into_owned();
        let runtime = Arc::new(Runtime::new(env, Some(config)).unwrap());
        let lines = [
            r#"{"jsonrpc":"2.0","id":1,"method":"usage.report","params":{"days":7}}"#,
            r#"{"jsonrpc":"2.0","id":2,"method":"usage.summary","params":{"range":"fortnight"}}"#,
            r#"{"jsonrpc":"2.0","id":3,"method":"usage.statusline.install"}"#,
            r#"{"jsonrpc":"2.0","id":4,"method":"usage.limits","params":[]}"#,
        ];
        let out = Arc::new(Mutex::new(Vec::<Value>::new()));
        let sink = out.clone();
        let write: Write = Arc::new(move |line: &str| lock(&sink).push(serde_json::from_str(line).unwrap()));
        serve(runtime, std::io::Cursor::new(lines.join("\n")), write);
        let replies = lock(&out).clone();
        let reply = |id: i64| replies.iter().find(|r| r["id"] == id).unwrap().clone();
        let report = &reply(1)["result"];
        assert_eq!(report["daily"].as_array().unwrap().len(), 7);
        assert_eq!(report["plans"][0]["service"], "claude");
        let bad = &reply(2)["error"];
        assert_eq!(bad["code"], INVALID_PARAMS);
        assert_eq!(bad["data"]["hint"], "Use today, 7d, 30d, month or all, or give since/until dates.");
        assert_eq!(reply(3)["result"]["installed"], true);
        assert!(home.join(".claude/settings.json").exists());
        assert_eq!(reply(4)["error"]["code"], INVALID_PARAMS);
        let _ = std::fs::remove_dir_all(home);
    }

    #[test]
    fn base64_decodes_like_buffer_from() {
        assert_eq!(decode_base64("UklGRg==").ok(), Some(b"RIFF".to_vec()));
        assert_eq!(decode_base64("UklGRgAAAAA=").ok().map(|b| b.len()), Some(8));
        assert!(decode_base64("").is_err());
    }
}
