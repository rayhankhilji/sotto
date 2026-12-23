#!/usr/bin/env bash
# Assembles build/Sotto.app from a release build and ad hoc signs it with the hardened runtime and the
# entitlements the app needs. build-app.sh --sign re-signs with Developer ID the same way.
#
#   DAEMON=../engine/target/release/sotto VERSION=0.1.0 ARCH=arm64 scripts/bundle.sh
#
#   ARCH     arm64 (default) or x86_64. Uses the release build SwiftPM reports (--show-bin-path), building it if missing.
#   DAEMON   the `sotto` engine (apps/engine, built with cargo for ARCH) to bundle at Contents/Helpers/sotto.
#            Without it the app is built without
#            its engine and says so on launch (useful for UI work only).
#   VERSION  CFBundleShortVersionString (default 0.0.0-dev).
set -euo pipefail
cd "$(dirname "$0")/.."
root="$(cd ../.. && pwd)"
arch="${ARCH:-arm64}"
version="${VERSION:-0.0.0-dev}"
build_number="$(git -C "$root" rev-list --count HEAD 2>/dev/null || echo 1)"
case "$arch" in arm64|x86_64) ;; *) echo "ARCH must be arm64 or x86_64, not $arch" >&2; exit 2 ;; esac

# Ask SwiftPM where it put the build: the folder differs between Swift versions and with --arch
# (.build/<arch>-apple-macosx/release on some, .build/apple/Products/Release on others).
bin="$(swift build -c release --arch "$arch" --show-bin-path)/Sotto"
if [ ! -x "$bin" ]; then
  swift build -c release --arch "$arch"
fi
[ -x "$bin" ] || { echo "No Sotto binary at $bin after building; nothing bundled." >&2; exit 1; }

app="build/Sotto.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Helpers"

cp "$bin" "$app/Contents/MacOS/Sotto"
sed -e "s/__VERSION__/${version}/" -e "s/__BUILD__/${build_number}/" Bundle/Info.plist > "$app/Contents/Info.plist"
printf 'APPL????' > "$app/Contents/PkgInfo"

# The real compiler outputs onboarding plays on the instrument. The lexicons are built into the daemon; the
# window reads them from it. Type is SF Pro and SF Mono only (DIRECTION-v4 §5); the one bundled font is for
# the texture atlas (below).
cp "$root/design/examples/examples.json" "$app/Contents/Resources/examples.json"
# The 17 photographs for the window's image slots (DIRECTION-v4 §6, design/images/README.md), already cropped
# to each slot at 2x. A slot without its file shows the flat fallback; files the user puts in
# ~/Library/Application Support/Sotto/Images win over these by name.
mkdir -p "$app/Contents/Resources/Images"
find "$root/design/images" -maxdepth 1 -name '*.jpg' ! -name 'contact-sheet.jpg' -exec cp {} "$app/Contents/Resources/Images/" \;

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
# The 1024 px master icon as design ships it, and the menu bar template: design's
# pixel-fitted small cut at 16 and 18 pt with @2x (StatusItem loads SottoTemplate-16pt).
cp "$root/design/icon/icon-1024.png" "$app/Contents/Resources/icon-1024.png"
cp "$root"/design/icon/menubar/SottoTemplate*.png "$app/Contents/Resources/"
# The companies' own icons (design/brand-icons, provenance in SOURCE.md), shown when an app isn't installed or
# is a CLI; the installed app's icon always wins.
mkdir -p "$app/Contents/Resources/BrandIcons"
find "$root/design/brand-icons" -maxdepth 1 \( -name '*.png' -o -name '*.jpg' -o -name '*.svg' \) \
  -exec cp {} "$app/Contents/Resources/BrandIcons/" \;
# JetBrains Mono Medium (OFL, Bundle/Fonts/OFL.txt) for the texture glyph atlas only; the UI never sets it.
mkdir -p "$app/Contents/Resources/Fonts"
cp Bundle/Fonts/JetBrainsMono-Medium.ttf Bundle/Fonts/OFL.txt "$app/Contents/Resources/Fonts/"
# The image-slot textures (Shaders/Textures.metal). SwiftPM doesn't compile Metal, so it's built here; Xcode 26
# ships the Metal toolchain as a separate component (xcodebuild -downloadComponent MetalToolchain). Without the
# metallib the slots show their plain paintings.
metal_tmp="$(mktemp -d)"
if xcrun -sdk macosx metal -c -mmacosx-version-min=26.0 Shaders/Textures.metal -o "$metal_tmp/Textures.air" &&
  xcrun -sdk macosx metallib "$metal_tmp/Textures.air" -o "$app/Contents/Resources/Textures.metallib"; then
  :
else
  echo "warning: the Metal toolchain failed; image slots will show their paintings without textures." >&2
fi
rm -rf "$metal_tmp"

if [ -n "${DAEMON:-}" ]; then
  [ -x "$DAEMON" ] || { echo "DAEMON=$DAEMON is not an executable file" >&2; exit 1; }
  cp "$DAEMON" "$app/Contents/Helpers/sotto"
  chmod 755 "$app/Contents/Helpers/sotto"
else
  echo "warning: no DAEMON given; the app will report that its engine is missing." >&2
fi

# Ad hoc signature, inside out: the helper (a native binary: hardened runtime, no entitlements), then the app.
if [ -f "$app/Contents/Helpers/sotto" ]; then
  codesign --force --options runtime --sign - "$app/Contents/Helpers/sotto"
fi
codesign --force --options runtime --entitlements Bundle/Sotto.entitlements --sign - "$app"
codesign --verify --strict --verbose=1 "$app"
echo "Built $app ($arch, $version)"
