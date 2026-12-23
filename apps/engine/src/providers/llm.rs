//! A callable model on one provider: structured output natively where the API has it, instructed and
//! validated locally where it doesn't, with one repair turn.

use super::catalog::{Wire, needs_key, spec};
use super::http::{HttpOptions, api_base, hint_for, host_of};
use super::schema::{extract_json, validate};
use super::wire::{self, WireCall, WireResult, is_unroutable};
use crate::cancel::Cancel;
use crate::contracts::{JsonSchemaSpec, Llm, LlmMessage, LlmRequest, LlmResponse, ProviderKind};
use crate::error::{Error, ProviderError, ProviderErrorKind as Kind};
use serde_json::json;
use std::time::{Duration, Instant};

/// Everything needed to call one model on one provider.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ProviderTarget {
    pub kind: ProviderKind,
    pub model: String,
    /// Overrides the provider's default base URL. Required for openai-compatible.
    pub base_url: Option<String>,
    pub api_key: Option<String>,
}

#[cfg(test)]
impl ProviderTarget {
    pub fn new(kind: ProviderKind, model: &str) -> Self {
        ProviderTarget { kind, model: model.into(), base_url: None, api_key: None }
    }
    pub fn at(mut self, base_url: &str) -> Self {
        self.base_url = Some(base_url.into());
        self
    }
    pub fn key(mut self, api_key: &str) -> Self {
        self.api_key = Some(api_key.into());
        self
    }
}

/// Version path appended when a user gives a bare host for a server that speaks this wire.
fn version_path(wire: Wire) -> &'static str {
    match wire {
        Wire::OpenaiChat | Wire::OpenaiResponses | Wire::Anthropic => "/v1",
        Wire::Gemini => "/v1beta",
        Wire::Ollama => "",
    }
}

/// No address for a provider that has no default one (openai-compatible, an undeployed Sotto Cloud).
pub fn missing_base_url(kind: ProviderKind) -> Error {
    let (message, hint) = if kind == ProviderKind::SottoCloud {
        (
            "Sotto Cloud has no address set.".to_string(),
            "Set SOTTO_CLOUD_URL to your deployment (e.g. https://sotto-cloud.<account>.workers.dev), or: sotto config set endpoints.sotto-cloud <url>".to_string(),
        )
    } else {
        (
            format!("{} needs a base URL.", spec(kind).label),
            format!("Set it with: sotto config set endpoints.{} http://host:port/v1", kind.as_str()),
        )
    };
    Error::Provider(ProviderError { kind: Kind::Config, provider: Some(kind), message, hint, status: None })
}

/// The API base a target's requests go to: its own base URL or the provider's, with the wire's version path.
pub fn base_url_for(kind: ProviderKind, base_url: Option<&str>) -> Result<String, Error> {
    let spec = spec(kind);
    let raw = base_url.or(spec.base_url).ok_or_else(|| missing_base_url(kind))?;
    Ok(api_base(raw, version_path(spec.wire)))
}

pub struct ProviderLlm {
    target: ProviderTarget,
    base_url: String,
    label: String,
    timeout: Duration,
}

/// `timeout`: per request. Default 30 s hosted (past that the provider is in trouble and failing over beats
/// a longer stare at the overlay), 120 s local (cold model loads are slow).
pub fn create_llm(target: &ProviderTarget, timeout: Option<Duration>) -> Result<ProviderLlm, Error> {
    let spec = spec(target.kind);
    let base_url = base_url_for(target.kind, target.base_url.as_deref())?;
    if needs_key(target.kind) && target.api_key.as_deref().is_none_or(str::is_empty) {
        return Err(Error::Provider(ProviderError {
            kind: Kind::Auth,
            provider: Some(target.kind),
            message: format!("No {} key is set.", spec.label),
            hint: hint_for(Kind::Auth, target.kind),
            status: None,
        }));
    }
    if target.model.is_empty() {
        return Err(Error::Provider(ProviderError {
            kind: Kind::Config,
            provider: Some(target.kind),
            message: format!("No {} model was chosen.", spec.label),
            hint: "Name one, e.g. sotto config set compileModel ollama/qwen3:8b".into(),
            status: None,
        }));
    }
    let label = if spec.local || target.kind == ProviderKind::OpenaiCompatible {
        format!("{} at {}", spec.label, host_of(&base_url))
    } else {
        spec.label.to_string()
    };
    let timeout = timeout.unwrap_or(Duration::from_secs(if spec.local { 120 } else { 30 }));
    Ok(ProviderLlm { target: target.clone(), base_url, label, timeout })
}

impl ProviderLlm {
    fn call(&self, request: &LlmRequest, native: bool) -> Result<WireResult, Error> {
        let mut http = HttpOptions::new(self.target.kind, self.label.clone());
        http.timeout = self.timeout;
        http.cancel = request.cancel.as_ref();
        let call = WireCall {
            kind: self.target.kind,
            base_url: &self.base_url,
            model: &self.target.model,
            api_key: self.target.api_key.as_deref(),
            request,
            native,
            http,
        };
        match spec(self.target.kind).wire {
            Wire::OpenaiChat => wire::openai_chat(&call),
            Wire::OpenaiResponses => wire::openai_responses(&call),
            Wire::Anthropic => wire::anthropic(&call),
            Wire::Gemini => wire::gemini(&call),
            Wire::Ollama => wire::ollama(&call),
        }
    }
}

