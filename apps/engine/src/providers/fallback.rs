//! One automatic retry on another configured provider when the first is down: a 5xx after its own retry,
//! a timeout, or no connection. Never on auth, rate limits, bad output or config problems: those need the
//! user, and answering from a second provider would hide them. If the fallback fails too, the primary's
//! error is the one reported (it is the provider the user chose). `id` names the model that answered.

use crate::contracts::{Llm, LlmRequest, LlmResponse};
use crate::error::{Error, ProviderErrorKind};
use std::sync::atomic::{AtomicBool, Ordering};

pub struct WithFallback {
    primary: Box<dyn Llm>,
    fallback: Box<dyn Llm>,
    fell_back: AtomicBool,
}

pub fn with_fallback(primary: Box<dyn Llm>, fallback: Box<dyn Llm>) -> WithFallback {
    WithFallback { primary, fallback, fell_back: AtomicBool::new(false) }
}

impl Llm for WithFallback {
    fn id(&self) -> String {
        if self.fell_back.load(Ordering::Relaxed) { self.fallback.id() } else { self.primary.id() }
    }

    fn complete(&self, request: &LlmRequest) -> Result<LlmResponse, Error> {
        self.fell_back.store(false, Ordering::Relaxed);
        match self.primary.complete(request) {
            Ok(response) => Ok(response),
            Err(error) => {
                let cancelled = request.cancel.as_ref().is_some_and(|c| c.is_cancelled());
                let down = error.as_provider().is_some_and(|p| p.kind == ProviderErrorKind::Unreachable);
                if cancelled || !down {
                    return Err(error);
                }
                match self.fallback.complete(request) {
                    Ok(response) => {
                        self.fell_back.store(true, Ordering::Relaxed);
                        Ok(response)
                    }
                    Err(_) => Err(error),
                }
            }
        }
    }
}
