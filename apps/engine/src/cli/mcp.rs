//! `sotto mcp`: lets Claude Code, Codex or any MCP client call Sotto directly, over newline-delimited
//! JSON-RPC on stdio. Install in Claude Code with: claude mcp add sotto -- sotto mcp

use super::runtime::{CompileRun, Runtime};
use crate::contracts::*;
use crate::core::compile::question_id;
use crate::error::{Error, describe};
use serde_json::{Map, Value, json};
use std::io::BufRead;
use std::sync::{Arc, Mutex};

const LATEST_PROTOCOL_VERSION: &str = "2025-11-25";
const SUPPORTED_PROTOCOL_VERSIONS: [&str; 5] =
    [LATEST_PROTOCOL_VERSION, "2025-06-18", "2025-03-26", "2024-11-05", "2024-10-07"];

const INSTRUCTIONS: &str = "Sotto turns a rough request into the prompt a specialist would write for this repo. Use compile_prompt when the user rambles or asks for something outside their field; use lookup_term to explain or check a technical term.";

/// The tool list exactly as the MCP SDK writes it from the TypeScript server's zod schemas.
const TOOLS: &str = r#"[{"name":"compile_prompt","title":"Compile a prompt","description":"Turn what the user said (rough, spoken, outside their field) into a precise prompt for a coding agent, using the repo's stack, agent instructions and recent session. Returns the prompt, or one clarifying question when two readings would build different things (call again with `answer`).","inputSchema":{"$schema":"http://json-schema.org/draft-07/schema#","type":"object","properties":{"utterance":{"type":"string","minLength":1,"description":"What the user said, as close to verbatim as possible."},"cwd":{"description":"Repo directory. Defaults to the server's working directory.","type":"string"},"target":{"description":"Agent that will receive the prompt. Defaults to the calling client.","type":"string","enum":["claude-code","codex","cursor","gemini-cli","other"]},"model":{"description":"Compile model as \"<provider>/<model>\". Defaults to the user's setting.","type":"string"},"learn":{"description":"Include a one-line gloss for each technical term added.","type":"boolean"},"answer":{"description":"The user's answer to the clarifying question from a previous call.","type":"string"}},"required":["utterance"]},"execution":{"taskSupport":"forbidden"}},{"name":"gather_context","title":"Gather repo context","description":"What Sotto sees for a directory: repo, branch, stack, tree, agent instruction files, recent commits, uncommitted files and the latest agent session (if the user allows session reading).","inputSchema":{"$schema":"http://json-schema.org/draft-07/schema#","type":"object","properties":{"cwd":{"description":"Directory to read. Defaults to the server's working directory.","type":"string"}}},"execution":{"taskSupport":"forbidden"}},{"name":"lookup_term","title":"Look up a term","description":"Find a technical term in Sotto's curated lexicons by name or plain description (\"light bouncing off walls\"). Returns its definition, the decision it settles, what it implies for the build, and sources.","inputSchema":{"$schema":"http://json-schema.org/draft-07/schema#","type":"object","properties":{"query":{"type":"string","minLength":1,"description":"A term, or plain words describing it."},"limit":{"type":"integer","minimum":1,"maximum":10}},"required":["query"]},"execution":{"taskSupport":"forbidden"}}]"#;

type Write = Arc<dyn Fn(&str) + Send + Sync>;

struct Server {
    runtime: Arc<Runtime>,
    write: Write,
    client: Mutex<String>,
    default_cwd: String,
}

#[derive(Clone, Copy)]
enum Kind {
    Str { min: usize },
    Enum(&'static [&'static str]),
    Bool,
    Int { min: i64, max: i64 },
}

const AGENTS: [&str; 5] = ["claude-code", "codex", "cursor", "gemini-cli", "other"];

fn received(value: Option<&Value>) -> &'static str {
    match value {
        None => "undefined",
        Some(Value::Null) => "null",
        Some(Value::Bool(_)) => "boolean",
        Some(Value::Number(_)) => "number",
        Some(Value::String(_)) => "string",
        Some(Value::Array(_)) => "array",
        Some(Value::Object(_)) => "object",
    }
}

