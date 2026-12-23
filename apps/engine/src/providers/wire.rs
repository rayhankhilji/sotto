//! One model call in each vendor's wire format. The caller handles instruct-mode prompting and validation.

use super::http::{Body, HttpOptions, hint_for, not_json, request_json, request_stream, status_error};
use super::schema::is_strict_compatible;
use crate::contracts::{LlmRequest, ProviderKind, TextSink, Usage};
use crate::error::{Error, ProviderError, ProviderErrorKind as Kind};
use crate::js;
use serde_json::{Map, Value, json};
use std::collections::HashMap;
use std::sync::{LazyLock, Mutex};

pub struct WireCall<'a> {
    pub kind: ProviderKind,
    pub base_url: &'a str,
    pub model: &'a str,
    pub api_key: Option<&'a str>,
    pub request: &'a LlmRequest,
    /// Attach request.json_schema using the API's native structured output.
    pub native: bool,
    pub http: HttpOptions<'a>,
}

pub struct WireResult {
    pub text: String,
    pub usage: Option<Usage>,
}

/// A number as JSON.stringify writes it: integers without a fraction.
pub fn num(n: f64) -> Value {
    if n.fract() == 0.0 && n.abs() < 9e15 { json!(n as i64) } else { json!(n) }
}

/// Sampling temperature is only sent where the API still honours it.
const TEMPERATURE_OK: [ProviderKind; 4] =
    [ProviderKind::Groq, ProviderKind::Ollama, ProviderKind::Lmstudio, ProviderKind::OpenaiCompatible];

/// OpenRouter's 404 when no upstream for the model takes every parameter sent (with
/// provider.require_parameters): the model doesn't reason, or doesn't do structured output.
pub fn is_unroutable(error: &Error) -> bool {
    error
        .as_provider()
        .is_some_and(|p| p.status == Some(404) && crate::js_re!(r"(?i)requested parameters").is_match(&p.message))
}

fn messages_json(request: &LlmRequest) -> Vec<Value> {
    request.messages.iter().map(|m| json!({ "role": m.role, "content": m.content })).collect()
}

fn marked(text: &str) -> Value {
    json!([{ "type": "text", "text": text, "cache_control": { "type": "ephemeral" } }])
}

/// Prompt caching marks for Anthropic's explicit cache: cache_control on the block that ends the stable
/// prefix (request.cache_prefix). Same shape on the Messages API and on OpenRouter's chat format.
fn cached_messages(request: &LlmRequest) -> (Value, Vec<Value>) {
    let mut messages = messages_json(request);
    let system = Value::String(request.system.clone());
    match request.cache_prefix {
        None => (system, messages),
        Some(p) if p > request.messages.len() => (system, messages),
        Some(0) => (marked(&request.system), messages),
        Some(p) => {
            let last = &request.messages[p - 1];
            messages[p - 1] = json!({ "role": last.role, "content": marked(&last.content) });
            (system, messages)
        }
    }
}

/// What OpenRouter is asked for in `reasoning`, fastest first. Compiling is a short extraction: thinking
/// adds seconds (often a thousand tokens or more) and the render checks the result anyway, so thinking is
/// off where the model allows it, low where it insists on thinking, and the parameter is dropped for
/// models that don't take it at all.
const REASONING_LADDER: [Option<&str>; 3] = [Some("none"), Some("low"), None];

/// The rung each OpenRouter route settled on (per process), so later calls skip the failed round trips.
static REASONING_RUNG: LazyLock<Mutex<HashMap<String, usize>>> = LazyLock::new(|| Mutex::new(HashMap::new()));

/// OpenRouter's 400 when a model can't switch thinking off ("Reasoning is mandatory for this endpoint").
fn is_thinking_required(error: &Error) -> bool {
    error
        .as_provider()
        .is_some_and(|p| p.status == Some(400) && crate::js_re!(r"(?i)reasoning|thinking|effort").is_match(&p.message))
}

fn http_with<'a>(call: &WireCall<'a>, headers: Vec<(String, String)>) -> HttpOptions<'a> {
    HttpOptions {
        provider: call.http.provider,
        label: call.http.label.clone(),
        headers,
        timeout: call.http.timeout,
        cancel: call.http.cancel,
        retries: call.http.retries,
    }
}

fn post(
    call: &WireCall,
    path: &str,
    body: &Map<String, Value>,
    headers: Vec<(String, String)>,
) -> Result<Value, Error> {
    let http = http_with(call, headers);
    let text = serde_json::to_string(body).map_err(|e| Error::Other(e.to_string()))?;
    request_json(&format!("{}{path}", call.base_url), "POST", Some(Body::Json(text)), &http)
}

