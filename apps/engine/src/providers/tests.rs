//! Ported from packages/providers/test: wire, llm, schema-transcribe, discover, cloud, fallback and warm.

use super::auto::*;
use super::catalog::tier_for;
use super::cloud::*;
use super::discover::*;
use super::fake::*;
use super::fallback::with_fallback;
use super::llm::*;
use super::schema::tests::intent_schema;
use super::transcribe::*;
use super::warm::warm_target;
use super::wire::takes_effort;
use crate::cancel::Cancel;
use crate::contracts::*;
use crate::error::{Error, ProviderErrorKind as Kind};
use serde_json::{Value, json};
use std::time::{Duration, Instant};

fn valid_intent() -> Value {
    json!({ "outcome": "A sunlit room in three.js", "specifics": ["light up a wall the sun never touches"] })
}

fn schema_spec() -> Option<JsonSchemaSpec> {
    Some(JsonSchemaSpec { name: "intent".into(), schema: intent_schema(), defaults: None })
}

fn request() -> LlmRequest {
    LlmRequest {
        system: "Compile the user's intent.".into(),
        messages: vec![LlmMessage::user("make the room feel sunlit")],
        json_schema: schema_spec(),
        max_tokens: Some(800),
        temperature: Some(0.2),
        ..Default::default()
    }
}

/// A fixed worked example, then the real request: the shape core's intent call has.
fn with_example() -> LlmRequest {
    LlmRequest {
        messages: vec![
            LlmMessage::user("example ramble"),
            LlmMessage::assistant("example answer"),
            LlmMessage::user("make the room feel sunlit"),
        ],
        cache_prefix: Some(2),
        ..request()
    }
}

fn cached_text(text: &str) -> Value {
    json!([{ "type": "text", "text": text, "cache_control": { "type": "ephemeral" } }])
}

fn chat(content: &str) -> Reply {
    json(json!({ "choices": [{ "message": { "content": content } }] }))
}

fn llm(target: ProviderTarget) -> ProviderLlm {
    create_llm(&target, None).unwrap()
}

fn provider_error(result: Result<impl Sized, Error>) -> crate::error::ProviderError {
    match result {
        Err(Error::Provider(p)) => p,
        Err(other) => panic!("expected a provider error, got {other:?}"),
        Ok(_) => panic!("expected an error"),
    }
}

fn parsed(text: &str) -> Value {
    serde_json::from_str(text).unwrap()
}

// ── Chat Completions wire ───────────────────────────────────────────────────

#[test]
fn openrouter_bearer_key_strict_json_schema_require_parameters_no_temperature() {
    let server = fake_server(|_, _| {
        json(json!({
            "choices": [{ "message": { "role": "assistant", "content": valid_intent().to_string() }, "finish_reason": "stop" }],
            "usage": { "prompt_tokens": 120, "completion_tokens": 30 },
        }))
    });
    let llm = llm(ProviderTarget::new(ProviderKind::Openrouter, "anthropic/claude-haiku-5.5")
        .key("sk-or-test")
        .at(&format!("{}/api/v1", server.url)));
    let res = llm.complete(&request()).unwrap();
    assert_eq!(llm.id(), "openrouter/anthropic/claude-haiku-5.5");
    assert_eq!(parsed(&res.text), valid_intent());
    assert_eq!(res.usage, Some(Usage { input_tokens: 120, output_tokens: 30 }));
    let sent = server.request(0);
    assert_eq!(sent.path, "/api/v1/chat/completions");
    assert_eq!(sent.header("authorization"), Some("Bearer sk-or-test"));
    let body = sent.json();
    assert_eq!(
        body["messages"],
        json!([{ "role": "system", "content": "Compile the user's intent." }, { "role": "user", "content": "make the room feel sunlit" }])
    );
    assert_eq!(
        body["response_format"],
        json!({ "type": "json_schema", "json_schema": { "name": "intent", "strict": true, "schema": intent_schema() } })
    );
    assert_eq!(body["provider"], json!({ "require_parameters": true }));
    assert_eq!(body["max_tokens"], json!(800));
    assert!(body.get("temperature").is_none());
    assert_eq!(body["reasoning"], json!({ "effort": "none" }));
}

fn unroutable() -> Reply {
    json_status(
        json!({ "error": { "message": "No endpoints found that can handle the requested parameters.", "code": 404 } }),
        404,
    )
}

#[test]
fn openrouter_a_model_that_cant_take_reasoning_or_schemas_still_compiles() {
    let server = fake_server(|_, i| if i < 2 { unroutable() } else { chat(&valid_intent().to_string()) });
    let llm = llm(ProviderTarget::new(ProviderKind::Openrouter, "meta-llama/llama-4-maverick")
        .key("sk-or-test")
        .at(&format!("{}/api/v1", server.url)));
    assert_eq!(parsed(&llm.complete(&request()).unwrap().text), valid_intent());
    let bodies: Vec<Value> = server.requests().into_iter().map(|r| r.body.unwrap()).collect();
    assert_eq!(bodies[0]["reasoning"], json!({ "effort": "none" }));
    assert!(bodies[1].get("reasoning").is_none());
    assert!(bodies[1].get("response_format").is_some());
    // Then no native schema, so no require_parameters: instructed and validated locally.
    assert!(bodies[2].get("response_format").is_none());
    assert!(bodies[2].get("provider").is_none());
}

#[test]
fn openrouter_a_model_found_not_to_reason_isnt_asked_again_in_the_same_process() {
    let server = fake_server(|_, i| if i == 0 { unroutable() } else { chat(&valid_intent().to_string()) });
    let target =
        ProviderTarget::new(ProviderKind::Openrouter, "x/no-think").key("k").at(&format!("{}/api/v1", server.url));
    llm(target.clone()).complete(&request()).unwrap();
    llm(target).complete(&request()).unwrap();
    assert_eq!(server.requests().len(), 3);
    assert!(server.request(2).json().get("reasoning").is_none());
}

/// A request that wants the reply as it streams, and what it was shown.
fn streaming() -> (LlmRequest, std::sync::Arc<std::sync::Mutex<Vec<String>>>) {
    let seen = std::sync::Arc::new(std::sync::Mutex::new(Vec::new()));
    let into = seen.clone();
    let sink = TextSink(std::sync::Arc::new(move |text: &str| into.lock().unwrap().push(text.to_string())));
    (LlmRequest { on_text: Some(sink), ..request() }, seen)
}

fn sse(events: &[Value]) -> Reply {
    let mut body: String = events.iter().map(|e| format!("data: {e}\n\n")).collect();
    body.push_str(": keep-alive comment\n\ndata: [DONE]\n\n");
    Reply::text(200, &body).header("content-type", "text/event-stream")
}

