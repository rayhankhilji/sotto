#!/usr/bin/env bash
# End to end: build the `sotto` binary and drive it the way the Mac app, an MCP client and a person at a
# terminal do, against a local fake model (tests/e2e/*.e2e.ts). Hermetic: no network, no real keys.
#   scripts/e2e.sh                     # build, then test the binary
#   SOTTO_BIN=path/to/sotto scripts/e2e.sh   # test an existing binary
set -euo pipefail
cd "$(dirname "$0")/.."

notice() { if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::notice title=e2e::$1"; else echo "e2e: $1"; fi; }

if [ -z "${SOTTO_BIN:-}" ]; then
  if [ -f apps/cli/scripts/build.ts ]; then
    bun apps/cli/scripts/build.ts
    os=$(uname -s | tr '[:upper:]' '[:lower:]'); arch=$(uname -m)
    [ "$arch" = "x86_64" ] && arch=x64; [ "$arch" = "aarch64" ] && arch=arm64
    for candidate in "apps/cli/dist/sotto-$os-$arch" "apps/cli/dist/sotto"; do
      if [ -x "$candidate" ]; then export SOTTO_BIN="$PWD/$candidate"; break; fi
    done
    if [ -z "${SOTTO_BIN:-}" ]; then
      echo "::error title=e2e::apps/cli/scripts/build.ts ran but no binary at apps/cli/dist/sotto-$os-$arch or apps/cli/dist/sotto"
      exit 1
    fi
  elif [ -f apps/cli/package.json ]; then
    notice "No binary build script yet; testing the CLI from source."
  else
    notice "apps/cli isn't on this branch yet; the binary suites are skipped."
  fi
fi
[ -n "${SOTTO_BIN:-}" ] && echo "e2e: testing $SOTTO_BIN"

bun test --timeout 60000 ./tests/e2e/*.e2e.ts
