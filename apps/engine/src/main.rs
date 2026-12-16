//! Sotto's engine in one binary: the compiler, context gathering, model providers, the CLI, the daemon
//! (JSON-RPC over stdio) and the MCP server.

mod cancel;
mod cli;
mod context;
mod contracts;
mod core;
mod error;
mod js;
mod net;
mod providers;

fn main() {
    let code = cli::main(std::env::args().skip(1).collect());
    std::process::exit(code);
}