#[test]
fn chat_streams_when_asked_and_hands_over_the_text_so_far() {
    let text = valid_intent().to_string();
    let (head, tail) = (text[..20].to_string(), text[20..].to_string());
    let server = fake_server(move |_, _| {
        sse(&[
            json!({ "choices": [{ "delta": { "role": "assistant", "content": "" }, "finish_reason": null }] }),
            json!({ "choices": [{ "delta": { "content": head }, "finish_reason": null }] }),
            json!({ "choices": [{ "delta": { "content": tail }, "finish_reason": "stop" }] }),
            json!({ "choices": [], "usage": { "prompt_tokens": 90, "completion_tokens": 12 } }),
        ])
    });
    let (req, seen) = streaming();
    let llm =
        llm(ProviderTarget::new(ProviderKind::Openrouter, "x/model").key("k").at(&format!("{}/api/v1", server.url)));
    let res = llm.complete(&req).unwrap();
    assert_eq!(parsed(&res.text), valid_intent());
    assert_eq!(res.usage, Some(Usage { input_tokens: 90, output_tokens: 12 }));
    assert_eq!(*seen.lock().unwrap(), vec![text[..20].to_string(), text.clone()]);
    let body = server.request(0).json().clone();
    assert_eq!(body["stream"], json!(true));
    assert_eq!(body["stream_options"], json!({ "include_usage": true }));
    // Without a sink, the same call doesn't stream.
    let server = fake_server(|_, _| chat(&valid_intent().to_string()));
    let plain = super::llm::create_llm(
        &ProviderTarget::new(ProviderKind::Openrouter, "x/model").key("k").at(&format!("{}/api/v1", server.url)),
        None,
    )
    .unwrap();
    plain.complete(&request()).unwrap();
    assert_eq!(server.request(0).json()["stream"], json!(false));
    assert!(server.request(0).json().get("stream_options").is_none());
}

#[test]
fn chat_streaming_copes_with_servers_that_answer_in_one_piece_and_with_errors_mid_stream() {
    let server = fake_server(|_, _| chat(&valid_intent().to_string()));
    let (req, seen) = streaming();
    let target = ProviderTarget::new(ProviderKind::OpenaiCompatible, "m").at(&format!("{}/v1", server.url));
    assert_eq!(parsed(&llm(target).complete(&req).unwrap().text), valid_intent());
    assert!(seen.lock().unwrap().is_empty());

    let server = fake_server(|_, _| {
        sse(&[
            json!({ "choices": [{ "delta": { "content": "{\"outcome\":" } }] }),
            json!({ "error": { "message": "Upstream provider went away", "code": 502 } }),
        ])
    });
    let (req, _) = streaming();
    let target =
        ProviderTarget::new(ProviderKind::Openrouter, "x/model").key("k").at(&format!("{}/api/v1", server.url));
    let error = provider_error(llm(target).complete(&req));
    assert_eq!(error.status, Some(502));
    assert!(error.message.contains("Upstream provider went away"), "{}", error.message);
}

#[test]
fn openrouter_a_model_that_must_think_is_asked_for_low_effort_and_remembered() {
    let mandatory = || {
        json_status(
            json!({ "error": { "message": "Reasoning is mandatory for this endpoint and cannot be disabled.", "code": 400 } }),
            400,
        )
    };
    let server = fake_server(move |_, i| if i == 0 { mandatory() } else { chat(&valid_intent().to_string()) });
    let target =
        ProviderTarget::new(ProviderKind::Openrouter, "x/always-thinks").key("k").at(&format!("{}/api/v1", server.url));
    assert_eq!(parsed(&llm(target.clone()).complete(&request()).unwrap().text), valid_intent());
    llm(target).complete(&request()).unwrap();
    let efforts: Vec<Value> = server.requests().into_iter().map(|r| r.body.unwrap()["reasoning"].clone()).collect();
    assert_eq!(efforts, vec![json!({ "effort": "none" }), json!({ "effort": "low" }), json!({ "effort": "low" })]);
}

#[test]
fn openrouter_claude_cache_control_ends_the_stable_prefix_other_models_get_plain_strings() {
    let server = fake_server(|_, _| chat(&valid_intent().to_string()));
    let base = format!("{}/api/v1", server.url);
    llm(ProviderTarget::new(ProviderKind::Openrouter, "anthropic/claude-haiku-5.5").key("k").at(&base))
        .complete(&with_example())
        .unwrap();
    llm(ProviderTarget::new(ProviderKind::Openrouter, "google/gemini-3.8-flash").key("k").at(&base))
        .complete(&with_example())
        .unwrap();
    let system = json!({ "role": "system", "content": "Compile the user's intent." });
    assert_eq!(
        server.request(0).json()["messages"],
        json!([
            system,
            { "role": "user", "content": "example ramble" },
            { "role": "assistant", "content": cached_text("example answer") },
            { "role": "user", "content": "make the room feel sunlit" },
        ])
    );
    assert_eq!(
        server.request(1).json()["messages"],
        json!([
            system,
            { "role": "user", "content": "example ramble" },
            { "role": "assistant", "content": "example answer" },
            { "role": "user", "content": "make the room feel sunlit" },
        ])
    );
}

#[test]
fn groq_best_effort_schema_and_temperature_passed_through() {
    let server = fake_server(|_, _| chat(&valid_intent().to_string()));
    llm(ProviderTarget::new(ProviderKind::Groq, "openai/gpt-oss-120b").key("gsk").at(&server.url))
        .complete(&request())
        .unwrap();
    let sent = server.request(0);
    assert_eq!(sent.path, "/v1/chat/completions");
    assert_eq!(sent.json()["response_format"]["json_schema"]["strict"], json!(false));
    assert_eq!(sent.json()["temperature"], json!(0.2));
}

#[test]
fn sotto_cloud_device_key_as_bearer_bare_host_gets_v1() {
    let server = fake_server(|_, _| chat(&valid_intent().to_string()));
    llm(ProviderTarget::new(ProviderKind::SottoCloud, "auto").key("sk-sotto-123").at(&server.url))
        .complete(&request())
        .unwrap();
    let sent = server.request(0);
    assert_eq!(sent.path, "/v1/chat/completions");
    assert_eq!(sent.header("authorization"), Some("Bearer sk-sotto-123"));
    assert_eq!(sent.json()["model"], json!("auto"));
}

#[test]
fn lm_studio_needs_no_key_and_content_can_arrive_as_parts() {
    let server = fake_server(|_, _| {
        json(
            json!({ "choices": [{ "message": { "content": [{ "type": "text", "text": valid_intent().to_string() }] } }] }),
        )
    });
    let res = llm(ProviderTarget::new(ProviderKind::Lmstudio, "qwen3-8b").at(&format!("{}/v1", server.url)))
        .complete(&request())
        .unwrap();
    assert_eq!(parsed(&res.text), valid_intent());
    assert_eq!(server.request(0).header("authorization"), None);
}

#[test]
fn plain_text_requests_carry_no_response_format() {
    let server = fake_server(|_, _| chat("hello"));
    let res = llm(ProviderTarget::new(ProviderKind::OpenaiCompatible, "local").at(&format!("{}/v1", server.url)))
        .complete(&LlmRequest { system: "s".into(), messages: vec![LlmMessage::user("hi")], ..Default::default() })
        .unwrap();
    assert_eq!(res.text, "hello");
    assert!(server.request(0).json().get("response_format").is_none());
}

// ── OpenAI Responses wire ───────────────────────────────────────────────────