/// Chat Completions wires that stream (server-sent events) when a caller wants the reply as it arrives.
const STREAMS: [ProviderKind; 4] =
    [ProviderKind::Openrouter, ProviderKind::Groq, ProviderKind::OpenaiCompatible, ProviderKind::Lmstudio];

/// A streamed Chat Completions reply, put back together as the reply `post` would have returned, with the
/// text so far handed to `sink` after each piece. A server that ignores `stream` and answers in one JSON
/// body works too.
fn post_stream(
    call: &WireCall,
    path: &str,
    body: &Map<String, Value>,
    headers: Vec<(String, String)>,
    sink: &TextSink,
) -> Result<Value, Error> {
    #[derive(Default)]
    struct Sse {
        pending: Vec<u8>,
        events: usize,
        content: String,
        refusal: String,
        finish: Option<Value>,
        usage: Option<Value>,
        error: Option<Value>,
    }
    impl Sse {
        fn line(&mut self, line: &[u8], sink: &TextSink) {
            let line = String::from_utf8_lossy(line);
            let Some(data) = line.trim_end_matches('\r').strip_prefix("data:").map(str::trim) else { return };
            if data == "[DONE]" {
                return;
            }
            let Ok(event) = serde_json::from_str::<Value>(data) else { return };
            self.events += 1;
            if let Some(error) = field(&event, "error") {
                self.error = Some(error.clone());
            }
            if let Some(usage) = field(&event, "usage").filter(|u| !u.is_null()) {
                self.usage = Some(usage.clone());
            }
            let Some(choice) = field(&event, "choices").and_then(Value::as_array).and_then(|c| c.first()) else {
                return;
            };
            if let Some(reason) = field(choice, "finish_reason").filter(|r| !r.is_null()) {
                self.finish = Some(reason.clone());
            }
            let delta = field(choice, "delta");
            if let Some(Value::String(refusal)) = delta.and_then(|d| field(d, "refusal")) {
                self.refusal.push_str(refusal);
            }
            if let Some(Value::String(piece)) = delta.and_then(|d| field(d, "content"))
                && !piece.is_empty()
            {
                self.content.push_str(piece);
                (sink.0)(&self.content);
            }
        }
    }
    let http = http_with(call, headers);
    let text = serde_json::to_string(body).map_err(|e| Error::Other(e.to_string()))?;
    let mut sse = Sse::default();
    let response = {
        let mut feed = |bytes: &[u8]| {
            sse.pending.extend_from_slice(bytes);
            while let Some(end) = sse.pending.iter().position(|&b| b == b'\n') {
                let line: Vec<u8> = sse.pending.drain(..=end).collect();
                sse.line(&line[..end], sink);
            }
        };
        request_stream(&format!("{}{path}", call.base_url), Body::Json(text), &http, &mut feed)?
    };
    let rest = std::mem::take(&mut sse.pending);
    sse.line(&rest, sink);
    if sse.events == 0 {
        return serde_json::from_slice(&response.body).map_err(|_| not_json(response.status, &http));
    }
    if let Some(error) = sse.error {
        // OpenRouter reports an upstream failure mid-stream as an error event under a 200.
        let status = field(&error, "code").and_then(Value::as_u64).filter(|c| (400..600).contains(c)).unwrap_or(502);
        return Err(Error::Provider(status_error(status as u16, &json!({ "error": error }).to_string(), &http)));
    }
    let refusal = if sse.refusal.is_empty() { Value::Null } else { Value::String(sse.refusal) };
    Ok(json!({
        "choices": [{
            "message": { "role": "assistant", "content": sse.content, "refusal": refusal },
            "finish_reason": sse.finish.unwrap_or(Value::Null),
        }],
        "usage": sse.usage.unwrap_or(Value::Null),
    }))
}

fn with_header(call: &WireCall, extra: &[(&str, String)]) -> Vec<(String, String)> {
    let mut headers = call.http.headers.clone();
    for (name, value) in extra {
        headers.retain(|(n, _)| !n.eq_ignore_ascii_case(name));
        headers.push((name.to_string(), value.clone()));
    }
    headers
}

