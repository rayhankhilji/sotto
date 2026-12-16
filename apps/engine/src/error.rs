//! Every failure a user can hit, whichever layer raised it. Each carries a message (what happened) and a
//! hint (what to do next).

use crate::contracts::ProviderKind;
use std::fmt;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CompileCode {
    EmptyUtterance,
    ModelFailed,
    IntentInvalid,
    Cancelled,
}

impl CompileCode {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::EmptyUtterance => "empty_utterance",
            Self::ModelFailed => "model_failed",
            Self::IntentInvalid => "intent_invalid",
            Self::Cancelled => "cancelled",
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ProviderErrorKind {
    Auth,
    RateLimit,
    Unreachable,
    BadOutput,
    Config,
}

impl ProviderErrorKind {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Auth => "auth",
            Self::RateLimit => "rate_limit",
            Self::Unreachable => "unreachable",
            Self::BadOutput => "bad_output",
            Self::Config => "config",
        }
    }
}

#[derive(Clone, Debug)]
pub struct ProviderError {
    pub kind: ProviderErrorKind,
    /// Absent when no provider was involved (nothing configured).
    pub provider: Option<ProviderKind>,
    pub message: String,
    pub hint: String,
    pub status: Option<u16>,
}

#[derive(Clone, Debug)]
pub enum Error {
    Compile {
        code: CompileCode,
        message: String,
        hint: String,
        cause: Option<Box<Error>>,
    },
    Provider(ProviderError),
    /// Invalid settings or arguments.
    Config {
        message: String,
        hint: String,
    },
    /// A lexicon file failed validation; every problem is listed.
    Lexicon {
        message: String,
        problems: Vec<String>,
    },
    /// The caller cancelled the work.
    Aborted,
    /// Anything else: a bug or an unexpected IO failure.
    Other(String),
}

impl Error {
    pub fn config(message: impl Into<String>, hint: impl Into<String>) -> Self {
        Self::Config { message: message.into(), hint: hint.into() }
    }

    pub fn compile(code: CompileCode, message: impl Into<String>, hint: impl Into<String>) -> Self {
        Self::Compile { code, message: message.into(), hint: hint.into(), cause: None }
    }

    pub fn provider(
        kind: ProviderErrorKind,
        provider: Option<ProviderKind>,
        message: impl Into<String>,
        hint: impl Into<String>,
    ) -> Self {
        Self::Provider(ProviderError { kind, provider, message: message.into(), hint: hint.into(), status: None })
    }

    pub fn as_provider(&self) -> Option<&ProviderError> {
        match self {
            Self::Provider(p) => Some(p),
            _ => None,
        }
    }

    /// What `err.message` was in the TypeScript engine.
    pub fn message(&self) -> String {
        match self {
            Self::Compile { message, .. } | Self::Config { message, .. } | Self::Lexicon { message, .. } => {
                message.clone()
            }
            Self::Provider(p) => p.message.clone(),
            Self::Aborted => "The operation was aborted.".into(),
            Self::Other(m) => m.clone(),
        }
    }
}

impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.message())
    }
}

impl From<std::io::Error> for Error {
    fn from(e: std::io::Error) -> Self {
        Self::Other(e.to_string())
    }
}

/// A failure as the user sees it.
#[derive(Clone, Debug, PartialEq)]
pub struct Problem {
    /// ProviderError kinds, compile codes, or "config" / "internal" / "cancelled".
    pub kind: String,
    pub message: String,
    pub hint: String,
    pub provider: Option<ProviderKind>,
}

pub fn describe(error: &Error) -> Problem {
    match error {
        Error::Compile { code, message, hint, cause } => {
            // The provider's own message says more than "the model didn't respond".
            if let Some(cause) = cause
                && matches!(**cause, Error::Provider(_))
            {
                return describe(cause);
            }
            Problem { kind: code.as_str().into(), message: message.clone(), hint: hint.clone(), provider: None }
        }
        Error::Provider(p) => Problem {
            kind: p.kind.as_str().into(),
            message: p.message.clone(),
            hint: p.hint.clone(),
            provider: p.provider,
        },
        Error::Config { message, hint } => {
            Problem { kind: "config".into(), message: message.clone(), hint: hint.clone(), provider: None }
        }
        Error::Aborted => Problem {
            kind: "cancelled".into(),
            message: "Cancelled.".into(),
            hint: "Speak again when ready.".into(),
            provider: None,
        },
        Error::Lexicon { message, .. } | Error::Other(message) => Problem {
            kind: "internal".into(),
            message: format!("Something went wrong inside Sotto: {message}"),
            hint: "Try again. If it keeps happening, run with SOTTO_DEBUG=1 and report the output.".into(),
            provider: None,
        },
    }
}
