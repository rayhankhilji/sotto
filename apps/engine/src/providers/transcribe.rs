//! Speech to text on Sotto Cloud, Groq or OpenAI, in OpenAI's multipart shape.

use super::catalog::spec;
use super::http::{Body, HttpOptions, api_base, hint_for, request_json};
use super::llm::missing_base_url;
use crate::cancel::Cancel;
use crate::contracts::ProviderKind;
use crate::error::{Error, ProviderError, ProviderErrorKind as Kind};
use crate::js;
use std::time::{Duration, Instant};

/// In the default order: Sotto Cloud first, then the user's own keys.
pub const TRANSCRIBE_KINDS: [ProviderKind; 3] = [ProviderKind::SottoCloud, ProviderKind::Groq, ProviderKind::Openai];

pub fn is_transcribe_kind(kind: ProviderKind) -> bool {
    TRANSCRIBE_KINDS.contains(&kind)
}

/// Groq: whisper-large-v3-turbo. OpenAI: gpt-transcribe. Sotto Cloud names its own, so none is sent.
fn model(kind: ProviderKind) -> Option<&'static str> {
    match kind {
        ProviderKind::Groq => Some("whisper-large-v3-turbo"),
        ProviderKind::Openai => Some("gpt-transcribe"),
        _ => None,
    }
}

fn extension(mime: &str) -> Option<&'static str> {
    Some(match mime {
        "audio/wav" | "audio/x-wav" | "audio/wave" => "wav",
        "audio/mp4" | "audio/m4a" | "audio/x-m4a" | "audio/aac" => "m4a",
        "audio/webm" => "webm",
        "audio/ogg" => "ogg",
        "audio/mpeg" | "audio/mp3" => "mp3",
        "audio/flac" => "flac",
        _ => return None,
    })
}

pub struct TranscribeTarget<'a> {
    pub kind: ProviderKind,
    pub api_key: Option<&'a str>,
    pub base_url: Option<&'a str>,
}

pub struct TranscribeRequest<'a> {
    pub audio: &'a [u8],
    pub mime_type: &'a str,
    /// Vocabulary hints: repo names, identifiers, lexicon terms.
    pub prompt: Option<&'a str>,
    pub language: Option<&'a str>,
}

/// A multipart/form-data body, in the order parts were added.
pub struct Form {
    boundary: String,
    bytes: Vec<u8>,
}

impl Form {
    pub fn new() -> Self {
        let nanos = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.as_nanos());
        Form { boundary: format!("----sotto{nanos:x}"), bytes: Vec::new() }
    }

    pub fn text(&mut self, name: &str, value: &str) {
        self.bytes.extend_from_slice(
            format!("--{}\r\ncontent-disposition: form-data; name=\"{name}\"\r\n\r\n{value}\r\n", self.boundary)
                .as_bytes(),
        );
    }

    pub fn file(&mut self, name: &str, filename: &str, mime: &str, data: &[u8]) {
        self.bytes.extend_from_slice(
            format!(
                "--{}\r\ncontent-disposition: form-data; name=\"{name}\"; filename=\"{filename}\"\r\ncontent-type: {mime}\r\n\r\n",
                self.boundary
            )
            .as_bytes(),
        );
        self.bytes.extend_from_slice(data);
        self.bytes.extend_from_slice(b"\r\n");
    }

    pub fn finish(mut self) -> Body {
        self.bytes.extend_from_slice(format!("--{}--\r\n", self.boundary).as_bytes());
        Body::Raw { content_type: format!("multipart/form-data; boundary={}", self.boundary), bytes: self.bytes }
    }
}

impl Default for Form {
    fn default() -> Self {
        Self::new()
    }
}

pub struct Transcript {
    pub text: String,
    pub ms: u64,
}

pub fn transcribe(
    target: &TranscribeTarget,
    request: &TranscribeRequest,
    cancel: Option<&Cancel>,
    timeout: Option<Duration>,
) -> Result<Transcript, Error> {
    let spec = spec(target.kind);
    let fail = |kind: Kind, message: String, hint: String| {
        Error::Provider(ProviderError { kind, provider: Some(target.kind), message, hint, status: None })
    };
    let Some(api_key) = target.api_key.filter(|k| !k.is_empty()) else {
        return Err(fail(
            Kind::Auth,
            format!("No {} key is set for transcription.", spec.label),
            hint_for(Kind::Auth, target.kind),
        ));
    };
    let mime = js::trim(request.mime_type.split(';').next().unwrap_or("")).to_lowercase();
    let Some(ext) = extension(&mime) else {
        return Err(fail(
            Kind::Config,
            format!("{} can't transcribe {} audio.", spec.label, request.mime_type),
            "Send wav, m4a, webm, ogg, mp3 or flac.".into(),
        ));
    };
    let started = Instant::now();
    let mut form = Form::new();
    form.file("file", &format!("audio.{ext}"), request.mime_type, request.audio);
    if let Some(model) = model(target.kind) {
        form.text("model", model);
    }
    form.text("response_format", "json");
    if let Some(prompt) = request.prompt.filter(|p| !p.is_empty()) {
        // Groq caps prompts at 224 tokens; ~4 chars a token leaves headroom. OpenAI rejects over-long prompts.
        let cap = if target.kind == ProviderKind::Openai { 2000 } else { 800 };
        form.text("prompt", js::slice16(prompt, 0, js::len16(prompt).min(cap)));
    }
    if let Some(language) = request.language.filter(|l| !l.is_empty()) {
        form.text(if target.kind == ProviderKind::Openai { "languages[]" } else { "language" }, language);
    }
    let raw = target.base_url.or(spec.base_url).ok_or_else(|| missing_base_url(target.kind))?;
    let base = api_base(raw, "/v1");
    let mut http = HttpOptions::new(target.kind, spec.label);
    http.headers.push(("authorization".into(), format!("Bearer {api_key}")));
    http.timeout = timeout.unwrap_or(Duration::from_secs(60));
    http.cancel = cancel;
    let json = request_json(&format!("{base}/audio/transcriptions"), "POST", Some(form.finish()), &http)?;
    match json.get("text").filter(|_| json.is_object()) {
        Some(serde_json::Value::String(text)) => {
            Ok(Transcript { text: js::trim(text).to_string(), ms: started.elapsed().as_millis() as u64 })
        }
        _ => Err(fail(Kind::BadOutput, format!("{} returned no transcript.", spec.label), "Try again.".into())),
    }
}