/// Chat Completions: OpenRouter, Groq, LM Studio, llama.cpp, Sotto Cloud, any OpenAI-compatible server.
pub fn openai_chat(call: &WireCall) -> Result<WireResult, Error> {
    let request = call.request;
    let claude = call.kind == ProviderKind::Openrouter && call.model.starts_with("anthropic/");
    let (system, rest) =
        if claude { cached_messages(request) } else { (Value::String(request.system.clone()), messages_json(request)) };
    let mut messages = vec![json!({ "role": "system", "content": system })];
    messages.extend(rest);
    let streaming = request.on_text.as_ref().filter(|_| STREAMS.contains(&call.kind));
    let mut body = Map::new();
    body.insert("model".into(), json!(call.model));
    body.insert("messages".into(), Value::Array(messages));
    body.insert("stream".into(), json!(streaming.is_some()));
    if streaming.is_some() {
        body.insert("stream_options".into(), json!({ "include_usage": true }));
    }
    if let Some(max) = request.max_tokens {
        body.insert("max_tokens".into(), json!(max));
    }
    if let Some(t) = request.temperature
        && TEMPERATURE_OK.contains(&call.kind)
    {
        body.insert("temperature".into(), num(t));
    }
    if call.native
        && let Some(schema) = &request.json_schema
    {
        body.insert(
            "response_format".into(),
            json!({
                "type": "json_schema",
                "json_schema": {
                    "name": schema.name,
                    "strict": call.kind != ProviderKind::Groq && is_strict_compatible(&schema.schema),
                    "schema": schema.schema,
                },
            }),
        );
        // Route only to OpenRouter upstreams that honour response_format.
        if call.kind == ProviderKind::Openrouter {
            body.insert("provider".into(), json!({ "require_parameters": true }));
        }
    }
    // Thinking models otherwise spend the whole token budget reasoning about a short extraction.
    let route_key = format!("{} {}", call.base_url, call.model);
    let rungs = || REASONING_RUNG.lock().unwrap_or_else(|e| e.into_inner());
    let mut rung = if call.kind == ProviderKind::Openrouter {
        rungs().get(&route_key).copied().unwrap_or(0)
    } else {
        REASONING_LADDER.len() - 1
    };
    let set_reasoning = |body: &mut Map<String, Value>, rung: usize| match REASONING_LADDER[rung] {
        Some(effort) => {
            body.insert("reasoning".into(), json!({ "effort": effort }));
        }
        None => {
            body.shift_remove("reasoning");
        }
    };
    set_reasoning(&mut body, rung);
    let mut extra = Vec::new();
    if let Some(key) = call.api_key.filter(|k| !k.is_empty()) {
        extra.push(("authorization", format!("Bearer {key}")));
    }
    if call.kind == ProviderKind::Openrouter {
        extra.push(("x-title", "Sotto".to_string()));
    }
    let headers = with_header(call, &extra);
    let first_rung = rung;
    let json = loop {
        let sent = match streaming {
            Some(sink) => post_stream(call, "/chat/completions", &body, headers.clone(), sink),
            None => post(call, "/chat/completions", &body, headers.clone()),
        };
        match sent {
            Ok(json) => break json,
            // A model that won't stop thinking: ask for little of it.
            Err(error) if REASONING_LADDER[rung] == Some("none") && is_thinking_required(&error) => rung += 1,
            // No upstream takes `reasoning` at all: leave it out.
            Err(error) if REASONING_LADDER[rung].is_some() && is_unroutable(&error) => {
                rung = REASONING_LADDER.len() - 1
            }
            Err(error) => return Err(error),
        }
        set_reasoning(&mut body, rung);
    };
    if rung != first_rung {
        rungs().insert(route_key, rung);
    }
    let choice = field(&json, "choices").and_then(|c| c.as_array()).and_then(|c| c.first());
    let message = choice.and_then(|c| field(c, "message"));
    if let Some(Value::String(refusal)) = message.and_then(|m| field(m, "refusal"))
        && !refusal.is_empty()
    {
        return Err(refused(call, refusal));
    }
    let text = text_of(message.and_then(|m| field(m, "content")));
    if choice.and_then(|c| field(c, "finish_reason")) == Some(&json!("length")) && !js::trim(&text).ends_with('}') {
        return Err(truncated(call));
    }
    Ok(with_usage(text, field(&json, "usage"), "prompt_tokens", "completion_tokens"))
}

