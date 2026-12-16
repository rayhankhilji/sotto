//! Which provider and model "auto" means, keys and endpoints from the environment, and turning a model
//! spec into a callable target.

use super::catalog::{needs_key, spec, specs};
use super::discover::best_local_model;
use super::llm::ProviderTarget;
use crate::contracts::{ProviderInfo, ProviderKind};
use crate::error::{Error, ProviderError, ProviderErrorKind as Kind};
use crate::js;
use crate::net::Url;
use std::collections::HashMap;

pub type Secrets = HashMap<ProviderKind, String>;
pub type Endpoints = HashMap<ProviderKind, String>;

/// Local first if present, then Sotto Cloud, then whichever key the user has. Applied after the user's
/// own providerOrder.
pub const DEFAULT_ORDER: [ProviderKind; 9] = [
    ProviderKind::Ollama,
    ProviderKind::Lmstudio,
    ProviderKind::OpenaiCompatible,
    ProviderKind::SottoCloud,
    ProviderKind::Openrouter,
    ProviderKind::Anthropic,
    ProviderKind::Openai,
    ProviderKind::Gemini,
    ProviderKind::Groq,
];

/// Keys from the environment, overridden by any the app handed over (config.setSecrets).
pub fn resolve_secrets(env: &HashMap<String, String>, overrides: &Secrets) -> Secrets {
    let mut secrets = Secrets::new();
    for spec in specs() {
        let value = overrides.get(&spec.kind).or_else(|| spec.env_key.and_then(|name| env.get(name)));
        if let Some(value) = value.map(|v| js::trim(v)).filter(|v| !v.is_empty()) {
            secrets.insert(spec.kind, value.to_string());
        }
    }
    secrets
}

/// Base URL overrides from config, then env (OLLAMA_HOST is Ollama's own convention).
pub fn resolve_endpoints(env: &HashMap<String, String>, configured: &Endpoints) -> Endpoints {
    let mut endpoints = configured.clone();
    let present = |name: &str| env.get(name).filter(|v| !v.is_empty()).cloned();
    let from_env = [
        (ProviderKind::Ollama, present("OLLAMA_HOST").map(|h| normalise_host(&h))),
        (ProviderKind::SottoCloud, present("SOTTO_CLOUD_URL")),
        (ProviderKind::OpenaiCompatible, present("OPENAI_COMPATIBLE_BASE_URL")),
    ];
    for (kind, url) in from_env {
        if let Some(url) = url.filter(|u| !u.is_empty())
            && endpoints.get(&kind).is_none_or(|e| e.is_empty())
        {
            endpoints.insert(kind, url);
        }
    }
    endpoints
}

/// OLLAMA_HOST may be "0.0.0.0:11434" or "localhost"; make it a URL we can call.
fn normalise_host(host: &str) -> String {
    let with_scheme =
        if crate::js_re!(r"^https?://").is_match(host) { host.to_string() } else { format!("http://{host}") };
    let replaced = with_scheme.replacen("0.0.0.0", "127.0.0.1", 1);
    let Some(mut url) = Url::parse(&replaced) else { return with_scheme };
    if !crate::js_re!(r"^https?://[^/]+:\d+").is_match(&with_scheme) {
        url.port = 11434;
    }
    url.origin()
}