#[test]
fn responses_developer_message_first_text_format_store_off_low_reasoning() {
    let server = fake_server(|_, _| {
        json(json!({
            "status": "completed",
            "output": [
                { "type": "reasoning", "summary": [] },
                { "type": "message", "content": [{ "type": "output_text", "text": valid_intent().to_string() }] },
            ],
            "usage": { "input_tokens": 90, "output_tokens": 25 },
        }))
    });
    let res =
        llm(ProviderTarget::new(ProviderKind::Openai, "gpt-6.2-sol").key("sk-test").at(&format!("{}/v1", server.url)))
            .complete(&request())
            .unwrap();
    assert_eq!(parsed(&res.text), valid_intent());
    assert_eq!(res.usage, Some(Usage { input_tokens: 90, output_tokens: 25 }));
    let sent = server.request(0);
    assert_eq!(sent.path, "/v1/responses");
    assert_eq!(sent.header("authorization"), Some("Bearer sk-test"));
    let body = sent.json();
    assert_eq!(body["input"][0], json!({ "role": "developer", "content": "Compile the user's intent." }));
    assert_eq!(
        body["text"],
        json!({ "format": { "type": "json_schema", "name": "intent", "schema": intent_schema(), "strict": true } })
    );
    assert_eq!(body["store"], json!(false));
    assert_eq!(body["reasoning"], json!({ "effort": "low" }));
    assert_eq!(body["max_output_tokens"], json!(800));
    assert!(body.get("temperature").is_none());
}

#[test]
fn responses_a_refusal_is_bad_output_not_a_crash() {
    let server = fake_server(|_, _| {
        json(
            json!({ "output": [{ "type": "message", "content": [{ "type": "refusal", "refusal": "I can't help with that." }] }] }),
        )
    });
    let llm = llm(ProviderTarget::new(ProviderKind::Openai, "gpt-6.2-sol").key("k").at(&format!("{}/v1", server.url)));
    assert_eq!(provider_error(llm.complete(&request())).kind, Kind::BadOutput);
}

// ── Anthropic wire ──────────────────────────────────────────────────────────

#[test]
fn anthropic_x_api_key_version_output_config_no_temperature() {
    let server = fake_server(|_, _| {
        json(json!({
            "content": [{ "type": "text", "text": valid_intent().to_string() }],
            "stop_reason": "end_turn",
            "usage": { "input_tokens": 100, "output_tokens": 20 },
        }))
    });
    let res = llm(ProviderTarget::new(ProviderKind::Anthropic, "claude-haiku-5-5").key("sk-ant").at(&server.url))
        .complete(&request())
        .unwrap();
    assert_eq!(parsed(&res.text), valid_intent());
    let sent = server.request(0);
    assert_eq!(sent.path, "/v1/messages");
    assert_eq!(sent.header("x-api-key"), Some("sk-ant"));
    assert_eq!(sent.header("anthropic-version"), Some("2026-10-21"));
    let body = sent.json();
    assert_eq!(body["system"], json!("Compile the user's intent."));
    assert_eq!(body["max_tokens"], json!(800));
    assert_eq!(
        body["output_config"],
        json!({ "format": { "type": "json_schema", "schema": intent_schema() }, "effort": "low" })
    );
    assert!(body.get("temperature").is_none());
}

#[test]
fn anthropic_cache_control_on_the_stable_prefix() {
    let server = fake_server(|_, _| {
        json(json!({ "content": [{ "type": "text", "text": valid_intent().to_string() }], "stop_reason": "end_turn" }))
    });
    let llm = llm(ProviderTarget::new(ProviderKind::Anthropic, "claude-sonnet-5-5").key("k").at(&server.url));
    llm.complete(&with_example()).unwrap();
    llm.complete(&LlmRequest { cache_prefix: Some(0), ..request() }).unwrap();
    let (first, second) = (server.request(0), server.request(1));
    assert_eq!(first.json()["system"], json!("Compile the user's intent."));
    assert_eq!(
        first.json()["messages"],
        json!([
            { "role": "user", "content": "example ramble" },
            { "role": "assistant", "content": cached_text("example answer") },
            { "role": "user", "content": "make the room feel sunlit" },
        ])
    );
    assert_eq!(second.json()["system"], cached_text("Compile the user's intent."));
    assert_eq!(second.json()["messages"], json!([{ "role": "user", "content": "make the room feel sunlit" }]));
}

#[test]
fn effort_only_goes_to_models_that_take_it() {
    assert!(takes_effort("claude-haiku-5-5"));
    assert!(takes_effort("claude-sonnet-4-6"));
    assert!(takes_effort("claude-opus-4-5"));
    assert!(!takes_effort("claude-haiku-4-5"));
    assert!(!takes_effort("claude-sonnet-4-5-20250929"));
    assert!(!takes_effort("my-proxy-alias"));
}

// ── Gemini and Ollama wires ─────────────────────────────────────────────────

#[test]
fn gemini_interactions_api() {
    let server = fake_server(|_, _| {
        json(json!({
            "status": "completed",
            "steps": [
                { "type": "thought", "content": [] },
                { "type": "model_output", "content": [{ "type": "text", "text": valid_intent().to_string() }] },
            ],
            "usage": { "total_input_tokens": 70, "total_output_tokens": 15 },
        }))
    });
    let res = llm(ProviderTarget::new(ProviderKind::Gemini, "gemini-3.8-flash").key("AIza").at(&server.url))
        .complete(&LlmRequest {
            messages: vec![LlmMessage::user("first"), LlmMessage::assistant("ok"), LlmMessage::user("second")],
            ..request()
        })
        .unwrap();
    assert_eq!(parsed(&res.text), valid_intent());
    assert_eq!(res.usage, Some(Usage { input_tokens: 70, output_tokens: 15 }));
    let sent = server.request(0);
    assert_eq!(sent.path, "/v1beta/interactions");
    assert_eq!(sent.header("x-goog-api-key"), Some("AIza"));
    let body = sent.json();
    assert_eq!(body["system_instruction"], json!("Compile the user's intent."));
    assert_eq!(
        body["input"],
        json!([
            { "type": "user_input", "content": [{ "type": "text", "text": "first" }] },
            { "type": "model_output", "content": [{ "type": "text", "text": "ok" }] },
            { "type": "user_input", "content": [{ "type": "text", "text": "second" }] },
        ])
    );
    assert_eq!(
        body["response_format"],
        json!({ "type": "text", "mime_type": "application/json", "schema": intent_schema() })
    );
    assert_eq!(body["store"], json!(false));
    assert_eq!(body["generation_config"], json!({ "max_output_tokens": 800 }));
}

#[test]
fn ollama_api_chat_with_the_schema_in_format() {
    let server = fake_server(|_, _| {
        json(json!({
            "message": { "role": "assistant", "content": valid_intent().to_string() },
            "prompt_eval_count": 50,
            "eval_count": 12,
        }))
    });
    let res = llm(ProviderTarget::new(ProviderKind::Ollama, "qwen3:8b").at(&server.url)).complete(&request()).unwrap();
    assert_eq!(parsed(&res.text), valid_intent());
    assert_eq!(res.usage, Some(Usage { input_tokens: 50, output_tokens: 12 }));
    let sent = server.request(0);
    assert_eq!(sent.path, "/api/chat");
    assert_eq!(sent.json()["format"], intent_schema());
    assert_eq!(sent.json()["stream"], json!(false));
    assert_eq!(sent.json()["options"], json!({ "temperature": 0.2, "num_predict": 800 }));
}

// ── Errors ──────────────────────────────────────────────────────────────────

fn short_request() -> LlmRequest {
    LlmRequest {
        system: "Compile.".into(),
        messages: vec![LlmMessage::user("sunlit room")],
        json_schema: schema_spec(),
        ..Default::default()
    }
}

fn local(url: &str) -> ProviderLlm {
    llm(ProviderTarget::new(ProviderKind::OpenaiCompatible, "m").at(&format!("{url}/v1")))
}