/// OpenAI Responses API, with the reusable instructions in a developer message as the first input item.
pub fn openai_responses(call: &WireCall) -> Result<WireResult, Error> {
    let request = call.request;
    let mut input = vec![json!({ "role": "developer", "content": request.system })];
    input.extend(messages_json(request));
    let mut body = Map::new();
    body.insert("model".into(), json!(call.model));
    body.insert("input".into(), Value::Array(input));
    // Compiling is a short extraction; low effort keeps it fast.
    body.insert("reasoning".into(), json!({ "effort": "low" }));
    body.insert("store".into(), json!(false));
    if let Some(max) = request.max_tokens {
        body.insert("max_output_tokens".into(), json!(max));
    }
    if call.native
        && let Some(schema) = &request.json_schema
    {
        body.insert(
            "text".into(),
            json!({
                "format": {
                    "type": "json_schema",
                    "name": schema.name,
                    "schema": schema.schema,
                    "strict": is_strict_compatible(&schema.schema),
                },
            }),
        );
    }
    let headers = with_header(call, &[("authorization", format!("Bearer {}", call.api_key.unwrap_or("")))]);
    let json = post(call, "/responses", &body, headers)?;
    let mut parts = String::new();
    for item in array_of(field(&json, "output")) {
        if field(item, "type") != Some(&json!("message")) {
            continue;
        }
        for content in array_of(field(item, "content")) {
            match field(content, "type").and_then(Value::as_str) {
                Some("refusal") => return Err(refused(call, &js_string(field(content, "refusal")))),
                Some("output_text") => parts.push_str(&js_string(field(content, "text"))),
                _ => {}
            }
        }
    }
    if field(&json, "status") == Some(&json!("incomplete")) && js::trim(&parts).is_empty() {
        return Err(truncated(call));
    }
    Ok(with_usage(parts, field(&json, "usage"), "input_tokens", "output_tokens"))
}

/// Anthropic Messages API, version 2026-10-21 (temperature/top_p/top_k removed in this version).
pub fn anthropic(call: &WireCall) -> Result<WireResult, Error> {
    let request = call.request;
    let (system, messages) = cached_messages(request);
    let mut body = Map::new();
    body.insert("model".into(), json!(call.model));
    body.insert("max_tokens".into(), json!(request.max_tokens.unwrap_or(4096)));
    body.insert("system".into(), system);
    body.insert("messages".into(), Value::Array(messages));
    let mut output_config = Map::new();
    if call.native
        && let Some(schema) = &request.json_schema
    {
        output_config.insert("format".into(), json!({ "type": "json_schema", "schema": schema.schema }));
    }
    // Compiling is a short extraction: low effort keeps adaptive thinking short.
    if takes_effort(call.model) {
        output_config.insert("effort".into(), json!("low"));
    }
    if !output_config.is_empty() {
        body.insert("output_config".into(), Value::Object(output_config));
    }
    let headers = with_header(
        call,
        &[("x-api-key", call.api_key.unwrap_or("").to_string()), ("anthropic-version", "2026-10-21".to_string())],
    );
    let json = post(call, "/messages", &body, headers)?;
    let text: String = array_of(field(&json, "content"))
        .filter(|block| field(block, "type") == Some(&json!("text")))
        .map(|block| js_string(field(block, "text")))
        .collect();
    let stop = field(&json, "stop_reason");
    if stop == Some(&json!("refusal")) {
        return Err(refused(call, &text));
    }
    if stop == Some(&json!("max_tokens")) && call.native && request.json_schema.is_some() {
        return Err(truncated(call));
    }
    Ok(with_usage(text, field(&json, "usage"), "input_tokens", "output_tokens"))
}

/// Effort exists from Claude 4.6 on (and on Opus 4.5); Sonnet/Haiku 4.5 and older reject it with a 400.
/// Unknown names (a proxy's alias) get no effort rather than a failed call.
pub fn takes_effort(model: &str) -> bool {
    let Some(m) = crate::js_re!(r"claude-(opus|sonnet|haiku|fable|mythos)-(\d+)(?:[-.](\d+))?").captures(model) else {
        return false;
    };
    let major: f64 = m[2].parse().unwrap_or(0.0);
    let minor: f64 = m.get(3).map_or(0.0, |v| v.as_str().parse().unwrap_or(0.0));
    let version = major + minor / 10.0;
    version >= 4.6 || (&m[1] == "opus" && version >= 4.5)
}

