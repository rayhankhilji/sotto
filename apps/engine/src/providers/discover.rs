//! Local model servers: Ollama, LM Studio and OpenAI-compatible servers on their usual ports.

use super::catalog::{is_chat_model, parameter_billions, spec, tier_for};
use crate::contracts::{ModelInfo, ProviderInfo, ProviderKind};
use crate::net::{self, Request, Url};
use serde_json::Value;
use std::collections::HashSet;
use std::time::Duration;

/// Ports for OpenAI-compatible servers people run locally. A port nobody listens on fails instantly
/// (connection refused), so probing them all costs only the slowest live server.
/// llama.cpp/llamafile 8080, vLLM 8000, Jan 1337, text-generation-webui 5000, KoboldCpp 5001, GPT4All 4891.
const OPENAI_COMPATIBLE_PORTS: [u16; 6] = [8080, 8000, 1337, 5000, 5001, 4891];

#[derive(Clone, Copy, PartialEq)]
enum Format {
    Ollama,
    Openai,
}

struct Probe {
    kind: ProviderKind,
    /// Root URL without the /v1 suffix.
    root: String,
    format: Format,
}

/// `endpoints`: base URL overrides for ollama / lmstudio. `timeout`: per probe; all probes run in
/// parallel. Default 250 ms so the whole scan stays under 300 ms.
pub fn detect_local(endpoints: &super::auto::Endpoints, timeout: Option<Duration>) -> Vec<ProviderInfo> {
    let timeout = timeout.unwrap_or(Duration::from_millis(250));
    let root = |kind: ProviderKind| root_of(endpoints.get(&kind).map(String::as_str).or(spec(kind).base_url));
    let mut probes = vec![
        Probe { kind: ProviderKind::Ollama, root: root(ProviderKind::Ollama), format: Format::Ollama },
        Probe { kind: ProviderKind::Lmstudio, root: root(ProviderKind::Lmstudio), format: Format::Openai },
    ];
    probes.extend(OPENAI_COMPATIBLE_PORTS.iter().map(|port| Probe {
        kind: ProviderKind::OpenaiCompatible,
        root: format!("http://127.0.0.1:{port}"),
        format: Format::Openai,
    }));
    let found: Vec<ProviderInfo> = std::thread::scope(|scope| {
        let handles: Vec<_> = probes.iter().map(|probe| scope.spawn(move || run_probe(probe, timeout))).collect();
        handles.into_iter().filter_map(|h| h.join().ok().flatten()).collect()
    });
    // The same server can answer on two probes (e.g. LM Studio moved to 8080); keep the first.
    let mut seen = HashSet::new();
    found
        .into_iter()
        .filter(|info| seen.insert(info.base_url.clone().unwrap_or_else(|| info.kind.as_str().to_string())))
        .collect()
}

fn run_probe(probe: &Probe, timeout: Duration) -> Option<ProviderInfo> {
    let url = match probe.format {
        Format::Ollama => format!("{}/api/tags", probe.root),
        Format::Openai => format!("{}/v1/models", probe.root),
    };
    let response = net::send(&Request::new("GET", &url, timeout), None).ok()?;
    if !response.ok() {
        return None;
    }
    let json: Value = serde_json::from_slice(&response.body).ok()?;
    match probe.format {
        Format::Ollama => ollama_info(probe, &json),
        Format::Openai => openai_info(probe, &json),
    }
}

fn list<'a>(value: &'a Value, key: &str) -> Option<&'a Vec<Value>> {
    value.as_object()?.get(key)?.as_array()
}

fn str_field<'a>(value: &'a Value, key: &str) -> Option<&'a str> {
    value.as_object()?.get(key)?.as_str()
}

fn ollama_info(probe: &Probe, json: &Value) -> Option<ProviderInfo> {
    let models = list(json, "models")?;
    let mut infos = Vec::new();
    for entry in models {
        let Some(id) = str_field(entry, "name").or_else(|| str_field(entry, "model")) else { continue };
        if id.is_empty() || !is_chat_model(id) {
            continue;
        }
        let size = entry.get("details").and_then(|d| str_field(d, "parameter_size")).filter(|s| !s.is_empty());
        let tier = tier_for(id).or_else(|| size.and_then(|s| tier_for(&format!("{id}-{}", s.to_lowercase()))));
        let label = size.map_or_else(|| id.to_string(), |s| format!("{id} ({s})"));
        infos.push(ModelInfo { id: id.into(), label: Some(label), context_window: None, tier });
    }
    Some(ProviderInfo {
        kind: ProviderKind::Ollama,
        label: "Ollama (local)".into(),
        local: true,
        available: !infos.is_empty(),
        base_url: Some(probe.root.clone()),
        models: infos,
    })
}

fn openai_info(probe: &Probe, json: &Value) -> Option<ProviderInfo> {
    let data = list(json, "data")?;
    let ids: Vec<&str> =
        data.iter().filter_map(|m| str_field(m, "id")).filter(|id| !id.is_empty() && is_chat_model(id)).collect();
    let owner = data.iter().filter_map(|m| str_field(m, "owned_by")).find(|o| !o.is_empty()).unwrap_or("");
    let port = Url::parse(&probe.root)
        .filter(|u| u.port != if u.https { 443 } else { 80 })
        .map(|u| u.port.to_string())
        .unwrap_or_default();
    let label = if probe.kind == ProviderKind::Lmstudio {
        "LM Studio (local)".to_string()
    } else if crate::js_re!(r"(?i)llama\.?cpp").is_match(owner) {
        "llama.cpp server (local)".to_string()
    } else if crate::js_re!(r"(?i)vllm").is_match(owner) {
        "vLLM (local)".to_string()
    } else {
        format!("Local server on :{port}")
    };
    Some(ProviderInfo {
        kind: probe.kind,
        label,
        local: true,
        available: !ids.is_empty(),
        base_url: Some(format!("{}/v1", probe.root)),
        models: ids
            .into_iter()
            .map(|id| ModelInfo { id: id.into(), label: None, context_window: None, tier: tier_for(id) })
            .collect(),
    })
}

/// The local model to compile with: a mid-size chat model beats a tiny one (drifts from the schema)
/// and a huge one (slow on a laptop). Families known to follow JSON schemas well get a nudge.
pub fn best_local_model(models: &[ModelInfo]) -> Option<&ModelInfo> {
    let mut best: Option<(&ModelInfo, f64)> = None;
    for model in models {
        if !is_chat_model(&model.id) {
            continue;
        }
        let size =
            parameter_billions(model.label.as_deref().unwrap_or(&model.id)).or_else(|| parameter_billions(&model.id));
        let mut score = match size {
            None => 1.0,
            Some(s) if s < 3.0 => 0.3,
            Some(s) if s < 7.0 => 1.5,
            Some(s) if s <= 35.0 => 3.0 + s / 100.0,
            Some(_) => 2.0,
        };
        if crate::js_re!(r"(?i)qwen|llama|gemma|mistral|gpt-oss|phi|granite|deepseek").is_match(&model.id) {
            score += 0.5;
        }
        if best.is_none_or(|(_, b)| score > b) {
            best = Some((model, score));
        }
    }
    best.map(|(m, _)| m)
}

fn root_of(url: Option<&str>) -> String {
    let trimmed = url.unwrap_or("").trim_end_matches('/');
    trimmed.strip_suffix("/v1").unwrap_or(trimmed).to_string()
}