#[test]
fn status_401_is_auth_names_the_env_var_and_where_to_get_a_key() {
    let server = fake_server(|_, _| json_status(json!({ "error": { "message": "Invalid API key" } }), 401));
    let llm =
        llm(ProviderTarget::new(ProviderKind::Openrouter, "x/y").key("bad").at(&format!("{}/api/v1", server.url)));
    let error = provider_error(llm.complete(&short_request()));
    assert_eq!(error.kind, Kind::Auth);
    assert_eq!(error.status, Some(401));
    assert_eq!(error.message, "OpenRouter rejected the key: Invalid API key");
    assert!(error.hint.contains("OPENROUTER_API_KEY"));
    assert!(error.hint.contains("https://openrouter.ai/settings/keys"));
    assert_eq!(server.requests().len(), 1);
}

#[test]
fn a_missing_hosted_key_fails_before_any_request() {
    let error = provider_error(create_llm(&ProviderTarget::new(ProviderKind::Anthropic, "claude-haiku-5-5"), None));
    assert_eq!((error.kind, error.message.as_str()), (Kind::Auth, "No Anthropic key is set."));
}

#[test]
fn openai_compatible_without_a_base_url_is_a_config_error() {
    let error = provider_error(create_llm(&ProviderTarget::new(ProviderKind::OpenaiCompatible, "m"), None));
    assert_eq!(error.kind, Kind::Config);
}

#[test]
fn status_429_is_retried_once_honouring_retry_after() {
    let server = fake_server(|_, i| {
        if i == 0 {
            json_status(json!({ "error": "slow down" }), 429).header("retry-after", "0")
        } else {
            chat(&valid_intent().to_string())
        }
    });
    let res = local(&server.url).complete(&short_request()).unwrap();
    assert_eq!(parsed(&res.text), valid_intent());
    assert_eq!(server.requests().len(), 2);
}

#[test]
fn status_5xx_twice_is_unreachable_with_the_status_in_the_message() {
    let server = fake_server(|_, _| Reply::text(502, "<html>Bad gateway</html>"));
    let error = provider_error(local(&server.url).complete(&short_request()));
    assert_eq!(error.kind, Kind::Unreachable);
    assert!(error.message.contains("(502)"));
    assert!(!error.message.contains("<html>"));
    assert_eq!(server.requests().len(), 2);
}

#[test]
fn status_402_from_openrouter_is_a_credits_problem_with_a_link() {
    let server = fake_server(|_, _| json_status(json!({ "error": { "message": "Insufficient credits" } }), 402));
    let llm = llm(ProviderTarget::new(ProviderKind::Openrouter, "x/y").key("k").at(&format!("{}/api/v1", server.url)));
    let error = provider_error(llm.complete(&short_request()));
    assert_eq!(error.kind, Kind::RateLimit);
    assert_eq!(error.hint, "Add credits at https://openrouter.ai/settings/credits.");
}

#[test]
fn nothing_listening_is_unreachable_with_a_next_step() {
    let llm = llm(ProviderTarget::new(ProviderKind::Ollama, "qwen3:8b").at("http://127.0.0.1:9"));
    let error = provider_error(llm.complete(&short_request()));
    assert_eq!(error.kind, Kind::Unreachable);
    assert_eq!(error.hint, "Start Ollama (ollama serve) and try again.");
}

#[test]
fn a_slow_server_times_out_as_unreachable() {
    let server = fake_server(|_, _| chat("{}").after(300));
    let llm = create_llm(
        &ProviderTarget::new(ProviderKind::OpenaiCompatible, "m").at(&format!("{}/v1", server.url)),
        Some(Duration::from_millis(50)),
    )
    .unwrap();
    assert_eq!(provider_error(llm.complete(&short_request())).kind, Kind::Unreachable);
}

#[test]
fn the_callers_cancel_fails_with_aborted_not_a_provider_error() {
    let server = fake_server(|_, _| chat("{}").after(300));
    let cancel = Cancel::new();
    let canceller = cancel.clone();
    std::thread::spawn(move || {
        std::thread::sleep(Duration::from_millis(20));
        canceller.cancel();
    });
    let started = Instant::now();
    let result = local(&server.url).complete(&LlmRequest { cancel: Some(cancel), ..short_request() });
    assert!(matches!(result, Err(Error::Aborted)), "{result:?}");
    assert!(started.elapsed() < Duration::from_millis(250));
}

// ── Structured output fallbacks ─────────────────────────────────────────────

#[test]
fn a_server_that_rejects_response_format_gets_an_instructed_retry() {
    let server = fake_server(|_, i| {
        if i == 0 {
            return json_status(json!({ "error": { "message": "response_format is not supported" } }), 400);
        }
        chat(&format!("Sure! Here it is:\n```json\n{}\n```", valid_intent()))
    });
    let res = local(&server.url).complete(&short_request()).unwrap();
    assert_eq!(parsed(&res.text), valid_intent());
    let (first, second) = (server.request(0), server.request(1));
    assert!(first.json().get("response_format").is_some());
    assert!(second.json().get("response_format").is_none());
    assert!(second.json()["messages"][0]["content"].as_str().unwrap().contains("Reply with only a JSON object"));
}

#[test]
fn output_that_misses_the_schema_gets_one_repair_turn_listing_the_problems() {
    let server = fake_server(|_, i| {
        if i == 0 { chat(&json!({ "outcome": "x" }).to_string()) } else { chat(&valid_intent().to_string()) }
    });
    let res = local(&server.url).complete(&short_request()).unwrap();
    assert_eq!(parsed(&res.text), valid_intent());
    assert_eq!(server.requests().len(), 2);
    let messages = server.request(1).json()["messages"].as_array().unwrap().clone();
    assert!(messages.last().unwrap()["content"].as_str().unwrap().contains("$.specifics is missing"));
}

#[test]
fn still_wrong_after_repair_is_bad_output() {
    let server = fake_server(|_, _| chat("I think the room should be bright."));
    assert_eq!(provider_error(local(&server.url).complete(&short_request())).kind, Kind::BadOutput);
    assert_eq!(server.requests().len(), 2);
}

