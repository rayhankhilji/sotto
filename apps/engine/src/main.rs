//! Sotto's engine in one binary: the compiler, context gathering, model providers, the CLI, the daemon
//! (JSON-RPC over stdio) and the MCP server.

// The modules are wired into the CLI in a later stage; until then most of the engine is reached only by tests.
#![allow(dead_code)]

mod cancel;
mod context;
mod contracts;
mod core;
mod error;
mod js;
mod net;
mod providers;

fn main() {}
