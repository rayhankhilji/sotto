#!/usr/bin/env bash
# Smoke test with real models: builds the `sotto` binary (when the build script exists), then runs one
# compile in a real repo through `sotto daemon`, using whatever provider your config and keys select.
#   scripts/smoke.sh                       # this repo, a sample utterance
#   scripts/smoke.sh ~/code/game "make the water shimmer at night"
set -euo pipefail
cd "$(dirname "$0")/.."
if [ -z "${SOTTO_BIN:-}" ] && [ -f apps/cli/scripts/build.ts ]; then
  bun apps/cli/scripts/build.ts >/dev/null
  os=$(uname -s | tr '[:upper:]' '[:lower:]'); arch=$(uname -m)
  [ "$arch" = "x86_64" ] && arch=x64; [ "$arch" = "aarch64" ] && arch=arm64
  for candidate in "apps/cli/dist/sotto-$os-$arch" "apps/cli/dist/sotto"; do
    if [ -x "$candidate" ]; then export SOTTO_BIN="$PWD/$candidate"; break; fi
  done
fi
repo="${1:-$PWD}"; shift || true
exec bun tests/e2e/smoke.ts "$repo" "$@"
