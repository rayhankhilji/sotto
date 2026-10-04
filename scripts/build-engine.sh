#!/usr/bin/env bash
# Builds Engine/ (whisper.cpp + llama.cpp + C shim) into Frameworks/SottoEngine.xcframework.
# Usage: scripts/build-engine.sh [x86_64|arm64|universal]   (default: universal)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MODE="${1:-universal}"
BUILD="$ROOT/.build/engine"
OUT="$ROOT/Frameworks"
JOBS="$(sysctl -n hw.ncpu)"

case "$MODE" in
  universal) ARCHS=(x86_64 arm64) ;;
  x86_64|arm64) ARCHS=("$MODE") ;;
  *) echo "unknown mode $MODE" >&2; exit 1 ;;
esac

LIBS=()
for ARCH in "${ARCHS[@]}"; do
  echo "==> Building SottoEngine for $ARCH"
  cmake -S "$ROOT/Engine" -B "$BUILD/$ARCH" -G "Unix Makefiles" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_ARCHITECTURES="$ARCH" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 >/dev/null
  cmake --build "$BUILD/$ARCH" --target sotto_engine llama whisper -j "$JOBS" >/dev/null
  # Merge every static lib the shim depends on into one archive.
  find "$BUILD/$ARCH" -name '*.a' ! -name 'libSottoEngine.a' > "$BUILD/$ARCH/libs.txt"
  libtool -static -no_warning_for_no_symbols -o "$BUILD/$ARCH/libSottoEngine.a" $(cat "$BUILD/$ARCH/libs.txt")
  LIBS+=("$BUILD/$ARCH/libSottoEngine.a")
done

mkdir -p "$BUILD/universal" "$BUILD/headers"
lipo -create "${LIBS[@]}" -output "$BUILD/universal/libSottoEngine.a"
cp "$ROOT/Engine/include/sotto_engine.h" "$BUILD/headers/"
cat > "$BUILD/headers/module.modulemap" <<'MAP'
module SottoEngine {
    header "sotto_engine.h"
    link "c++"
    link framework "Accelerate"
    link framework "Foundation"
    link framework "Metal"
    link framework "MetalKit"
    export *
}
MAP

rm -rf "$OUT/SottoEngine.xcframework"
mkdir -p "$OUT"
xcodebuild -create-xcframework \
  -library "$BUILD/universal/libSottoEngine.a" -headers "$BUILD/headers" \
  -output "$OUT/SottoEngine.xcframework" >/dev/null
echo "==> $(lipo -archs "$BUILD/universal/libSottoEngine.a") → Frameworks/SottoEngine.xcframework ($(du -sh "$OUT/SottoEngine.xcframework" | cut -f1))"
