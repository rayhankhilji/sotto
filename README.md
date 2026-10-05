# Sotto

**Think. Speak. Do.** Voice dictation for macOS. Hold a key, talk, and polished text appears wherever your cursor is.

Sotto runs three ways, switchable anytime:

| Engine | What runs where | Cost |
|---|---|---|
| **Sotto Cloud** (default) | Groq Whisper Large v3 Turbo + gpt-oss rewriting, via our proxy (`cloud/`) | 2,000 free words/week, Pro unlimited |
| **On this Mac** | whisper.cpp + llama.cpp, models downloaded once (Light / Balanced / Studio, recommended per Mac) | Free forever, offline |
| **Your Groq key** | Straight from your Mac to Groq | Free (your Groq account) |

## Features

- Hold-to-talk (fn, right ⌥, right ⌘ or ⌃⌥), double-tap for hands-free, Esc to cancel
- Smart rewriting: fillers removed, self-corrections applied ("2… actually 3"), lists formatted, numbers/emails/times written naturally
- Command mode: select text, hold key + ⌃, say "make this friendlier" / "translate to Spanish"
- Styles per app type (personal, work, email, other): formal, casual, very casual, excited
- Context awareness: reads the text before your cursor for spelling and continuity (never password fields)
- Developer mode in editors/terminals: identifiers verbatim, `@file` tags in Cursor, no stray periods
- Dictionary with auto-learning from your corrections, snippets, notes, chat
- Whisper mode (quiet speech gain), media muting while dictating, paste last transcript (⌃⌘V)
- History with stats (words, WPM, streak), menu bar, floating Sotto bar

## Build

Requirements: Xcode 16+, CMake, XcodeGen (`brew install cmake xcodegen`).

```bash
git clone --recursive https://github.com/rayhankhilji/sotto && cd sotto
scripts/build-engine.sh            # whisper.cpp + llama.cpp → Frameworks/SottoEngine.xcframework (universal)
xcodegen generate
xcodebuild -scheme Sotto -configuration Release build
```

Tests: `xcodebuild -scheme Sotto test` (app) and `cd cloud && npm test` (backend).
Engine smoke test (needs the Light models downloaded): `scripts/smoke.sh`.

Debug helpers: `Sotto --snapshot <dir> [--dark]` renders every screen to PNG; `Sotto --export-icon <dir>` renders the app icon.

## Layout

```
Engine/        C API over whisper.cpp + llama.cpp (single shared ggml)
Sotto/         SwiftUI + AppKit app (Core/ services, Features/ screens, DesignSystem/)
cloud/         Sotto Cloud: Vercel functions, Upstash Redis, Stripe
scripts/       engine build, smoke test, asset tools
```

See [cloud/README.md](cloud/README.md) to deploy Sotto Cloud.
