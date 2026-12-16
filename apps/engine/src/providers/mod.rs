//! Every model provider Sotto can call, behind core's Llm trait, plus transcription, local discovery and
//! Sotto Cloud's account routes.

pub mod auto;
pub mod catalog;
pub mod cloud;
pub mod discover;
pub mod fallback;
pub mod http;
pub mod llm;
pub mod schema;
pub mod transcribe;
pub mod warm;
pub mod wire;

#[cfg(test)]
pub mod fake;
#[cfg(test)]
mod tests;
