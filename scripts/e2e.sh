#!/usr/bin/env bash
# End to end: build the `sotto` binary and drive it the way the Mac app, an MCP client and a person at a
# terminal do, against a local fake model (tests/e2e/*.e2e.ts). Hermetic: no network, no real keys.
#   scripts/e2e.sh                     # build, then test the binary
#   SOTTO_BIN=path/to/sotto scripts/e2e.sh   # test an existing binary
set -euo pipefail
cd "$(dirname "$0")/.."

# apps/cli/scripts/build.ts target names: darwin-arm64, darwin-x64, linux-x64.
host_target() {
  local os arch
  os=$(uname -s | tr '[:upper:]' '[:lower:]'); arch=$(uname -m)
  [ "$arch" = "x86_64" ] && arch=x64; [ "$arch" = "aarch64" ] && arch=arm64
  echo "$os-$arch"
}

notice() { if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::notice title=e2e::$1"; else echo "e2e: $1"; fi; }

if [ -z "${SOTTO_BIN:-}" ]; then
  if [ -f apps/cli/scripts/build.ts ]; then
    target="$(host_target)"
    bun apps/cli/scripts/build.ts "$target"
    if [ ! -x "apps/cli/dist/sotto-$target" ]; then
      echo "::error title=e2e::apps/cli/scripts/build.ts $target ran but apps/cli/dist/sotto-$target isn't there"
      exit 1
    fi
    export SOTTO_BIN="$PWD/apps/cli/dist/sotto-$target"
  elif [ -f apps/cli/package.json ]; then
    notice "No binary build script yet; testing the CLI from source."
  else
    notice "apps/cli isn't on this branch yet; the binary suites are skipped."
  fi
fi
[ -n "${SOTTO_BIN:-}" ] && echo "e2e: testing $SOTTO_BIN"

bun test --timeout 60000 ./tests/e2e/*.e2e.ts
