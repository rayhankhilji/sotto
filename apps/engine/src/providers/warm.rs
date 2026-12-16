//! Get the next compile's connection ready while the user is still talking, without spending a token.
//! Hosted: one bodiless HEAD to the API base opens DNS + TCP + TLS, and the connection is kept for the
//! compile that follows. No key is sent: any HTTP answer, even a 404, means the connection is up.
//! Ollama: an empty chat loads the model into memory, which is most of a cold local compile.
//! Never fails: offline, misconfigured or slow all mean "not warmed".

use super::catalog::{Wire, spec};
use super::llm::{ProviderTarget, base_url_for};
use crate::net::{self, Request};
use serde_json::json;
use std::time::Duration;

pub fn warm_target(target: &ProviderTarget, timeout: Option<Duration>) -> bool {
    let Ok(base) = base_url_for(target.kind, target.base_url.as_deref()) else { return false };
    if spec(target.kind).wire == Wire::Ollama {
        let body = json!({ "model": target.model, "messages": [] }).to_string();
        let req = Request::new("POST", &format!("{base}/api/chat"), timeout.unwrap_or(Duration::from_secs(60)))
            .header("content-type", "application/json")
            .body(body.into_bytes());
        return net::send(&req, None).is_ok_and(|r| r.ok());
    }
    let req = Request::new("HEAD", &base, timeout.unwrap_or(Duration::from_secs(3)));
    net::send(&req, None).is_ok()
}