#[test]
fn check_model_reports_ok_with_timing_or_the_error_and_its_next_step() {
    let server =
        fake_server(|_, i| if i == 0 { chat(r#"{"ok":true}"#) } else { json_status(json!({ "error": "nope" }), 401) });
    assert!(check_model(&local(&server.url), None).ok);
    let groq = llm(ProviderTarget::new(ProviderKind::Groq, "m").key("k").at(&server.url));
    let bad = check_model(&groq, None);
    assert!(!bad.ok);
    let error = bad.error.unwrap();
    assert!(error.contains("Groq rejected the key"));
    assert!(error.contains("GROQ_API_KEY"));
}

// ── Sotto Cloud errors ──────────────────────────────────────────────────────

fn cloud(url: &str) -> ProviderLlm {
    llm(ProviderTarget::new(ProviderKind::SottoCloud, "auto").key("sk-sotto-x").at(url))
}

#[test]
fn quota_402_says_when_it_resets_and_what_to_do() {
    let server = fake_server(|_, _| {
        json_status(
            json!({ "error": { "message": "Free weekly quota used.", "code": "quota_exceeded", "resets_at": "2026-12-21T00:00:00Z" } }),
            402,
        )
    });
    let error = provider_error(cloud(&server.url).complete(&short_request()));
    assert_eq!(error.kind, Kind::RateLimit);
    assert!(error.message.contains("Free weekly quota used."));
    assert!(error.message.contains("It resets on"));
    assert_eq!(error.hint, "Upgrade your Sotto Cloud plan, or add your own provider key.");
}

#[test]
fn model_requires_pro_is_a_settings_problem_not_a_bad_key() {
    let server = fake_server(|_, _| {
        json_status(json!({ "error": { "message": "sotto-balanced needs Pro.", "code": "model_requires_pro" } }), 403)
    });
    let error = provider_error(cloud(&server.url).complete(&short_request()));
    assert_eq!(error.kind, Kind::Config);
    assert_eq!(error.hint, "Use a model on your plan (sotto-cloud/auto), or upgrade.");
}

#[test]
fn a_long_retry_after_fails_at_once_instead_of_waiting() {
    let server = fake_server(|_, _| {
        json_status(json!({ "error": { "message": "Daily fair-use limit.", "code": "fair_use_limit" } }), 429)
            .header("retry-after", "3600")
    });
    assert_eq!(provider_error(cloud(&server.url).complete(&short_request())).kind, Kind::RateLimit);
    assert_eq!(server.requests().len(), 1);
}

// ── Transcribe ──────────────────────────────────────────────────────────────

const AUDIO: [u8; 8] = [82, 73, 70, 70, 0, 0, 0, 0];

#[test]
fn groq_transcribe_whisper_singular_language_trimmed_prompt() {
    let server = fake_server(|_, _| json(json!({ "text": "  make the room sunlit " })));
    let prompt = "three.js ".repeat(200);
    let result = transcribe(
        &TranscribeTarget { kind: ProviderKind::Groq, api_key: Some("gsk"), base_url: Some(&server.url) },
        &TranscribeRequest { audio: &AUDIO, mime_type: "audio/wav", prompt: Some(&prompt), language: Some("en") },
        None,
        None,
    )
    .unwrap();
    assert_eq!(result.text, "make the room sunlit");
    let sent = server.request(0);
    assert_eq!(sent.path, "/v1/audio/transcriptions");
    assert_eq!(sent.header("authorization"), Some("Bearer gsk"));
    assert_eq!(sent.field("model").as_deref(), Some("whisper-large-v3-turbo"));
    assert_eq!(sent.field("language").as_deref(), Some("en"));
    assert_eq!(sent.field("prompt").unwrap().len(), 800);
    let file = sent.file("file").unwrap();
    assert_eq!(file.filename.as_deref(), Some("audio.wav"));
    assert_eq!(file.data, AUDIO);
}

#[test]
fn openai_transcribe_with_languages_array() {
    let server = fake_server(|_, _| json(json!({ "text": "hello" })));
    let base = format!("{}/v1", server.url);
    transcribe(
        &TranscribeTarget { kind: ProviderKind::Openai, api_key: Some("sk"), base_url: Some(&base) },
        &TranscribeRequest { audio: &AUDIO, mime_type: "audio/mp4", prompt: None, language: Some("fr") },
        None,
        None,
    )
    .unwrap();
    let sent = server.request(0);
    assert_eq!(sent.field("model").as_deref(), Some("gpt-transcribe"));
    assert_eq!(sent.all("languages[]"), ["fr"]);
    assert_eq!(sent.field("language"), None);
    assert_eq!(sent.file("file").unwrap().filename.as_deref(), Some("audio.m4a"));
}

#[test]
fn sotto_cloud_transcribe_lets_the_deployment_pick_the_model() {
    let server = fake_server(|_, _| json(json!({ "text": "hello" })));
    let prompt = "godot ".repeat(300);
    transcribe(
        &TranscribeTarget { kind: ProviderKind::SottoCloud, api_key: Some("sk-sotto-1"), base_url: Some(&server.url) },
        &TranscribeRequest { audio: &AUDIO, mime_type: "audio/webm", prompt: Some(&prompt), language: Some("en") },
        None,
        None,
    )
    .unwrap();
    let sent = server.request(0);
    assert_eq!(sent.path, "/v1/audio/transcriptions");
    assert_eq!(sent.header("authorization"), Some("Bearer sk-sotto-1"));
    assert_eq!(sent.field("model"), None);
    assert_eq!(sent.field("language").as_deref(), Some("en"));
    assert_eq!(sent.field("prompt").unwrap().len(), 800);
}

#[test]
fn transcribe_failures_say_what_to_do() {
    let wav = TranscribeRequest { audio: &AUDIO, mime_type: "audio/wav", prompt: None, language: None };
    let cloud = TranscribeTarget { kind: ProviderKind::SottoCloud, api_key: Some("sk-sotto-1"), base_url: None };
    let error = provider_error(transcribe(&cloud, &wav, None, None));
    assert_eq!((error.kind, error.message.as_str()), (Kind::Config, "Sotto Cloud has no address set."));
    assert_eq!(TRANSCRIBE_KINDS[0], ProviderKind::SottoCloud);
    let groq = TranscribeTarget { kind: ProviderKind::Groq, api_key: Some("k"), base_url: None };
    let aiff = TranscribeRequest { mime_type: "audio/aiff", ..wav };
    let error = provider_error(transcribe(&groq, &aiff, None, None));
    assert_eq!((error.kind, error.hint.as_str()), (Kind::Config, "Send wav, m4a, webm, ogg, mp3 or flac."));
    let openai = TranscribeTarget { kind: ProviderKind::Openai, api_key: None, base_url: None };
    let wav = TranscribeRequest { audio: &AUDIO, mime_type: "audio/wav", prompt: None, language: None };
    assert_eq!(provider_error(transcribe(&openai, &wav, None, None)).kind, Kind::Auth);
}

// ── Discovery and model choice ──────────────────────────────────────────────

#[test]
fn detect_local_finds_ollama_and_lm_studio_skips_embedding_models_stays_under_300_ms() {
    let ollama = fake_server(|req, _| {
        if req.path == "/api/tags" {
            json(json!({ "models": [
                { "name": "qwen3:8b", "details": { "parameter_size": "8.2B" } },
                { "name": "nomic-embed-text:latest", "details": { "parameter_size": "137M" } },
                { "name": "llama3.2:1b", "details": { "parameter_size": "1.2B" } },
            ] }))
        } else {
            json_status(json!({}), 404)
        }
    });
    let lmstudio = fake_server(|req, _| {
        if req.path == "/v1/models" {
            json(json!({ "data": [{ "id": "google/gemma-4-12b" }, { "id": "text-embedding-nomic-embed-text-v1.5" }] }))
        } else {
            json_status(json!({}), 404)
        }
    });
    let endpoints = Endpoints::from([
        (ProviderKind::Ollama, ollama.url.clone()),
        (ProviderKind::Lmstudio, format!("{}/v1", lmstudio.url)),
    ]);
    let started = Instant::now();
    let found = detect_local(&endpoints, None);
    assert!(started.elapsed() < Duration::from_millis(300));
    let o = found.iter().find(|p| p.kind == ProviderKind::Ollama).unwrap();
    assert_eq!((o.label.as_str(), o.local, o.available), ("Ollama (local)", true, true));
    assert_eq!(o.base_url.as_deref(), Some(ollama.url.as_str()));
    assert_eq!(o.models.iter().map(|m| m.id.as_str()).collect::<Vec<_>>(), ["qwen3:8b", "llama3.2:1b"]);
    assert_eq!(o.models[0].label.as_deref(), Some("qwen3:8b (8.2B)"));
    assert_eq!(o.models[0].tier, Some(Tier::Balanced));
    let l = found.iter().find(|p| p.kind == ProviderKind::Lmstudio).unwrap();
    assert_eq!(l.label, "LM Studio (local)");
    assert_eq!(l.base_url, Some(format!("{}/v1", lmstudio.url)));
    assert!(l.available);
    assert_eq!(l.models.iter().map(|m| m.id.as_str()).collect::<Vec<_>>(), ["google/gemma-4-12b"]);
}

#[test]
fn a_slow_or_wrong_server_is_skipped_not_fatal() {
    let slow = fake_server(|_, _| json(json!({ "models": [] })).after(400));
    let wrong = fake_server(|_, _| Reply::text(200, "hello"));
    let endpoints =
        Endpoints::from([(ProviderKind::Ollama, slow.url.clone()), (ProviderKind::Lmstudio, wrong.url.clone())]);
    let found = detect_local(&endpoints, Some(Duration::from_millis(100)));
    assert!(found.iter().all(|p| p.kind == ProviderKind::OpenaiCompatible));
}

#[test]
fn tiers_from_known_metadata_and_parameter_counts() {
    assert_eq!(tier_for("claude-haiku-5-5"), Some(Tier::Fast));
    assert_eq!(tier_for("anthropic/claude-sonnet-5.5"), Some(Tier::Best));
    assert_eq!(tier_for("qwen3:8b"), Some(Tier::Balanced));
    assert_eq!(tier_for("llama3.2:1b"), Some(Tier::Fast));
    assert_eq!(tier_for("llama-3.3-70b-versatile"), Some(Tier::Best));
    assert_eq!(tier_for("mystery-model"), None);
}

fn model(id: &str) -> ModelInfo {
    ModelInfo { id: id.into(), label: None, context_window: None, tier: None }
}

#[test]
fn best_local_model_prefers_a_mid_size_chat_model() {
    let models = [model("llama3.2:1b"), model("nomic-embed-text"), model("qwen3:14b"), model("llama3.3:70b")];
    assert_eq!(best_local_model(&models).unwrap().id, "qwen3:14b");
}

fn local_ollama() -> ProviderInfo {
    ProviderInfo {
        kind: ProviderKind::Ollama,
        label: "Ollama (local)".into(),
        local: true,
        available: true,
        base_url: Some("http://127.0.0.1:11434".into()),
        models: vec![model("qwen3:8b")],
    }
}

fn secrets(pairs: &[(ProviderKind, &str)]) -> Secrets {
    pairs.iter().map(|(k, v)| (*k, v.to_string())).collect()
}

fn picked(kind: ProviderKind, model: &str, base_url: Option<&str>) -> Option<Picked> {
    Some(Picked { kind, model: model.into(), base_url: base_url.map(String::from) })
}

#[test]
fn pick_auto_local_first_then_sotto_cloud_then_keys() {
    use ProviderKind::*;
    let providers =
        list_providers(&secrets(&[(SottoCloud, "lic"), (Openrouter, "k")]), &Endpoints::new(), &[local_ollama()]);
    assert_eq!(pick_auto(&[], &providers), picked(Ollama, "qwen3:8b", Some("http://127.0.0.1:11434")));
    let no_local = list_providers(
        &secrets(&[(SottoCloud, "sk-sotto-1"), (Openrouter, "k")]),
        &Endpoints::from([(SottoCloud, "https://cloud.example".to_string())]),
        &[],
    );
    assert_eq!(pick_auto(&[], &no_local), picked(SottoCloud, "auto", Some("https://cloud.example")));
}

#[test]
fn sotto_cloud_with_a_key_but_no_address_is_unavailable() {
    use ProviderKind::*;
    let providers = list_providers(&secrets(&[(SottoCloud, "sk-sotto-1"), (Openrouter, "k")]), &Endpoints::new(), &[]);
    let cloud = providers.iter().find(|p| p.kind == SottoCloud).unwrap();
    assert!(!cloud.available);
    assert_eq!(cloud.base_url, None);
    assert_eq!(pick_auto(&[], &providers).unwrap().kind, Openrouter);
    assert_eq!(pick_auto(&[SottoCloud], &providers).unwrap().kind, Openrouter);
}

#[test]
fn the_users_order_wins_and_providers_outside_it_still_count() {
    use ProviderKind::*;
    let providers =
        list_providers(&secrets(&[(Openrouter, "k"), (Anthropic, "a")]), &Endpoints::new(), &[local_ollama()]);
    assert_eq!(pick_auto(&[Anthropic], &providers).unwrap().kind, Anthropic);
    assert_eq!(pick_auto(&[Gemini], &providers).unwrap().kind, Ollama);
}

#[test]
fn nothing_usable_is_none() {
    assert_eq!(pick_auto(&[], &list_providers(&Secrets::new(), &Endpoints::new(), &[])), None);
}

#[test]
fn resolve_target_cases() {
    use ProviderKind::*;
    let keys = secrets(&[(Openrouter, "k")]);
    let providers = list_providers(&keys, &Endpoints::new(), &[local_ollama()]);
    let none = Endpoints::new();
    let input = |compile_model| TargetInput {
        compile_model,
        provider_order: &[],
        secrets: &keys,
        endpoints: &none,
        providers: &providers,
    };
    // Explicit spec keeps slashes in the model id and attaches the key.
    assert_eq!(
        resolve_target(&input("openrouter/anthropic/claude-sonnet-5.5")).unwrap(),
        ProviderTarget::new(Openrouter, "anthropic/claude-sonnet-5.5").at("https://openrouter.ai/api/v1").key("k")
    );
    // A bare local provider picks its best installed model.
    let empty = Secrets::new();
    let bare = TargetInput { secrets: &empty, ..input("ollama") };
    assert_eq!(resolve_target(&bare).unwrap(), ProviderTarget::new(Ollama, "qwen3:8b").at("http://127.0.0.1:11434"));
    // Auto with nothing available explains how to fix it.
    let nothing = list_providers(&Secrets::new(), &Endpoints::new(), &[]);
    let error = provider_error(resolve_target(&TargetInput { secrets: &empty, providers: &nothing, ..input("auto") }));
    assert_eq!((error.kind, error.message.as_str()), (Kind::Config, "No model is available to compile with."));
}

#[test]
fn a_key_only_goes_to_the_address_it_was_configured_for() {
    use ProviderKind::*;
    let probed = ProviderInfo {
        kind: OpenaiCompatible,
        label: "Local server on :8080".into(),
        local: true,
        available: true,
        base_url: Some("http://127.0.0.1:8080/v1".into()),
        models: vec![model("qwen3-8b")],
    };
    let endpoints = Endpoints::from([(OpenaiCompatible, "https://llm.internal.example/v1".to_string())]);
    let keys = secrets(&[(OpenaiCompatible, "remote-key")]);
    let providers = list_providers(&keys, &endpoints, &[probed]);
    let input = |compile_model| TargetInput {
        compile_model,
        provider_order: &[],
        secrets: &keys,
        endpoints: &endpoints,
        providers: &providers,
    };
    assert_eq!(
        resolve_target(&input("auto")).unwrap(),
        ProviderTarget::new(OpenaiCompatible, "qwen3-8b").at("http://127.0.0.1:8080/v1")
    );
    assert_eq!(
        resolve_target(&input("openai-compatible/big")).unwrap(),
        ProviderTarget::new(OpenaiCompatible, "big").at("https://llm.internal.example/v1").key("remote-key")
    );
    let none = Endpoints::new();
    let unconfigured = TargetInput { endpoints: &none, ..input("openai-compatible/qwen3-8b") };
    assert_eq!(resolve_target(&unconfigured).unwrap().api_key, None);
}

#[test]
fn unknown_providers_are_config_errors_listing_the_real_ones() {
    assert_eq!(provider_error(parse_model_spec("mistral/large")).kind, Kind::Config);
    assert_eq!(parse_model_spec("ollama").unwrap(), (ProviderKind::Ollama, None));
}

fn env(pairs: &[(&str, &str)]) -> std::collections::HashMap<String, String> {
    pairs.iter().map(|(k, v)| (k.to_string(), v.to_string())).collect()
}

#[test]
fn env_keys_overridden_by_keys_the_app_hands_over() {
    use ProviderKind::*;
    let got = resolve_secrets(
        &env(&[("OPENROUTER_API_KEY", "env-or"), ("ANTHROPIC_API_KEY", " "), ("SOTTO_CLOUD_KEY", "sk-sotto-1")]),
        &secrets(&[(Openrouter, "app-or")]),
    );
    assert_eq!(got, secrets(&[(Openrouter, "app-or"), (SottoCloud, "sk-sotto-1")]));
}

#[test]
fn ollama_host_in_its_usual_shapes() {
    use ProviderKind::*;
    let none = Endpoints::new();
    assert_eq!(resolve_endpoints(&env(&[("OLLAMA_HOST", "0.0.0.0")]), &none)[&Ollama], "http://127.0.0.1:11434");
    assert_eq!(
        resolve_endpoints(&env(&[("OLLAMA_HOST", "localhost:11500")]), &none)[&Ollama],
        "http://localhost:11500"
    );
    let configured = Endpoints::from([(Ollama, "http://box:1".to_string())]);
    assert_eq!(resolve_endpoints(&env(&[("OLLAMA_HOST", "x")]), &configured)[&Ollama], "http://box:1");
    assert_eq!(
        resolve_endpoints(&env(&[("SOTTO_CLOUD_URL", "http://localhost:8787")]), &none)[&SottoCloud],
        "http://localhost:8787"
    );
}

// ── Sotto Cloud account ─────────────────────────────────────────────────────

fn account() -> Value {
    json!({
        "plan": "free",
        "usage": {
            "compiles": { "used": 3, "limit": 100 },
            "transcriptions": { "used": 0, "limit": 300 },
            "resetsAt": "2026-12-21T00:00:00.000Z",
        },
        "subscription": null,
        "devices": [{
            "id": "k1",
            "createdAt": "2026-12-15T10:00:00.000Z",
            "lastUsedAt": "2026-12-15T10:00:00.000Z",
            "current": true,
        }],
        "deviceLimit": 3,
    })
}

const DEVICE: &str = "0f6c1a2e-1b9d-4c55-9a51-3f0f5f2f9b10";

fn at(url: &str) -> CloudOptions<'_> {
    CloudOptions { base_url: Some(url), cancel: None, timeout: None }
}

#[test]
fn trial_posts_the_device_id_and_returns_the_key_with_its_account() {
    let server = fake_server(|_, _| json(json!({ "apiKey": "sk-sotto-abc", "account": account() })));
    let (key, got) = cloud_trial(DEVICE, &at(&server.url)).unwrap();
    assert_eq!(key, "sk-sotto-abc");
    assert_eq!(got["usage"]["compiles"], json!({ "used": 3, "limit": 100 }));
    assert_eq!(got, account());
    let sent = server.request(0);
    assert_eq!(sent.method, "POST");
    assert_eq!(sent.path, "/v1/license/trial");
    assert_eq!(sent.body, Some(json!({ "deviceId": DEVICE })));
    assert_eq!(sent.header("authorization"), None);
}

#[test]
fn status_reads_v1_account_with_the_device_key() {
    let server = fake_server(|_, _| {
        let mut a = account();
        a["plan"] = json!("pro");
        a["usage"]["fairUsePerDay"] = json!(2000);
        json(a)
    });
    let base = format!("{}/v1", server.url);
    let got = cloud_account(Some("sk-sotto-abc"), &at(&base)).unwrap();
    assert_eq!(got["plan"], json!("pro"));
    assert_eq!(got["usage"]["fairUsePerDay"], json!(2000));
    assert_eq!(server.request(0).path, "/v1/account");
    assert_eq!(server.request(0).header("authorization"), Some("Bearer sk-sotto-abc"));
}

#[test]
fn no_address_no_key_or_a_bad_device_id_fail_before_any_request() {
    let none = CloudOptions { base_url: None, cancel: None, timeout: None };
    let error = provider_error(cloud_account(Some("sk-sotto-abc"), &none));
    assert_eq!((error.kind, error.message.as_str()), (Kind::Config, "Sotto Cloud has no address set."));
    let error = provider_error(cloud_account(None, &at("http://127.0.0.1:9")));
    assert_eq!(
        (error.kind, error.hint.as_str()),
        (Kind::Auth, "Get a free one with: sotto cloud trial (then set SOTTO_CLOUD_KEY).")
    );
    assert_eq!(provider_error(cloud_trial("short", &at("http://127.0.0.1:9"))).kind, Kind::Config);
}

#[test]
fn the_servers_errors_come_through_as_provider_errors() {
    let server = fake_server(|_, _| {
        json_status(
            json!({ "error": { "message": "Too many new trials from this network today.", "code": "trial_limit" } }),
            429,
        )
        .header("retry-after", "40000")
    });
    let error = provider_error(cloud_trial(DEVICE, &at(&server.url)));
    assert_eq!(error.kind, Kind::RateLimit);
    assert!(error.message.contains("Too many new trials"));
    let server = fake_server(|_, _| {
        json_status(json!({ "error": { "message": "Invalid API key.", "code": "invalid_api_key" } }), 401)
    });
    assert_eq!(provider_error(cloud_account(Some("sk-sotto-revoked"), &at(&server.url))).kind, Kind::Auth);
}

#[test]
fn a_reply_that_isnt_an_account_is_bad_output() {
    assert_eq!(parse_account(&json!({ "plan": "gold" })), None);
    let server = fake_server(|_, _| json(json!({ "hello": "world" })));
    assert_eq!(provider_error(cloud_account(Some("sk-sotto-abc"), &at(&server.url))).kind, Kind::BadOutput);
}

// ── Fallback ────────────────────────────────────────────────────────────────

fn plain() -> LlmRequest {
    LlmRequest { system: "s".into(), messages: vec![LlmMessage::user("hi")], ..Default::default() }
}

fn llm_at(server: &FakeServer, model: &str, timeout: Option<Duration>) -> Box<dyn Llm> {
    Box::new(
        create_llm(
            &ProviderTarget::new(ProviderKind::OpenaiCompatible, model).at(&format!("{}/v1", server.url)),
            timeout,
        )
        .unwrap(),
    )
}

#[test]
fn a_provider_that_keeps_failing_with_5xx_hands_over_once() {
    let down = fake_server(|_, _| {
        json_status(json!({ "error": { "message": "overloaded" } }), 503).header("retry-after", "0")
    });
    let up = fake_server(|_, _| chat("from the fallback"));
    let llm = with_fallback(llm_at(&down, "m1", None), llm_at(&up, "m2", None));
    assert_eq!(llm.complete(&plain()).unwrap().text, "from the fallback");
    assert_eq!(down.requests().len(), 2); // its own retry first
    assert_eq!(llm.id(), "openai-compatible/m2");
}

#[test]
fn a_timeout_hands_over_too() {
    let slow = fake_server(|_, _| chat("late").after(300));
    let up = fake_server(|_, _| chat("on time"));
    let llm = with_fallback(llm_at(&slow, "m1", Some(Duration::from_millis(50))), llm_at(&up, "m2", None));
    assert_eq!(llm.complete(&plain()).unwrap().text, "on time");
}

#[test]
fn auth_bad_requests_and_cancellation_never_hand_over() {
    let rejected = fake_server(|_, _| json_status(json!({ "error": { "message": "bad key" } }), 401));
    let spare = fake_server(|_, _| chat("should not be asked"));
    let error =
        provider_error(with_fallback(llm_at(&rejected, "m1", None), llm_at(&spare, "m2", None)).complete(&plain()));
    assert_eq!(error.kind, Kind::Auth);

    let hanging = fake_server(|_, _| chat("never").after(1000));
    let cancel = Cancel::new();
    let canceller = cancel.clone();
    std::thread::spawn(move || {
        std::thread::sleep(Duration::from_millis(30));
        canceller.cancel();
    });
    let result = with_fallback(llm_at(&hanging, "m3", None), llm_at(&spare, "m2", None))
        .complete(&LlmRequest { cancel: Some(cancel), ..plain() });
    assert!(result.is_err());
    assert_eq!(spare.requests().len(), 0);
}

#[test]
fn when_both_are_down_the_primarys_error_is_reported() {
    let down = fake_server(|_, _| {
        json_status(json!({ "error": { "message": "primary down" } }), 500).header("retry-after", "0")
    });
    let also = fake_server(|_, _| {
        json_status(json!({ "error": { "message": "fallback down" } }), 500).header("retry-after", "0")
    });
    let error = provider_error(with_fallback(llm_at(&down, "m1", None), llm_at(&also, "m2", None)).complete(&plain()));
    assert!(error.message.contains("primary down"));
}

// ── Warm ────────────────────────────────────────────────────────────────────

#[test]
fn hosted_warm_is_one_bodiless_head_to_the_api_base_without_a_key() {
    let server = fake_server(|_, _| Reply::text(404, "not here"));
    let target = ProviderTarget::new(ProviderKind::Openrouter, "anthropic/claude-haiku-5.5")
        .key("sk-or-secret")
        .at(&format!("{}/api/v1", server.url));
    assert!(warm_target(&target, None));
    let sent = server.requests();
    assert_eq!(sent.len(), 1);
    assert_eq!(sent[0].method, "HEAD");
    assert_eq!(sent[0].path, "/api/v1");
    assert_eq!(sent[0].header("authorization"), None);
}

#[test]
fn ollama_warm_is_an_empty_chat_that_loads_the_model() {
    let server = fake_server(|_, _| json(json!({ "model": "qwen3:8b", "done": true, "done_reason": "load" })));
    assert!(warm_target(&ProviderTarget::new(ProviderKind::Ollama, "qwen3:8b").at(&server.url), None));
    assert_eq!(server.request(0).path, "/api/chat");
    assert_eq!(server.request(0).body, Some(json!({ "model": "qwen3:8b", "messages": [] })));
}

#[test]
fn offline_unconfigured_or_slow_warm_is_false_never_a_failure() {
    assert!(!warm_target(&ProviderTarget::new(ProviderKind::OpenaiCompatible, "m").at("http://127.0.0.1:9/v1"), None));
    assert!(!warm_target(&ProviderTarget::new(ProviderKind::OpenaiCompatible, "m"), None));
    let server = fake_server(|_, _| Reply::text(200, "").after(500));
    assert!(!warm_target(
        &ProviderTarget::new(ProviderKind::Groq, "m").at(&server.url),
        Some(Duration::from_millis(50))
    ));
}

/// A pooled connection that drops after the reply has started must not be retried: the retry would send the
/// compile a second time (paid twice) and append a second stream to the half-read first one.
#[test]
fn a_pooled_connection_dropping_mid_stream_is_not_sent_again() {
    use std::io::{BufRead, BufReader, Read, Write};
    use std::sync::atomic::{AtomicUsize, Ordering};
    fn read_request(reader: &mut BufReader<std::net::TcpStream>) -> bool {
        let mut len = 0usize;
        loop {
            let mut line = String::new();
            if reader.read_line(&mut line).unwrap_or(0) == 0 {
                return false;
            }
            if let Some(v) = line.to_ascii_lowercase().strip_prefix("content-length:") {
                len = v.trim().parse().unwrap();
            }
            if line == "\r\n" {
                break;
            }
        }
        let mut body = vec![0; len];
        reader.read_exact(&mut body).is_ok()
    }
    let text = valid_intent().to_string();
    let first_part =
        format!("data: {}\n\n", json!({ "choices": [{ "delta": { "content": &text[..text.len() / 2] } }] }));
    let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let port = listener.local_addr().unwrap().port();
    let posts = std::sync::Arc::new(AtomicUsize::new(0));
    let counted = posts.clone();
    std::thread::spawn(move || {
        let mut conns = listener.incoming().flatten();
        // Connection 1: the warm-up, kept alive; then the compile's POST, cut off after one event.
        let c1 = conns.next().unwrap();
        let mut r1 = BufReader::new(c1.try_clone().unwrap());
        let mut w1 = c1;
        read_request(&mut r1);
        w1.write_all(b"HTTP/1.1 200 OK\r\ncontent-length: 2\r\nconnection: keep-alive\r\n\r\n{}").unwrap();
        read_request(&mut r1);
        counted.fetch_add(1, Ordering::SeqCst);
        let chunk = format!("{:x}\r\n{}\r\n", first_part.len(), first_part);
        let head = "HTTP/1.1 200 OK\r\ncontent-type: text/event-stream\r\ntransfer-encoding: chunked\r\n\r\n";
        w1.write_all(format!("{head}{chunk}").as_bytes()).unwrap();
        w1.flush().unwrap();
        std::thread::sleep(Duration::from_millis(50));
        drop(w1);
        drop(r1);
        // Any further connection would be a second POST: count it and close.
        for c in conns {
            let mut r = BufReader::new(c);
            if read_request(&mut r) {
                counted.fetch_add(1, Ordering::SeqCst);
            }
        }
    });
    let base = format!("http://127.0.0.1:{port}");
    crate::net::send(&crate::net::Request::new("GET", &format!("{base}/v1/models"), Duration::from_secs(5)), None)
        .unwrap();
    let (req, seen) = streaming();
    let target = ProviderTarget::new(ProviderKind::OpenaiCompatible, "m").at(&format!("{base}/v1"));
    let res = llm(target).complete(&req);
    std::thread::sleep(Duration::from_millis(100));
    assert_eq!(posts.load(Ordering::SeqCst), 1, "the compile was sent again");
    assert!(res.is_err(), "a reply cut off mid-stream is an error, not a stitched-together text");
    for preview in seen.lock().unwrap().iter() {
        assert!(preview.matches("\"outcome\"").count() <= 1, "a preview held two streams: {preview}");
    }
}
