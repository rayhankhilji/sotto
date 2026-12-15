#!/usr/bin/env bash
# Smoke test with real models: builds the `sotto` binary (when the build script exists), then runs one
# compile in a real repo through `sotto daemon`, using whatever provider your config and keys select.
#   scripts/smoke.sh                       # this repo, a sample utterance
#   scripts/smoke.sh ~/code/game "make the water shimmer at night"
set -euo pipefail
cd "$(dirname "$0")/.."

# apps/cli/scripts/build.ts target names: darwin-arm64, darwin-x64, linux-x64.
host_target() {
  local os arch
  os=$(uname -s | tr '[:upper:]' '[:lower:]'); arch=$(uname -m)
  [ "$arch" = "x86_64" ] && arch=x64; [ "$arch" = "aarch64" ] && arch=arm64
  echo "$os-$arch"
}
if [ -z "${SOTTO_BIN:-}" ] && [ -f apps/cli/scripts/build.ts ]; then
  target="$(host_target)"
  bun apps/cli/scripts/build.ts "$target" >/dev/null
  export SOTTO_BIN="$PWD/apps/cli/dist/sotto-$target"
fi
repo="${1:-$PWD}"; shift || true
exec bun tests/e2e/smoke.ts "$repo" "$@"