/// Every provider Sotto knows, with availability from keys (hosted) and probes (local).
/// No network calls for hosted providers: listing must be instant. `providers test` checks for real.
pub fn list_providers(secrets: &Secrets, endpoints: &Endpoints, local: &[ProviderInfo]) -> Vec<ProviderInfo> {
    let mut out = local.to_vec();
    for spec in specs() {
        let kind = spec.kind;
        let endpoint = endpoints.get(&kind).filter(|e| !e.is_empty()).map(String::as_str);
        if spec.local {
            if !local.iter().any(|p| p.kind == kind) {
                out.push(ProviderInfo {
                    kind,
                    label: format!("{} (local)", spec.label),
                    local: true,
                    available: false,
                    base_url: endpoint.or(spec.base_url).map(String::from),
                    models: Vec::new(),
                });
            }
            continue;
        }
        if kind == ProviderKind::OpenaiCompatible {
            if let Some(base_url) = endpoint {
                out.push(ProviderInfo {
                    kind,
                    label: spec.label.into(),
                    local: false,
                    available: true,
                    base_url: Some(base_url.into()),
                    models: Vec::new(),
                });
            }
            continue;
        }
        let base_url = endpoint.or(spec.base_url);
        out.push(ProviderInfo {
            kind,
            label: spec.label.into(),
            local: false,
            // Sotto Cloud has no default address until it is deployed (SOTTO_CLOUD_DEFAULT_URL).
            available: base_url.is_some() && (!needs_key(kind) || secrets.get(&kind).is_some_and(|s| !s.is_empty())),
            base_url: base_url.map(String::from),
            models: spec.models.iter().map(|m| m.info()).collect(),
        });
    }
    out
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Picked {
    pub kind: ProviderKind,
    pub model: String,
    pub base_url: Option<String>,
}

/// The provider + model "auto" resolves to, or None when nothing is usable (ask the user).
pub fn pick_auto(provider_order: &[ProviderKind], available: &[ProviderInfo]) -> Option<Picked> {
    let order = provider_order.iter().copied().chain(DEFAULT_ORDER.into_iter().filter(|k| !provider_order.contains(k)));
    for kind in order {
        for info in available.iter().filter(|i| i.kind == kind && i.available) {
            let model = spec(kind)
                .default_model
                .map(String::from)
                .or_else(|| best_local_model(&info.models).map(|m| m.id.clone()))
                .or_else(|| info.models.first().map(|m| m.id.clone()));
            let Some(model) = model.filter(|m| !m.is_empty()) else { continue };
            return Some(Picked { kind, model, base_url: info.base_url.clone().filter(|b| !b.is_empty()) });
        }
    }
    None
}

/// "openrouter/anthropic/claude-haiku-5.5" → (openrouter, "anthropic/claude-haiku-5.5").
/// A bare provider ("ollama") means its default or best installed model.
pub fn parse_model_spec(model_spec: &str) -> Result<(ProviderKind, Option<String>), Error> {
    let (kind, model) = match model_spec.split_once('/') {
        Some((k, m)) => (k, Some(m)),
        None => (model_spec, None),
    };
    let Some(kind) = ProviderKind::parse(kind) else {
        let all: Vec<&str> = ProviderKind::ALL.iter().map(|k| k.as_str()).collect();
        return Err(Error::Provider(ProviderError {
            kind: Kind::Config,
            provider: Some(ProviderKind::OpenaiCompatible),
            message: format!("\"{kind}\" isn't a provider Sotto knows."),
            hint: format!("Use one of: {}, e.g. openrouter/anthropic/claude-haiku-5.5", all.join(", ")),
            status: None,
        }));
    };
    Ok((kind, model.filter(|m| !m.is_empty()).map(String::from)))
}

pub struct TargetInput<'a> {
    pub compile_model: &'a str,
    pub provider_order: &'a [ProviderKind],
    pub secrets: &'a Secrets,
    pub endpoints: &'a Endpoints,
    /// Providers listed with local probes already merged in (see list_providers).
    pub providers: &'a [ProviderInfo],
}

/// Turn the configured compile model into a callable target.
/// "auto" follows pick_auto; "<provider>" alone picks that provider's default or best local model.
pub fn resolve_target(input: &TargetInput) -> Result<ProviderTarget, Error> {
    let (kind, model, base_url) = if input.compile_model == "auto" {
        let Some(picked) = pick_auto(input.provider_order, input.providers) else {
            return Err(Error::Provider(ProviderError {
                kind: Kind::Config,
                provider: None,
                message: "No model is available to compile with.".into(),
                hint: "Start Ollama or LM Studio, set SOTTO_CLOUD_URL and SOTTO_CLOUD_KEY for Sotto Cloud, or add a key such as OPENROUTER_API_KEY.".into(),
                status: None,
            }));
        };
        (picked.kind, picked.model, picked.base_url)
    } else {
        let (kind, model) = parse_model_spec(input.compile_model)?;
        let info = input.providers.iter().find(|p| p.kind == kind && p.available);
        let base_url = input.endpoints.get(&kind).cloned().or_else(|| info.and_then(|i| i.base_url.clone()));
        let spec = spec(kind);
        let model = model
            .or_else(|| spec.default_model.map(String::from))
            .or_else(|| info.and_then(|i| best_local_model(&i.models)).map(|m| m.id.clone()));
        let Some(model) = model.filter(|m| !m.is_empty()) else {
            return Err(Error::Provider(ProviderError {
                kind: Kind::Config,
                provider: Some(kind),
                message: format!(
                    "{} has no model to use{}.",
                    spec.label,
                    if spec.local { " (none installed, or the server isn't running)" } else { "" }
                ),
                hint: format!("Name one, e.g. sotto config set compileModel {}/<model>", kind.as_str()),
                status: None,
            }));
        };
        (kind, model, base_url)
    };
    let base_url = base_url.filter(|b| !b.is_empty());
    // A key belongs to the address it was set up for. A server found by probing a local port is someone
    // else's process as far as that key is concerned, so it never receives it.
    let keyed_url = input.endpoints.get(&kind).map(String::as_str).or(spec(kind).base_url);
    let api_key = input
        .secrets
        .get(&kind)
        .filter(|k| !k.is_empty())
        .filter(|_| base_url.is_none() || base_url.as_deref() == keyed_url)
        .cloned();
    Ok(ProviderTarget { kind, model, base_url, api_key })
}
