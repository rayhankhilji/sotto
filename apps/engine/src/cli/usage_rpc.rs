//! The usage.* methods, backed by apps/usage. Wired after the parity stage.

use super::daemon::Failure;
use super::runtime::Runtime;
use serde_json::{Map, Value};

pub const METHODS: [&str; 0] = [];

pub fn dispatch(_runtime: &Runtime, _method: &str, _params: &Map<String, Value>) -> Option<Result<Value, Failure>> {
    None
}