fn instructed(request: &LlmRequest) -> LlmRequest {
    let mut out = request.clone();
    if let Some(schema) = &request.json_schema {
        out.system = format!(
            "{}\n\nReply with only a JSON object that matches this JSON Schema. No prose, no code fences.\n{}",
            request.system,
            serde_json::to_string(&schema.schema).unwrap_or_default()
        );
    }
    out
}

fn response(text: String, result: &WireResult, started: Instant) -> LlmResponse {
    LlmResponse { text, usage: result.usage, ms: (started.elapsed().as_secs_f64() * 1000.0).round() as u64 }
}

impl Llm for ProviderLlm {
    fn id(&self) -> String {
        format!("{}/{}", self.target.kind.as_str(), self.target.model)
    }

    fn complete(&self, request: &LlmRequest) -> Result<LlmResponse, Error> {
        let started = Instant::now();
        let Some(schema) = &request.json_schema else {
            let result = self.call(request, false)?;
            return Ok(response(result.text.clone(), &result, started));
        };
        let defaults = schema.defaults.clone();
        let schema = &schema.schema;
        let mut native = true;
        let mut result = match self.call(request, true) {
            Ok(result) => result,
            Err(error) => {
                // Servers that speak a wire format but not its structured-output option answer 400 (OpenRouter:
                // 404, no upstream takes response_format). Fall back once to instructing the model.
                let unsupported = error.as_provider().is_some_and(|p| p.status == Some(400) && p.kind == Kind::Config);
                if !unsupported && !is_unroutable(&error) {
                    return Err(error);
                }
                native = false;
                self.call(&instructed(request), false)?
            }
        };
        let check = |text: &str| match extract_json(text) {
            None => (None, vec!["the answer isn't JSON".to_string()]),
            Some(mut parsed) => {
                if let (Some(serde_json::Value::Object(fill)), serde_json::Value::Object(obj)) =
                    (&defaults, &mut parsed)
                {
                    for (key, value) in fill {
                        obj.entry(key.clone()).or_insert_with(|| value.clone());
                    }
                }
                let problems = validate(schema, &parsed);
                (Some(parsed), problems)
            }
        };
        let (mut parsed, mut problems) = check(&result.text);
        if !problems.is_empty() {
            // One repair turn with the exact problems. Best-effort modes (Groq, small local models) drift.
            let mut repair = instructed(request);
            repair.messages = request.messages.clone();
            repair.messages.push(LlmMessage::assistant(result.text.clone()));
            repair.messages.push(LlmMessage::user(format!(
                "That reply doesn't match the schema ({}). Reply with only the corrected JSON.",
                problems.iter().take(5).cloned().collect::<Vec<_>>().join("; ")
            )));
            result = self.call(&repair, native)?;
            (parsed, problems) = check(&result.text);
        }
        if !problems.is_empty() {
            return Err(Error::Provider(ProviderError {
                kind: Kind::BadOutput,
                provider: Some(self.target.kind),
                message: format!(
                    "{} ({}) answered, but not in the expected shape: {}.",
                    self.label,
                    self.target.model,
                    problems.iter().take(3).cloned().collect::<Vec<_>>().join("; ")
                ),
                hint: hint_for(Kind::BadOutput, self.target.kind),
                status: None,
            }));
        }
        let text = serde_json::to_string(&parsed.unwrap_or_default()).unwrap_or_default();
        Ok(response(text, &result, started))
    }
}

#[derive(Debug, Clone, PartialEq)]
pub struct CheckResult {
    pub ok: bool,
    pub ms: u64,
    pub error: Option<String>,
}

/// `String(error)` as JS writes a non-provider error.
pub fn js_error_string(error: &Error) -> String {
    match error {
        Error::Provider(p) => format!("ProviderError: {}", p.message),
        Error::Aborted => "AbortError: The operation was aborted.".into(),
        Error::Compile { message, .. } => format!("CompileError: {message}"),
        Error::Config { message, .. } => format!("ConfigError: {message}"),
        other => format!("Error: {}", other.message()),
    }
}

/// A real round trip with structured output, the same path compiling uses.
pub fn check_model(llm: &dyn Llm, cancel: Option<Cancel>) -> CheckResult {
    let started = Instant::now();
    let request = LlmRequest {
        system: "You check that a model connection works.".into(),
        messages: vec![LlmMessage::user(r#"Reply with {"ok": true}."#)],
        json_schema: Some(JsonSchemaSpec {
            name: "check".into(),
            defaults: None,
            schema: json!({
                "type": "object",
                "properties": { "ok": { "type": "boolean" } },
                "required": ["ok"],
                "additionalProperties": false,
            }),
        }),
        // Room for thinking models' reasoning; a working model answers in a few tokens.
        max_tokens: Some(512),
        cancel,
        ..Default::default()
    };
    let result = llm.complete(&request);
    let ms = started.elapsed().as_millis() as u64;
    match result {
        Ok(_) => CheckResult { ok: true, ms, error: None },
        Err(error) => {
            let message = match error.as_provider() {
                Some(p) => format!("{} {}", p.message, p.hint),
                None => js_error_string(&error),
            };
            CheckResult { ok: false, ms, error: Some(message) }
        }
    }
}
