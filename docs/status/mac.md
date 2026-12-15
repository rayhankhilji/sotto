# mac status

## Now

- v2 UI done (DIRECTION-v2, the design prototype `design/app/prototype/instrument.html` and the v2 tokens). Waiting on a Mac build: CI can't run (GitHub billing), so `SottoUI` and `SottoApp` have only been type-checked against stubs. `apps/mac/BUILD.md` lists what to check first.
- Next once design pushes `design/app/SPEC.md` v2: reconcile copy and sizes with it.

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
  - `Session/PillLabel`: the pill's stage copy, shown only once a stage has run 120 ms.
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
- **SottoUI**: see "v2 UI" below. (v1's cards, sidebar window, Models page and five-step onboarding are gone.)
- **SottoApp**:
  - CGEventTap talk key.
  - AVAudioEngine capture with level metering.
  - Speech: SpeechAnalyzer/SpeechTranscriber with live partials, or provider speech-to-text through `transcribe.run`.
  - AX focus and terminal cwd through sysctl and `proc_pidinfo`.
  - Insertion: pasteboard + ⌘V with clipboard restore.
  - Keychain → `config.setSecrets`.
  - Bundled daemon launch, permissions onboarding, launch at login (SMAppService), menu bar item.
  - `--snapshot <dir>` renders every view to PNG: windows and onboarding in light and dark, overlay states in dark (the instrument is always graphite).
- **Packaging**:
  - `scripts/bundle.sh` takes `ARCH`, `DAEMON` and `VERSION`, and ad hoc signs inside-out with the hardened runtime. The daemon gets allow-jit and allow-unsigned-executable-memory.
  - `scripts/build-app.sh` builds and runs with one command; `--sign` and `--notarize` are optional.
  - `apps/mac/BUILD.md`.
- **CI** `.github/workflows/mac.yml`:
  - Linux job: SottoKit.
  - macos-26 job: Bun daemon build, swift build and test, bundle, snapshots, artifacts.
  - Failures are reported as `::error`.
- **Verified** (Linux, Swift 6.4.3, 2026-12-15, before the follow-up slice):
  - `swift build && swift test`: **127 tests in 28 suites, all pass**.
  - With `SOTTO_DAEMON_BIN` set to a real Linux build of the daemon (`bun apps/cli/scripts/build.ts --target bun-linux-x64`), the RealDaemonTests pass: hello, providers, context gathered from this repo, the no-model error with dictation still landing, and an unknown retarget.
  - `SOTTO_LIVE=1`: one live compile + retarget through OpenRouter passed. The budget script ran before it ($2.20 of $18).
  - Not verified: anything that needs macOS. No CI run exists.
- **Follow-up slice** (2026-12-15, on 34456e1):
  - Retarget from history sends `restore`.
  - The lexicon stage row reads the daemon's `detail` ("4 terms found" becomes "4 terms to consider").
  - Provider failures name the provider ("OpenRouter couldn't compile that").
  - The fidelity line reads "2 terms added · your words checked" when no phrases were kept.
  - Verified:
    - 134 tests in 29 suites pass, with and without the real daemon.
    - `retargetFromHistoryUsesRestore` takes a design example, stores it as a history entry and retargets it to Codex on a fresh daemon. No model call.
    - The live test now also checks the lexicon `detail` (one call; spend $2.20).

- **v2 UI** (2026-12-15, `6b92482..1c51411` on `e5e3107`):
  - **The instrument** (`Overlay/Instrument.swift`, `PromptSheet.swift`) replaces the overlay. One shape is the pill (listening, compiling, inserted, error) and morphs on the `morph` spring into the sheet (ready, edit) or the question sheet. The panel is created once, fixed at 680 × 680 and transparent; nothing animates its frame. `ShapeHostingView.hitTest` passes clicks outside the shape. The panel is key only while a sheet or error shows.
  - **Hairpin meter**: a `Canvas` fed by a 13 + 1 sample ring at 30 Hz from smoothed RMS. Levels ease between ticks; silence shows dotted arms; on release each bar converges on the point (snappy spring, 10 ms stagger, under 450 ms). Compiling: the point breathes 1 ↔ 1.35 and the mono stage label rolls (y ±8, 160 ms), changing only after a stage has run 120 ms. Live words ride a capsule above the pill with a left fade.
  - **Sheet**: agent tabs (⇥ / ⇧⇥ re-render with no model call; the body cross-fades in 120 ms), lines land with a 14 ms stagger, then a 2 pt yellow underline sweeps under each added term. Long prompts end in a 32 pt fade and "N more lines ↓"; no line is ever cut. Footer: at most three hints; holding ⌥ swaps the primary to "Insert what I said", which pastes the locally cleaned transcript with no model call (`DictationSession.insertSpoken`). ⌥↵ also works from an error. Glosses open on 400 ms hover or ← →. Errors shake ±4 pt.
  - **Insert**: paste first, then the sheet folds to the pill, the point flashes, and the pill drops. **Review before inserting** (Settings, on by default): off, a compile pastes straight away and the pill says "Inserted · N terms".
  - **Key-down warming**: `provider.warm {target?}` fires with context gathering, detached; it never delays arm or compile.
  - **Window**: one column with a `History · Lexicon · Settings` segmented control in the toolbar. History shows the compression line ("N prompts · X words said → Y sent · Z terms added") and expands an entry in place into the instrument sheet. Lexicon: search and field chips. Settings: one grouped page (talk key, model and providers, agents, context, privacy). Menu bar: the hairpin as a template image, following the voice while listening and breathing while compiling; its menu holds the last three prompts, Open, Pause and Quit. Onboarding: four steps, opening on the instrument playing a real example.
  - **Lean**: no new dependencies. The 60 Hz level `Timer` and the status-item pulse timer are gone (a 30 Hz task runs only while listening). The meter's `TimelineView` is paused unless the meter shows; the breathing and flash are `phaseAnimator`s that exist only in those states. The audio engine stops when listening ends (unchanged). The NSTextView prompt view went; the prompt is SwiftUI `Text` with a `TextRenderer`.
  - **Measured on Linux**: product Swift 8,657 → 8,703 lines (SottoKit +304, SottoUI −182, SottoApp −76; the tested logic moved into SottoKit); tests 1,932 → 2,163 lines. Bundled fonts 251 KB → 201 KB (upright Spline Sans Mono and Host Grotesk only, no italics) plus `examples.json` 16 KB for the onboarding demo.
  - **Mac only, not yet measured**: bundle size, idle RSS and CPU, CPU while listening, key-up to first sheet frame, compile p50/p95, and that nothing redraws once the pill folds.
  - Verified: `swift test` **161 tests in 37 suites pass** (140 before). `SottoUI` and `SottoApp` type-check with 0 errors against stubs extended only from Apple's documentation pages.

## Decisions

- **Bundling: SwiftPM + shell scripts, no Xcode project.** It is reviewable text and builds the same in CI and locally. Fonts are copied into `Contents/Resources` rather than SwiftPM resources, because `Bundle.module` breaks signing.
- **The overlay panel takes key only while a sheet or an error shows.** Card keys come through a local NSEvent monitor. The talk key and Esc come through the event tap. Focus goes back to the target app before ⌘V.
- **Plain dictation goes through the daemon in verbatim mode, with a local fallback.** With no model, the daemon errors, so the app cleans the words locally and inserts them. Dictation always lands.
- **Esc keeps the entry in history**, marked not inserted.
- **History always sends `restore` when retargeting**, not only after -32004. The daemon uses what it still holds first, so this costs nothing, and it saves a failed round trip after a restart. Each prompt entry keeps `restore: {request, result}` byte-for-byte as compile.run took and returned it. `CompiledPrompt` keeps the received JSON and encodes it back while its fields are unchanged. Request ids carry a per-launch prefix, so a held id never belongs to another prompt. The context pack in `request` is stored in local history like everything else; nothing leaves the Mac.
- **Target override** lives in settings (`targetOverride`). It changes compile routes only.
- **Focused terminal tab = most recent tty input.** It needs no Automation permission and works in every terminal.
- **Cloud sign-in** is the trial flow. The device id is stored in the Keychain.
- **v2 deviations from the brief, each settled by the design prototype or a constraint:**
  - Meter pitch is 6 pt (the prototype's), not DIRECTION-v2's 4 pt: 13 bars at 4 pt don't fill a 76 pt meter.
  - Pill copy is sentence case ("Reading pool-hall · three.js", "Inserted · 2 terms") as in the prototype and SOTTO.md, not DIRECTION-v2's lowercase.
  - Glosses: ⇥ belongs to the agent tabs, so ← → walk the terms (as the prototype does). Hover still works.
  - The panel is 680 × 680, not the prototype's 600 × 600, so the 600 pt sheet's shadow isn't clipped.
  - The error pill shows the primary action and "⌥↵ as said"; other recovery actions moved to the menu bar and History.
  - The fidelity mark reads "your words kept".
  - Provider drag-to-reorder is gone from Settings (the local provider sorts first). Pause in the menu bar lasts until quit.

## Asks

- Daemon: `config` errors for "no model available" carry `error.data.provider: "sotto-cloud"` (the last provider tried). The app ignores the provider for `config` and says "No model to compile with". Dropping `provider` there would make the field mean "this provider failed" everywhere.
- Cloud: the Cloud domain (`api.sotto.dev`, overridable with `SOTTO_CLOUD_URL`) is not final.

## Risks

- **v2 rests on newer SwiftUI text APIs** (`TextRenderer`, `Text.LayoutKey`) for the line landing, underline sweep and term hover. They type-check, but their runtime behaviour in this layout is unproven; BUILD.md items 10 and 11 give the fallbacks.

- **No macOS compile yet.** Expect a handful of compile fixes on the first Mac build. `BUILD.md` lists the APIs to check first.
- No CI run ids (billing). The macos-26 runner label is also unproven.
- tmux and WezTerm mux: their shells aren't descendants of the terminal app, so cwd and agent detection fall back to dictation.
- fn key: the default "Press 🌐 key" system setting may intercept it. Onboarding offers Right Option.
- Ad hoc builds lose the Accessibility grant on every rebuild. Developer ID signing fixes this.

## Independent review (orchestrator-commissioned, 6cab83e..dcce50d)

A second engineer type-checked SottoUI and SottoApp against hand-built stubs of the Apple modules (declarations
copied from Apple's docs JSON) with Swift 6.3 and 6.4 in Swift 6 mode: 0 errors after fixes. Fixed: a Sendable
error in the event-tap callback, session work blocking the tap, clipped first words in Apple speech, SIGPIPE on
daemon death, paste refused in AX-poor terminals, overlay swallowing keys while fading, launchd PATH hiding gh/git,
iTerm2 shell detection, globe key code 179, Developer ID re-signing. Expected first-build errors: about 0–3, ranked
in BUILD.md under "Unverified until first Mac build". SottoKit: 140 tests pass on Linux.
