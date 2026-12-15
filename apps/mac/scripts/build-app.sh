#!/usr/bin/env bash
# One command to build Sotto.app on a Mac (macOS 26, Xcode 26 command line tools, Bun).
#
#   ./apps/mac/scripts/build-app.sh                         build, ad hoc signed, at apps/mac/build/Sotto.app
#   ./apps/mac/scripts/build-app.sh --run                   …and open it
#   ./apps/mac/scripts/build-app.sh --sign "Developer ID Application: Name (TEAMID)"
#   ./apps/mac/scripts/build-app.sh --sign "…" --notarize <notarytool keychain profile>
#
# Steps: build the `sotto` daemon with Bun, build the Swift app in release, bundle (scripts/bundle.sh),
# then optionally sign with Developer ID, notarize and staple.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
root="$(cd "$here/../.." && pwd)"
identity=""
profile=""
run=0
while [ $# -gt 0 ]; do
  case "$1" in
    --sign) identity="$2"; shift 2 ;;
    --notarize) profile="$2"; shift 2 ;;
    --run) run=1; shift ;;
    -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
    *) echo "Unknown option $1 (see --help)" >&2; exit 2 ;;
  esac
done
[ -n "$profile" ] && [ -z "$identity" ] && { echo "--notarize needs --sign" >&2; exit 2; }

case "$(uname -m)" in arm64) arch=arm64; cli=arm64 ;; x86_64) arch=x86_64; cli=x64 ;; *) echo "Unsupported CPU" >&2; exit 1 ;; esac
major="$(sw_vers -productVersion | cut -d. -f1)"
[ "$major" -ge 26 ] || { echo "Sotto needs macOS 26 or later (this Mac runs $(sw_vers -productVersion))." >&2; exit 1; }
command -v swift > /dev/null || { echo "Install Xcode 26 (or its command line tools): xcode-select --install" >&2; exit 1; }
command -v bun > /dev/null || { echo "Install Bun to build the engine: curl -fsSL https://bun.sh/install | bash" >&2; exit 1; }

echo "==> Building the sotto daemon ($cli)"
mkdir -p "$here/build"
(cd "$root" && bun install --frozen-lockfile && bun apps/cli/scripts/build.ts --target "bun-darwin-$cli" --outfile "$here/build/sotto")

echo "==> Building the app ($arch)"
(cd "$here" && swift build -c release --arch "$arch")

echo "==> Bundling"
version="$(git -C "$root" describe --tags --abbrev=0 2>/dev/null | sed 's/^v//' || true)"
(cd "$here" && ARCH="$arch" DAEMON="$here/build/sotto" VERSION="${version:-0.1.0}" scripts/bundle.sh)
app="$here/build/Sotto.app"

if [ -n "$identity" ]; then
  echo "==> Signing with $identity"
  # Inside out, with the same entitlements bundle.sh applied (stated, not carried over from the ad hoc
  # signature, whose designated requirement must not survive); hardened runtime and timestamp for notarization.
  codesign --force --timestamp --options runtime --entitlements "$here/Bundle/daemon.entitlements" --sign "$identity" \
    "$app/Contents/Helpers/sotto"
  codesign --force --timestamp --options runtime --entitlements "$here/Bundle/Sotto.entitlements" --sign "$identity" "$app"
  codesign --verify --strict --deep --verbose=2 "$app"
fi

if [ -n "$profile" ]; then
  echo "==> Notarizing (this takes a few minutes)"
  zip="$here/build/Sotto.zip"
  ditto -c -k --keepParent "$app" "$zip"
  xcrun notarytool submit "$zip" --keychain-profile "$profile" --wait
  xcrun stapler staple "$app"
  spctl --assess --type execute --verbose "$app"
  rm -f "$zip"
fi

echo "==> Done: $app"
if [ "$run" -eq 1 ]; then open "$app"; fi
