# mac status

## Now

- Done for this round. Waiting on a Mac build: CI can't run (GitHub billing), so `SottoUI` and `SottoApp` have never been compiled. `apps/mac/BUILD.md` has the one-command build and the APIs to check first.

## Done

- **Package** `apps/mac/Package.swift` (SwiftPM tools 6.0, Swift 6 mode, macOS 26):
  - `SottoKit`: pure Swift, builds and tests on Linux.
  - `SottoUI` and `SottoApp`: macOS only, declared under `#if os(macOS)`.
  - Product `Sotto`.
- **SottoKit**
  - `RPC/`:
    - Swift mirrors of every contract type, including `Intent.symptom` and `TermUse.use`, decoded leniently.
    - Typed method descriptors, NDJSON framing and the `DaemonClient` actor. It correlates requests, routes progress per request, sends `compile.cancel` on cancellation, applies timeouts, restarts on crash with backoff, and re-sends Keychain secrets after every restart.
    - `RPCFailure` maps -32001..-32005 and `error.data {kind, hint}` to product errors.
  - `Session/DictationSession`: the whole flow as a pure state machine that returns effects. It covers retarget, edit, questions, stale results, talking over a compile, Esc from every phase (kept in history as not inserted) and failures that keep the words.
  - `Session/StageTrack`: the spec's stage rows. Rows under 120 ms are hidden, at most two completed rows show, and it formats elapsed time.
  - `Hotkey/`: gestures (hold, tap, double-tap hands-free, interrupt, Esc), talk keys and card keys.
  - `Detection/`:
    - App catalog and agent process recognition.
    - Editor focus classification.
    - Terminal resolver: the focused tab is the tty with the latest input, with the window title as tie-break.
    - Target override.
  - `History/`: JSONL store with upsert and compaction, search, day grouping and meta lines.
  - `Settings/`, `Text/` (dictation cleaner, answer matcher, highlights, fidelity line, latency formats, cubic-bezier easing), `Audio/` (level smoothing, mark scale, silence, WAV).
  - `Cloud/CloudTrial`: device id and the `POST v1/license/trial` request and parse.
  - `Snapshot/DesignExamples`: reads `design/examples/examples.json` (new schema).
- **SottoUI** (implements `design/app/SPEC.md`):
  - Overlay: listening, compiling, question, ready, edit, inserted and error cards. The ready card shows the term highlight settle and the gloss popover with the "In this prompt" use line.
  - Main window: History, Models, Lexicon (fields column 212 with truncation) and Settings.
  - Onboarding: five steps.
  - Liquid Glass, with a Reduce Transparency fallback.
- **SottoApp**:
  - CGEventTap talk key.
  - AVAudioEngine capture with level metering.
  - Speech: SpeechAnalyzer/SpeechTranscriber with live partials, or provider speech-to-text through `transcribe.run`.
  - AX focus and terminal cwd through sysctl and `proc_pidinfo`.
  - Insertion: pasteboard + ⌘V with clipboard restore.
  - Keychain → `config.setSecrets`.
  - Bundled daemon launch, permissions onboarding, launch at login (SMAppService), menu bar item.
  - `--snapshot <dir>` renders every view to PNG in light and dark.
- **Packaging**:
  - `scripts/bundle.sh` takes `ARCH`, `DAEMON` and `VERSION`, and ad hoc signs inside-out with the hardened runtime. The daemon gets allow-jit and allow-unsigned-executable-memory.
  - `scripts/build-app.sh` builds and runs with one command; `--sign` and `--notarize` are optional.
  - `apps/mac/BUILD.md`.
- **CI** `.github/workflows/mac.yml`:
  - Linux job: SottoKit.
  - macos-26 job: Bun daemon build, swift build and test, bundle, snapshots, artifacts.
  - Failures are reported as `::error`.
- **Verified** (Linux, Swift 6.4.3, 2026-12-15):
  - `swift build && swift test`: **127 tests in 28 suites, all pass**.
  - With `SOTTO_DAEMON_BIN` set to a real Linux build of the daemon (`bun apps/cli/scripts/build.ts --target bun-linux-x64`), the RealDaemonTests pass: hello, providers, context gathered from this repo, the no-model error with dictation still landing, and an unknown retarget.
  - `SOTTO_LIVE=1`: one live compile + retarget through OpenRouter passed. The budget script ran before it ($2.20 of $18).
  - Not verified: anything that needs macOS. No CI run exists.

## Decisions

- **Bundling: SwiftPM + shell scripts, no Xcode project.** It is reviewable text and builds the same in CI and locally. Fonts are copied into `Contents/Resources` rather than SwiftPM resources, because `Bundle.module` breaks signing.
- **The overlay panel takes key only while a card shows.** Card keys come through a local NSEvent monitor. The talk key and Esc come through the event tap. Focus goes back to the target app before ⌘V.
- **Plain dictation goes through the daemon in verbatim mode, with a local fallback.** With no model, the daemon errors, so the app cleans the words locally and inserts them. Dictation always lands.
- **Esc keeps the entry in history**, marked not inserted.
- **Target override** lives in settings (`targetOverride`). It changes compile routes only.
- **Focused terminal tab = most recent tty input.** It needs no Automation permission and works in every terminal.
- **Cloud sign-in** is the trial flow. The device id is stored in the Keychain.

## Asks

- runtime: fill the existing optional `compile.progress` `detail` field on the lexicon stage with the term count (for example "4 terms found"). The daemon never sends `detail` today, so the row falls back to "Terms found". No contract change.
- runtime: `compile.retarget` only knows requests from the current daemon process. Retargeting from history after a restart needs it to accept the intent:

  ```diff
   "compile.retarget": {
  -  params: { requestId: string; target: Target };
  +  params: { requestId: string; target: Target; intent?: Intent; utterance?: string };
     result: CompileResult;
   };
  ```
- runtime: return the cleaned words when `mode: "verbatim"` has no model, instead of -32001. The app's local cleaner covers this for now.
- contracts: always set `error.data.provider` on provider errors, so the app can name the provider.
- cloud: the Cloud domain (`api.sotto.dev`, overridable with `SOTTO_CLOUD_URL`) is not final.

## Risks

- **No macOS compile yet.** Expect a handful of compile fixes on the first Mac build. `BUILD.md` lists the APIs to check first.
- No CI run ids (billing). The macos-26 runner label is also unproven.
- tmux and WezTerm mux: their shells aren't descendants of the terminal app, so cwd and agent detection fall back to dictation.
- fn key: the default "Press 🌐 key" system setting may intercept it. Onboarding offers Right Option.
- Ad hoc builds lose the Accessibility grant on every rebuild. Developer ID signing fixes this.
