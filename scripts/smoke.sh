#!/usr/bin/env bash
# Smoke test with real models: builds the `sotto` binary (apps/engine), then runs one
# compile in a real repo through `sotto daemon`, using whatever provider your config and keys select.
#   scripts/smoke.sh                       # this repo, a sample utterance
#   scripts/smoke.sh ~/code/game "make the water shimmer at night"
set -euo pipefail
cd "$(dirname "$0")/.."

if [ -z "${SOTTO_BIN:-}" ]; then
  cargo build --release --quiet --manifest-path apps/engine/Cargo.toml
  export SOTTO_BIN="$PWD/apps/engine/target/release/sotto"
fi
repo="${1:-$PWD}"; shift || true
exec bun tests/e2e/smoke.ts "$repo" "$@"