/// zod's checks and messages for the shapes these tools take.
fn validate(args: &Value, fields: &[(&str, Kind, bool)]) -> Result<(), String> {
    let Value::Object(map) = args else {
        return Err(format!("Invalid input: expected object, received {}", received(Some(args))));
    };
    let mut issues = Vec::new();
    for (name, kind, required) in fields {
        let value = map.get(*name);
        if value.is_none() && !required {
            continue;
        }
        let issue = match (kind, value) {
            (Kind::Str { min }, Some(Value::String(s))) => {
                (crate::js::len16(s) < *min).then(|| format!("Too small: expected string to have >={min} characters"))
            }
            (Kind::Str { .. }, v) => Some(format!("Invalid input: expected string, received {}", received(v))),
            (Kind::Enum(options), v) => (!v.and_then(Value::as_str).is_some_and(|s| options.contains(&s))).then(|| {
                let list: Vec<String> = options.iter().map(|o| format!("\"{o}\"")).collect();
                format!("Invalid option: expected one of {}", list.join("|"))
            }),
            (Kind::Bool, Some(Value::Bool(_))) => None,
            (Kind::Bool, v) => Some(format!("Invalid input: expected boolean, received {}", received(v))),
            (Kind::Int { min, max }, Some(Value::Number(n))) => {
                let f = n.as_f64().unwrap_or(0.0);
                if f.fract() != 0.0 {
                    Some("Invalid input: expected int, received number".to_string())
                } else if f < *min as f64 {
                    Some(format!("Too small: expected number to be >={min}"))
                } else if f > *max as f64 {
                    Some(format!("Too big: expected number to be <={max}"))
                } else {
                    None
                }
            }
            (Kind::Int { .. }, v) => Some(format!("Invalid input: expected number, received {}", received(v))),
        };
        if let Some(issue) = issue {
            issues.push(format!("{issue} at {name}"));
        }
    }
    if issues.is_empty() { Ok(()) } else { Err(issues.join("\n")) }
}

fn text(content: String) -> Value {
    json!({ "content": [{ "type": "text", "text": content }] })
}

fn failure(error: &Error) -> Value {
    let problem = describe(error);
    json!({ "isError": true, "content": [{ "type": "text", "text": format!("{}\n{}", problem.message, problem.hint) }] })
}

fn tool_error(message: String) -> Value {
    json!({ "content": [{ "type": "text", "text": message }], "isError": true })
}

fn present(result: &CompileResult, model: &str) -> String {
    match result {
        CompileResult::Question(q) => {
            let options: Vec<String> = q.options.iter().enumerate().map(|(i, o)| format!("{}. {o}", i + 1)).collect();
            format!(
                "Sotto needs one answer first: {}\n{}\n({})\nCall compile_prompt again with the same utterance and answer set to the user's choice.",
                q.question,
                options.join("\n"),
                q.why
            )
        }
        CompileResult::Prompt(p) => {
            let terms: Vec<String> = p.terms.iter().map(|t| format!("{}: {}", t.term, t.settles)).collect();
            let terms = if terms.is_empty() { String::new() } else { format!(". Terms: {}", terms.join("; ")) };
            format!("{}\n\n---\nCompiled by Sotto with {model} ({}){terms}.", p.prompt, p.profile)
        }
    }
}

impl Server {
    fn send(&self, message: Value) {
        (self.write)(&message.to_string());
    }

    /// The client is usually the agent that will act on the prompt; render for it unless told otherwise.
    fn client_agent(&self) -> AgentKind {
        let name = self.client.lock().unwrap_or_else(|e| e.into_inner()).to_lowercase();
        if name.contains("claude") {
            AgentKind::ClaudeCode
        } else if name.contains("codex") {
            AgentKind::Codex
        } else if name.contains("gemini") {
            AgentKind::GeminiCli
        } else if name.contains("cursor") {
            AgentKind::Cursor
        } else {
            self.runtime.get_config().default_target.agent
        }
    }

    fn cwd(&self, args: &Value) -> String {
        args.get("cwd").and_then(Value::as_str).map(String::from).unwrap_or_else(|| self.default_cwd.clone())
    }

