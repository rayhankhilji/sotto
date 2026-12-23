use std::fmt;

use serde::Serialize;

/// A failure the user can act on: what went wrong and the next step. Maps to a JSON-RPC error
/// with `code` -32602 (invalid params) and `data: { message, hint }`.
#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct UsageError {
    pub message: String,
    pub hint: String,
}

impl UsageError {
    pub(crate) fn invalid(message: String, hint: &str) -> Self {
        Self {
            message,
            hint: hint.to_string(),
        }
    }
}

impl fmt::Display for UsageError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{} {}", self.message, self.hint)
    }
}

impl std::error::Error for UsageError {}
