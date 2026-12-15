# Building Sotto for macOS

The app has never been compiled on a Mac: CI could not run (GitHub billing), so only `SottoKit` has
been built and tested, on Linux. Expect a few compile errors in `SottoUI` and `SottoApp` on the
first build. The list at the end says where to look first.

## What you need

- A Mac on macOS 26 or later (Apple silicon or Intel).
- Xcode 26, or its command line tools (`xcode-select --install`). `swift --version` should say 6.2 or later.
- Bun (`curl -fsSL https://bun.sh/install | bash`), which builds the bundled `sotto` engine.

## Build and run, one command

From the repository root:

```sh
./apps/mac/scripts/build-app.sh --run
```

This builds the daemon with Bun (`bun-darwin-arm64` or `bun-darwin-x64`, to match the Mac), builds the
Swift app in release, assembles `apps/mac/build/Sotto.app` (`scripts/bundle.sh`), signs it ad hoc
with the hardened runtime, and opens it. Without `--run` it only builds.

To run the unit tests too:

```sh
cd apps/mac && swift test
SOTTO_DAEMON_BIN=$PWD/build/sotto swift test   # also drives the real engine (no keys, no network)
```

To render every view to PNG for review (no permissions, microphone or daemon needed):

```sh
apps/mac/build/Sotto.app/Contents/MacOS/Sotto --snapshot /tmp/sotto-snapshots
```

Run it from the repository root, or pass `--examples design/examples/examples.json`.

## First launch

Sotto lives in the menu bar (no Dock icon). Onboarding asks for:

1. **Microphone**: a system prompt.
2. **Accessibility**: System Settings → Privacy & Security → Accessibility, turn on Sotto. Sotto needs it
   to see the focused app and paste into it. Ad hoc signed builds get a new signature every build, so
   macOS may forget this grant after a rebuild. Remove Sotto from the list and add it again.
3. **Talk key**: hold fn by default. If holding fn opens the emoji picker or dictation, set System
   Settings → Keyboard → "Press 🌐 key to" → "Do Nothing", or pick Right Option in onboarding.
4. **Model**: a local Ollama or LM Studio is found automatically. Cloud keys go in the Keychain from
   Models → Add key, and are passed to the engine with `config.setSecrets`, never written to disk.

On-device speech (SpeechAnalyzer) downloads its language model the first time. That needs a network
connection once.

## Signing and notarizing for other Macs

You need a Developer ID Application certificate in your login keychain, and a notarytool profile:

```sh
xcrun notarytool store-credentials sotto-notary --apple-id you@example.com --team-id TEAMID
```

Then:

```sh
./apps/mac/scripts/build-app.sh --sign "Developer ID Application: Your Name (TEAMID)" --notarize sotto-notary
```

The script re-signs the daemon and then the app with a secure timestamp, keeping the entitlements from
`bundle.sh`:

- the app gets `Bundle/Sotto.entitlements` (audio input);
- the daemon gets `Bundle/daemon.entitlements` (allow-jit and allow-unsigned-executable-memory, needed by
  the Bun runtime).

It then submits a zip to the notary service, waits, staples the ticket, and checks the result with
`spctl --assess`. Ship `apps/mac/build/Sotto.app`, zipped with `ditto -c -k --keepParent`.

`release.yml` calls `scripts/bundle.sh` with `ARCH=arm64|x86_64`, `DAEMON=<path>`, `VERSION=<x.y.z>`.

## API uses to check first

These compile on paper against Apple's documentation but were never built. The first build tells.

### Swift 6 concurrency

- `NSEvent.addLocalMonitorForEvents` handler and the `NSWorkspace` notification observer closure
  (`AppController.swift`). If the compiler calls them non-Sendable, wrap the body in
  `MainActor.assumeIsolated`.
- `kSec*` constants (`Keychain.swift`) under strict concurrency.
- The CGEventTap callback passed as a C function pointer (`HotkeyTap.swift`).

### Darwin and C

- The `devname` / `stat` name clash and `kinfo_proc` field paths such as `kp_proc.p_pid` and
  `kp_eproc.e_tdev` (`ProcessTable.swift`).
- `proc_pidinfo` and `PROC_PIDVNODEPATHINFO` being visible through `import Darwin`.

### SwiftUI

- `glassEffect(_:in:)` and the Reduce Transparency fallback (`Theme.swift`).
- `TimelineView(.animation(minimumInterval:paused:))`, which drives the term settle animation.
- `onGeometryChange(for:of:action:)`.
- `AttributedString` with a SwiftUI `Color` foreground.
- `Image(systemName: "accessibility")`, which may need another symbol name.

### AppKit

- `NSTextView.draw(_:)` override that draws term highlights before the text, and the flipped-coordinate
  conversion for the gloss anchor (`PromptTextView.swift`).
- `NSHostingController.sceneBridgingOptions` bridging the toolbar and `.searchable` into the main window.
- `NSMenuItem.sectionHeader(title:)` in the menu bar menu.
- The overlay `NSPanel` (`.nonactivatingPanel`) becomes key only while a card shows, so card keys reach
  the local monitor. Check two things:
  - Return, E, Tab and 1/2/3 reach the card;
  - after Esc or insert, focus goes back to the terminal (`relinquishKey`).
- Snapshot rendering through `cacheDisplay`. Glass may render flat offscreen.

### Speech

- `SpeechTranscriber` with `.volatileResults`: check that partials replace each other and finals
  accumulate (`Speech.swift`).
- Whether SpeechAnalyzer needs `SFSpeechRecognizer.requestAuthorization`. The usage string is in
  `Info.plist`, but no authorization request is made.
- Audio arriving before `analyzer.start` returns is converted and yielded right away, not buffered.

### Input

- Holding fn with the system "Press 🌐 key" setting left at its default.
- ⌘V posted to `cghidEventTap` in sandbox-free, hardened-runtime builds.
- Clipboard restore after 400 ms.