    fn call_tool(&self, params: &Value) -> Value {
        let name = params.get("name").and_then(Value::as_str).unwrap_or("");
        let args = match params.get("arguments") {
            None | Some(Value::Null) => json!({}),
            Some(a) => a.clone(),
        };
        let fields: &[(&str, Kind, bool)] = match name {
            "compile_prompt" => &[
                ("utterance", Kind::Str { min: 1 }, true),
                ("cwd", Kind::Str { min: 0 }, false),
                ("target", Kind::Enum(&AGENTS), false),
                ("model", Kind::Str { min: 0 }, false),
                ("learn", Kind::Bool, false),
                ("answer", Kind::Str { min: 0 }, false),
            ],
            "gather_context" => &[("cwd", Kind::Str { min: 0 }, false)],
            "lookup_term" => &[("query", Kind::Str { min: 1 }, true), ("limit", Kind::Int { min: 1, max: 10 }, false)],
            _ => return tool_error(format!("MCP error -32602: Tool {name} not found")),
        };
        if let Err(message) = validate(&args, fields) {
            return tool_error(format!(
                "MCP error -32602: Input validation error: Invalid arguments for tool {name}: {message}"
            ));
        }
        let str_arg = |key: &str| args.get(key).and_then(Value::as_str);
        match name {
            "compile_prompt" => {
                let utterance = str_arg("utterance").unwrap_or("");
                let context = self.runtime.gather_context(Some(self.cwd(&args)), None, None);
                let agent = str_arg("target").and_then(AgentKind::parse).unwrap_or_else(|| self.client_agent());
                let mut request = CompileRequest {
                    utterance: utterance.into(),
                    target: Target::agent(agent),
                    context,
                    mode: None,
                    learn: args.get("learn").and_then(Value::as_bool),
                    answers: None,
                };
                if let Some(answer) = str_arg("answer").filter(|a| !a.is_empty()) {
                    request.answers = Some([(question_id(utterance), answer.to_string())].into_iter().collect());
                }
                let run = CompileRun { model: str_arg("model"), cancel: None, on_stage: None, on_partial: None };
                match self.runtime.compile(&request, &run) {
                    Ok((result, model)) => json!({
                        "content": [{ "type": "text", "text": present(&result, &model) }],
                        "structuredContent": { "result": result },
                    }),
                    Err(error) => failure(&error),
                }
            }
            "gather_context" => {
                let pack = self.runtime.gather_context(Some(self.cwd(&args)), None, None);
                json!({
                    "content": [{ "type": "text", "text": serde_json::to_string_pretty(&pack).unwrap_or_default() }],
                    "structuredContent": { "context": pack },
                })
            }
            _ => {
                let query = str_arg("query").unwrap_or("");
                let limit = args.get("limit").and_then(Value::as_f64).map_or(3, |l| l as usize);
                let entries = self.runtime.lookup_term(query, limit);
                if entries.is_empty() {
                    return text(format!("No lexicon term matches \"{query}\"."));
                }
                let body: Vec<String> = entries
                    .iter()
                    .map(|e| {
                        format!(
                            "{} ({})\n{}\nSettles: {}\nImplies: {}\nSources: {}",
                            e.term,
                            e.id,
                            e.definition,
                            e.settles,
                            e.implies,
                            e.sources.join(", ")
                        )
                    })
                    .collect();
                json!({ "content": [{ "type": "text", "text": body.join("\n\n") }], "structuredContent": { "entries": entries } })
            }
        }
    }

    fn handle(&self, line: &str) {
        let Ok(Value::Object(message)) = serde_json::from_str::<Value>(line) else { return };
        let Some(method) = message.get("method").and_then(Value::as_str) else { return };
        let Some(id) = message.get("id").cloned() else { return };
        let params = message.get("params").cloned().unwrap_or(Value::Null);
        let result = match method {
            "initialize" => {
                let asked = params.get("protocolVersion").and_then(Value::as_str).unwrap_or("");
                let version =
                    if SUPPORTED_PROTOCOL_VERSIONS.contains(&asked) { asked } else { LATEST_PROTOCOL_VERSION };
                if let Some(name) = params.pointer("/clientInfo/name").and_then(Value::as_str) {
                    *self.client.lock().unwrap_or_else(|e| e.into_inner()) = name.to_string();
                }
                json!({
                    "protocolVersion": version,
                    "capabilities": { "tools": { "listChanged": true } },
                    "serverInfo": { "name": "sotto", "version": super::VERSION },
                    "instructions": INSTRUCTIONS,
                })
            }
            "ping" => json!({}),
            "tools/list" => {
                let tools: Value = serde_json::from_str(TOOLS).unwrap_or_default();
                json!({ "tools": tools })
            }
            "tools/call" => self.call_tool(&params),
            _ => {
                self.send(
                    json!({ "jsonrpc": "2.0", "id": id, "error": { "code": -32601, "message": "Method not found" } }),
                );
                return;
            }
        };
        // The SDK writes the result first.
        let mut out = Map::new();
        out.insert("result".into(), result);
        out.insert("jsonrpc".into(), json!("2.0"));
        out.insert("id".into(), id);
        self.send(Value::Object(out));
    }
}

/// Serve until the client closes stdin.
pub fn serve(runtime: Arc<Runtime>, input: impl BufRead, write: Write) {
    let default_cwd = std::env::current_dir().map(|d| d.to_string_lossy().into_owned()).unwrap_or_else(|_| ".".into());
    let server = Arc::new(Server { runtime, write, client: Mutex::default(), default_cwd });
    let mut input = input;
    loop {
        let mut raw = Vec::new();
        match input.read_until(b'\n', &mut raw) {
            Ok(0) | Err(_) => break,
            Ok(_) => {}
        }
        let line = String::from_utf8_lossy(&raw).trim().to_string();
        if line.is_empty() {
            continue;
        }
        let server = server.clone();
        std::thread::spawn(move || server.handle(&line));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn validation_messages_match_zod() {
        let fields = [("query", Kind::Str { min: 1 }, true), ("limit", Kind::Int { min: 1, max: 10 }, false)];
        assert_eq!(
            validate(&json!({}), &fields).unwrap_err(),
            "Invalid input: expected string, received undefined at query"
        );
        assert_eq!(
            validate(&json!({ "query": "x", "limit": 11 }), &fields).unwrap_err(),
            "Too big: expected number to be <=10 at limit"
        );
        assert!(validate(&json!({ "query": "x", "extra": 1 }), &fields).is_ok());
        assert!(serde_json::from_str::<Value>(TOOLS).unwrap().as_array().unwrap().len() == 3);
    }
}
