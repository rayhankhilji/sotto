#!/usr/bin/env bash
# One command to build Sotto.app on a Mac (macOS 26, Xcode 26 command line tools, Rust).
#
#   ./apps/mac/scripts/build-app.sh                         build, ad hoc signed, at apps/mac/build/Sotto.app
#   ./apps/mac/scripts/build-app.sh --run                   …and open it
#   ./apps/mac/scripts/build-app.sh --sign "Developer ID Application: Name (TEAMID)"
#   ./apps/mac/scripts/build-app.sh --sign "…" --notarize <notarytool keychain profile>
#
# Steps: build the `sotto` engine with cargo, build the Swift app in release, bundle (scripts/bundle.sh),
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

case "$(uname -m)" in arm64) arch=arm64; triple=aarch64-apple-darwin ;; x86_64) arch=x86_64; triple=x86_64-apple-darwin ;; *) echo "Unsupported CPU" >&2; exit 1 ;; esac
major="$(sw_vers -productVersion | cut -d. -f1)"
[ "$major" -ge 26 ] || { echo "Sotto needs macOS 26 or later (this Mac runs $(sw_vers -productVersion))." >&2; exit 1; }
command -v swift > /dev/null || { echo "Install Xcode 26 (or its command line tools): xcode-select --install" >&2; exit 1; }
command -v cargo > /dev/null || { echo "Install Rust to build the engine: https://rustup.rs" >&2; exit 1; }

# Ad hoc signatures change every build, and macOS ties the Accessibility grant to the signature, so each rebuild
# would need the grant again. A free "Apple Development" certificate (Xcode › Settings › Accounts, sign in) keeps
# the signature stable across builds: use it when there is one and no --sign was given.
if [ -z "$identity" ]; then
  auto="$(security find-identity -v -p codesigning 2>/dev/null | sed -nE 's/.*"(Apple Development: [^"]+)".*/\1/p' | head -1)"
  if [ -n "$auto" ]; then
    identity="$auto"
    echo "==> Signing with $identity (stable across rebuilds)"
  else
    echo "==> No Apple Development certificate: ad hoc signing. After each rebuild, Accessibility may need"
    echo "    turning on again (onboarding's \"Reset and ask again\" does it)."
  fi
fi

echo "==> Building the sotto engine ($triple)"
mkdir -p "$here/build"
cargo build --release --manifest-path "$root/apps/engine/Cargo.toml" --target "$triple"
cp "$root/apps/engine/target/$triple/release/sotto" "$here/build/sotto"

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
  # A secure timestamp (a network call to Apple) only matters for Developer ID distribution.
  case "$identity" in "Developer ID"*) ts="--timestamp" ;; *) ts="--timestamp=none" ;; esac
  codesign --force "$ts" --options runtime --sign "$identity" "$app/Contents/Helpers/sotto"
  codesign --force "$ts" --options runtime --entitlements "$here/Bundle/Sotto.entitlements" --sign "$identity" "$app"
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
