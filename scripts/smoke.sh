#!/usr/bin/env bash
# Builds and runs the engine smoke test against the Light tier models.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
M="$HOME/Library/Application Support/Sotto/Models"
LIB="$ROOT/Frameworks/SottoEngine.xcframework/macos-$( [ "$(uname -m)" = arm64 ] && echo arm64 || echo x86_64 )"
[ -d "$LIB" ] || LIB="$(ls -d "$ROOT"/Frameworks/SottoEngine.xcframework/macos-* | head -1)"
clang -O2 -I "$LIB/Headers" "$ROOT/Tools/smoke.c" "$LIB/libSottoEngine.a" -lc++ \
  -framework Accelerate -framework Foundation -framework Metal -framework MetalKit -o "$ROOT/.build/smoke"
"$ROOT/.build/smoke" "$M/ggml-base-q5_1.bin" "$M/Qwen3-0.6B-Q4_K_M.gguf" "${1:-$ROOT/Vendor/whisper.cpp/samples/jfk.wav}"