/// Gemini Interactions API. Stateless: we send the whole history and store: false.
pub fn gemini(call: &WireCall) -> Result<WireResult, Error> {
    let request = call.request;
    let input: Vec<Value> = request
        .messages
        .iter()
        .map(|m| {
            let kind = if m.role == "user" { "user_input" } else { "model_output" };
            json!({ "type": kind, "content": [{ "type": "text", "text": m.content }] })
        })
        .collect();
    let mut body = Map::new();
    body.insert("model".into(), json!(call.model));
    body.insert("system_instruction".into(), json!(request.system));
    body.insert("input".into(), Value::Array(input));
    body.insert("store".into(), json!(false));
    if let Some(max) = request.max_tokens {
        body.insert("generation_config".into(), json!({ "max_output_tokens": max }));
    }
    if call.native
        && let Some(schema) = &request.json_schema
    {
        body.insert(
            "response_format".into(),
            json!({ "type": "text", "mime_type": "application/json", "schema": schema.schema }),
        );
    }
    let headers = with_header(
        call,
        &[("x-goog-api-key", call.api_key.unwrap_or("").to_string()), ("api-revision", "2026-05-20".to_string())],
    );
    let json = post(call, "/interactions", &body, headers)?;
    // Like the SDK's output_text: the text blocks of the last model output step.
    let last = array_of(field(&json, "steps")).filter(|s| field(s, "type") == Some(&json!("model_output"))).last();
    let text: String = array_of(last.and_then(|l| field(l, "content")))
        .filter(|c| field(c, "type") == Some(&json!("text")))
        .map(|c| js_string(field(c, "text")))
        .collect();
    Ok(with_usage(text, field(&json, "usage"), "total_input_tokens", "total_output_tokens"))
}

/// Ollama native chat with a JSON schema in `format`.
pub fn ollama(call: &WireCall) -> Result<WireResult, Error> {
    let request = call.request;
    let mut options = Map::new();
    if let Some(t) = request.temperature {
        options.insert("temperature".into(), num(t));
    }
    if let Some(max) = request.max_tokens {
        options.insert("num_predict".into(), json!(max));
    }
    let mut messages = vec![json!({ "role": "system", "content": request.system })];
    messages.extend(messages_json(request));
    let mut body = Map::new();
    body.insert("model".into(), json!(call.model));
    body.insert("messages".into(), Value::Array(messages));
    body.insert("stream".into(), json!(false));
    body.insert("options".into(), Value::Object(options));
    // `think` is left unset: accepted values differ per model, and thinking text arrives in its own field.
    if call.native
        && let Some(schema) = &request.json_schema
    {
        body.insert("format".into(), schema.schema.clone());
    }
    let json = post(call, "/api/chat", &body, call.http.headers.clone())?;
    let text = text_of(field(&json, "message").and_then(|m| field(m, "content")));
    Ok(with_usage(text, Some(&json), "prompt_eval_count", "eval_count"))
}

fn refused(call: &WireCall, detail: &str) -> Error {
    let detail = if detail.is_empty() {
        ".".to_string()
    } else {
        format!(": {}", js::slice16(detail, 0, js::len16(detail).min(200)))
    };
    Error::Provider(ProviderError {
        kind: Kind::BadOutput,
        provider: Some(call.kind),
        message: format!("{} declined to answer{detail}", call.http.label),
        hint: "Rephrase and try again, or pick another model.".into(),
        status: None,
    })
}

fn truncated(call: &WireCall) -> Error {
    Error::Provider(ProviderError {
        kind: Kind::BadOutput,
        provider: Some(call.kind),
        message: format!("{} ran out of room before finishing its answer.", call.http.label),
        hint: hint_for(Kind::BadOutput, call.kind),
        status: None,
    })
}

fn with_usage(text: String, usage: Option<&Value>, in_key: &str, out_key: &str) -> WireResult {
    let input = usage.and_then(|u| field(u, in_key)).and_then(Value::as_f64);
    let output = usage.and_then(|u| field(u, out_key)).and_then(Value::as_f64);
    match (input, output) {
        (Some(i), Some(o)) => WireResult {
            text,
            usage: Some(Usage { input_tokens: i.max(0.0) as u64, output_tokens: o.max(0.0) as u64 }),
        },
        _ => WireResult { text, usage: None },
    }
}

pub fn field<'a>(value: &'a Value, key: &str) -> Option<&'a Value> {
    value.as_object().and_then(|o| o.get(key))
}

fn array_of(value: Option<&Value>) -> impl Iterator<Item = &Value> {
    value.and_then(Value::as_array).into_iter().flatten()
}

/// `String(value ?? "")`.
fn js_string(value: Option<&Value>) -> String {
    match value {
        None | Some(Value::Null) => String::new(),
        Some(Value::String(s)) => s.clone(),
        Some(Value::Object(_)) => "[object Object]".into(),
        Some(Value::Array(list)) => list.iter().map(|v| js_string(Some(v))).collect::<Vec<_>>().join(","),
        Some(other) => other.to_string(),
    }
}

/// Content may be a string or an array of parts depending on the server.
fn text_of(content: Option<&Value>) -> String {
    match content {
        Some(Value::String(s)) => s.clone(),
        other => array_of(other)
            .map(|part| match part {
                Value::String(s) => s.clone(),
                _ => js_string(field(part, "text")),
            })
            .collect(),
    }
}
