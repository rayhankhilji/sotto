# mac status

## Now

- SottoUI (overlay, prompt card, main window, onboarding) and SottoApp (hotkey tap, audio, Apple speech, AX + terminal cwd, insertion, Keychain, daemon launch, menu bar).

## Done

- **Package** `apps/mac/Package.swift` (SwiftPM, tools 6.0, Swift 6 language mode): `SottoKit` (pure, Linux), `SottoUI` + `SottoApp` (macOS only, declared under `#if os(macOS)`).
- **SottoKit**
  - `RPC/`: Swift mirrors of every contract type (`Models.swift`), typed method descriptors for every `DaemonMethods` entry (`Methods.swift`), newline-delimited JSON-RPC framing + UTF-8-safe line splitter, `DaemonClient` actor (request/response correlation, `compile.progress` routing per requestId, task cancellation → `compile.cancel`, per-call timeouts, crash restart with exponential backoff, crash-loop give-up, hello/protocol check and Keychain secrets re-sent on every restart), `ProcessTransport` (Foundation `Process`, works on Linux), `DaemonLocator`.
  - `ContextPack` keeps the raw JSON and sends it back verbatim, so fields added to the contract later survive the app.
  - `Session/DictationSession`: pure state machine, idle → listening → transcribing → compiling → question → ready → inserted / cancelled / failed, returning effects for the shell. Covers retarget, edit, spoken and keyed answers, stale-result rejection, talking over a compile, failures that keep the user's words (Return inserts them as spoken).
  - `Hotkey/`: `GestureRecognizer` (hold, tap discard, double-tap hands-free, interrupt by another key, Esc), `Hotkey` (fn / right ⌥ / right ⌘ / right ⌃ with device-side flag bits), `CardKeys` (Return, ⌘Return, E, Esc, Tab/⇧Tab retarget, 1/2/3).
  - `Detection/`: bundle id catalog (terminals, editors, agent apps), agent process recognition (native and node-hosted), editor focus classification from AX labels, `TerminalResolver` (tty sessions under the terminal app, foreground job via tpgid, focused tab by tty input time + window title).
  - `History/` JSONL store (append, compaction, torn-line tolerant), `Settings/`, `Text/` (dictation cleaner, answer matcher, term highlighter), `Audio/` (level, silence, WAV).
  - Verified: `swift build && swift test` on Linux (Swift 6.4.3): **94 tests, 17 suites, all pass**, including a real child process over pipes (`Tests/SottoKitTests/Fixtures/fake-daemon.py`) for compile + progress + crash/restart with stderr.
- **CI** `.github/workflows/mac.yml`: SottoKit on Linux (swift:6.2 container) + macOS 26 runner build/test/bundle/snapshot; failures as `::error`, results as `::notice` annotations.

## Decisions

- **Bundling: SwiftPM + a shell script, no Xcode project.** `scripts/bundle.sh` assembles `Sotto.app` (Info.plist, icns from `design/icon/Sotto.iconset`, Spline Sans Mono, daemon at `Contents/Helpers/sotto`) and signs it ad hoc with hardened runtime. Why: reviewable text, builds the same in CI and locally, nothing generated to keep in sync. No SwiftPM resources (`Bundle.module` puts bundles at the .app root, which breaks signing); fonts are copied to `Contents/Resources` and registered at launch.
- **Plain dictation is cleaned locally** (`DictationCleaner`: fillers, spacing, capitalisation), not sent to `compile.run` in verbatim mode. Why: instant, offline, works with no model configured, and keeps non-agent text off the network. Agent contexts always compile.
- **Card keys go through the event tap**, not a key window, so the terminal keeps focus and ⌘V lands where the user was. The panel only becomes key while editing.
- **Focused terminal tab = most recent tty input** (tty device atime), with the window title as a tie-breaker. Works for every terminal without Automation permission. tmux panes resolve to the tmux client (see Risks).
- A failed compile never loses words: the error card offers Return to insert what was said.

## Asks

- (none yet)

## Risks

- macOS 26 runner label (`macos-26`) availability; will fall back to `macos-15` if it never starts.
- tmux / WezTerm mux: shells aren't descendants of the terminal app, so cwd/agent detection falls back to dictation there.
