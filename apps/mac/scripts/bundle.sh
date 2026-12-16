#!/usr/bin/env bash
# Assembles build/Sotto.app from a release build and ad hoc signs it with the hardened runtime and the
# entitlements each binary needs. build-app.sh --sign re-signs with Developer ID and the same entitlements.
#
#   DAEMON=/path/to/sotto-darwin-arm64 VERSION=0.1.0 ARCH=arm64 scripts/bundle.sh
#
#   ARCH     arm64 (default) or x86_64. Uses .build/<arch>-apple-macosx/release/Sotto, building it if missing.
#   DAEMON   the `sotto` binary to bundle at Contents/Helpers/sotto. Without it the app is built without
#            its engine and says so on launch (useful for UI work only).
#   VERSION  CFBundleShortVersionString (default 0.0.0-dev).
set -euo pipefail
cd "$(dirname "$0")/.."
root="$(cd ../.. && pwd)"
arch="${ARCH:-arm64}"
version="${VERSION:-0.0.0-dev}"
build_number="$(git -C "$root" rev-list --count HEAD 2>/dev/null || echo 1)"
case "$arch" in arm64|x86_64) ;; *) echo "ARCH must be arm64 or x86_64, not $arch" >&2; exit 2 ;; esac

bin=".build/${arch}-apple-macosx/release/Sotto"
if [ ! -x "$bin" ]; then
  swift build -c release --arch "$arch"
fi

app="build/Sotto.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/Fonts" "$app/Contents/Helpers"

cp "$bin" "$app/Contents/MacOS/Sotto"
sed -e "s/__VERSION__/${version}/" -e "s/__BUILD__/${build_number}/" Bundle/Info.plist > "$app/Contents/Info.plist"
printf 'APPL????' > "$app/Contents/PkgInfo"

# Fonts: every family design bundles under design/fonts (all SIL OFL), upright faces only, with each licence,
# so the display face design picks (DIRECTION-v3 §13) registers with the rest. Then the real compiler outputs
# onboarding plays on the instrument. The lexicons are built into the daemon; the window reads them from it.
for dir in "$root"/design/fonts/*/; do
  family="$(basename "$dir")"
  find "$dir" -maxdepth 1 \( -name '*.ttf' -o -name '*.otf' \) ! -iname '*italic*' -exec cp {} "$app/Contents/Resources/Fonts/" \;
  cp "$dir/OFL.txt" "$app/Contents/Resources/Fonts/OFL-$family.txt"
done
cp "$root/design/examples/examples.json" "$app/Contents/Resources/examples.json"
# The auras: design's eight blurred landscapes (64 × 40 JPEGs, about 1 KB each), drawn behind feature cards.
mkdir -p "$app/Contents/Resources/Auras"
cp "$root"/design/auras/*.jpg "$app/Contents/Resources/Auras/"

# App icon. The brand iconset becomes AppIcon.icns (CFBundleIconFile), which every macOS reads. With Xcode 26's
# actool, design's Icon Composer document is compiled too (Assets.car, CFBundleIconName), so macOS 26 renders
# its own Liquid Glass, tinted and clear variants from the layers.
iconutil -c icns "$root/design/icon/Sotto.iconset" -o "$app/Contents/Resources/AppIcon.icns"
if xcrun --find actool >/dev/null 2>&1; then
  icon_tmp="$(mktemp -d)"
  partial="$icon_tmp/icon.plist"
  xcrun actool "$root/design/icon/Sotto.icon" --compile "$app/Contents/Resources" \
    --app-icon Sotto --platform macosx --target-device mac --minimum-deployment-target 26.0 \
    --output-partial-info-plist "$partial" --output-format human-readable-text --notices --warnings
  /usr/libexec/PlistBuddy -c "Add :CFBundleIconName string Sotto" "$app/Contents/Info.plist"
  rm -rf "$icon_tmp"
else
  echo "note: actool not found (Xcode 26); bundling the iconset icon only." >&2
fi

if [ -n "${DAEMON:-}" ]; then
  [ -x "$DAEMON" ] || { echo "DAEMON=$DAEMON is not an executable file" >&2; exit 1; }
  cp "$DAEMON" "$app/Contents/Helpers/sotto"
  chmod 755 "$app/Contents/Helpers/sotto"
else
  echo "warning: no DAEMON given; the app will report that its engine is missing." >&2
fi

# Ad hoc signature, inside out: the helper with the JIT entitlements, then the app.
if [ -f "$app/Contents/Helpers/sotto" ]; then
  codesign --force --options runtime --entitlements Bundle/daemon.entitlements --sign - "$app/Contents/Helpers/sotto"
fi
codesign --force --options runtime --entitlements Bundle/Sotto.entitlements --sign - "$app"
codesign --verify --strict --verbose=1 "$app"
echo "Built $app ($arch, $version)"
