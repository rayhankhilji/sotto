# stt: local speech to text and the dictation router

## Now

Done for this pass. Waiting on the first Mac build for the items in `apps/mac/BUILD.md` 24–30.

## Done

- **FluidAudio vendored, trimmed** (`apps/mac/Vendor/FluidAudio`). It went from 17.8 MB / 1,029 files upstream
  (386 library files, 106,481 lines) to 0.77 MB / 63 files (58 Swift files, 16,884 lines). Kept: Parakeet
  TDT v3 batch ASR, Silero VAD, the resumable model download stack and LICENSE. `VENDORED.md` lists every cut,
  the upstream commit and how to update. It is a macOS-only SwiftPM target that only SottoApp links; `mac.yml`
  builds it as its own step.
  - Verified on Linux: upstream and trimmed trees type-checked against empty Apple stubs, with errors keyed by
    file, line and message. The trim adds no error (with and without `DEBUG`). Extensions on Core ML types,
    which that method can't see, were checked by hand.
- **Transcriber** (SottoKit `Transcription/`). One protocol for every engine: start, live partials
  (confirmed + volatile), finish, cancel.
  - `RedecodingTranscriber` streams Parakeet by re-decoding the growing recording every ≥ 0.6 s, sharing one
    `BatchWindowReuseContext` per utterance, and confirms words two guesses agree on. FluidAudio's own
    streaming manager waits for 13 s of audio before its first words.
  - Verified: tests with a scripted recogniser cover monotonic confirmation, the reused last guess, VAD
    silence, failures and cancel.
- **Engines and fallback.** Automatic (the default) and Parakeet use Parakeet once its model is ready on Apple
  silicon; otherwise Apple's SpeechAnalyzer. A failed load marks the model failed and the next utterance uses
  Apple. Providers are unchanged.
- **Model management** (`SpeechParakeet.swift`). The model downloads on demand into
  `~/Library/Application Support/Sotto/Models`: 484 MB (int8 encoder 446 MB, plus 1.1 MB VAD).
  - Progress comes from bytes on disk. Cancel and resume work through `.partial` files; Delete removes the
    folder.
  - It prewarms at launch only if downloaded, the setting is on and Parakeet is the engine in use. It unloads
    after 10 minutes idle.
- **Router** (§9). AI targets compile, everything else dictates:
  - terminals running an agent, Cursor (an unknown focus now goes to its agent), Claude, Codex and ChatGPT
    desktop;
  - browsers whose focused tab is claude.ai, chatgpt.com, gemini.google.com, aistudio.google.com,
    cursor.com/agents, v0.dev, bolt.new, lovable.dev or replit.com. The tab comes from `AXURL` of the focused
    `AXWebArea`, or from the window title.
  - Per-app "always prompt / always dictate" overrides are in `AppSettings.routeOverrides`.
  - Verified: table tests over bundle ids, URLs and titles.
- **Dictation path.** Transcript → `DictationCleaner` → paste, with no card, recorded as dictation, and
  **no daemon call**. The cleaner drops fillers, comma-fenced "you know," / "like,", cut-offs and stutters,
  and fixes spacing and casing. It never rewords.
  - Speed: 282 µs per 124-word paragraph in release (420 µs in debug) on the Linux container.
- **Tests:** 205 tests in 42 suites pass on Linux. `SottoApp` type-checks with 0 errors against the
  stub SDK plus a stub FluidAudio.

## Decisions

- FluidAudio over OpenWhispr (Electron), VoiceInk and MacParakeet (GPL) and WhisperKit (slower). Logged in
  SOTTO.md.
- Per-app overrides are keyed by bundle id only, not per site.
- Silero VAD answers "did they say anything" before decoding, so room noise gives "didn't hear anything"
  instead of invented words. If VAD is missing, every recording counts as speech.

## Asks

- **mac agent:** the Settings › Dictation row now takes `AppModel.parakeet: TranscriptionEngineStatus?`
  (replacing `ModelDownload`), with `downloadParakeet`, `cancelParakeetDownload` and `deleteParakeet`
  actions. The picker gained Automatic and Parakeet. Restyle freely. A UI for `routeOverrides` (per-app
  list) is yours to add.

## Risks

- Nothing here has run on a Mac: the FluidAudio compile, the download, ANE load time, RSS (estimated
  0.3–0.6 GB), WER and latency, and Chromium's `AXURL`. See `apps/mac/BUILD.md` 24–30.
