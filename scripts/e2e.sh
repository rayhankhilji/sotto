#!/usr/bin/env bash
# End to end: build the `sotto` binary (apps/engine) and drive it the way the Mac app, an MCP client and a
# person at a terminal do, against a local fake model (tests/e2e/*.e2e.ts). Hermetic: no network, no real keys.
#   scripts/e2e.sh                     # build, then test the binary
#   SOTTO_BIN=path/to/sotto scripts/e2e.sh   # test an existing binary
set -euo pipefail
cd "$(dirname "$0")/.."

notice() { if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::notice title=e2e::$1"; else echo "e2e: $1"; fi; }

# The engine that ships is the Rust binary (apps/engine). SOTTO_BIN=apps/cli/dist/sotto-<target> tests the
# TypeScript reference build instead (apps/cli/scripts/build.ts).
if [ -z "${SOTTO_BIN:-}" ]; then
  if command -v cargo > /dev/null; then
    cargo build --release --manifest-path apps/engine/Cargo.toml
    export SOTTO_BIN="$PWD/apps/engine/target/release/sotto"
  else
    notice "cargo isn't installed; testing the TypeScript CLI from source."
  fi
fi
[ -n "${SOTTO_BIN:-}" ] && echo "e2e: testing $SOTTO_BIN"

bun test --timeout 60000 ./tests/e2e/*.e2e.ts
