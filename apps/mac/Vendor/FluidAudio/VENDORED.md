# FluidAudio (vendored, trimmed)

- Upstream: https://github.com/FluidInference/FluidAudio
- Commit: `e2097ea7cca9e1457c927d16e3aea97053f0e3b0` (2026-12, "perf(asr/cohere): compute the 2.0 cross-attention K/V once per window")
- License: Apache-2.0, see `LICENSE` (upstream's, unchanged). Copyright FluidInference.

Sotto uses it for on-device dictation: Parakeet TDT 0.6B v3 on the Neural Engine, Silero VAD to tell
speech from room noise, and FluidAudio's resumable Hugging Face downloader. Everything else is gone.
Upstream supports the same shape itself (its tools-6.2 manifest builds ASR/VAD only with `traits: []`).

## Size

|                         | Upstream checkout | Vendored here |
| ----------------------- | ----------------: | ------------: |
| Files (excluding .git)  |             1,029 |            63 |
| Bytes on disk           |           17.8 MB |        0.77 MB |
| Library Swift files     |               386 |            58 |
| Library Swift lines     |           106,481 |        16,884 |

The models are never in git or the app bundle. They download on first use to
`~/Library/Application Support/Sotto/Models/`: Parakeet TDT 0.6B v3 (int8 encoder) is 483 MB
(Preprocessor 0.5, Encoder 446.2, Decoder 23.6, JointDecisionv3 12.7, vocabulary 0.2), Silero VAD 1.1 MB.
Sizes are from the Hugging Face tree API for `FluidInference/parakeet-tdt-0.6b-v3-coreml` and
`FluidInference/silero-vad-coreml`. Model licenses: Parakeet TDT 0.6B v3 is CC-BY-4.0 (NVIDIA),
Silero VAD is MIT.

## What was kept

- `ASR/Parakeet/SlidingWindow/TDT/`: `AsrManager` (batch transcription, long audio through `ChunkProcessor`),
  `AsrModels` (download and load), the TDT v2/v3 decoders.
- `ASR/Parakeet/SlidingWindow/CustomVocabulary/`: `CustomVocabularyTerm` and its context, used by the v3
  decoder's decode-time biasing (no CTC model needed).
- `ASR/Parakeet/TokenDeduplication/`, `ASR/Parakeet/AsrTypes.swift`.
- `VAD/`: Silero `VadManager` (batch and streaming).
- `Shared/`: download stack (`Download/`), audio conversion, ANE memory helpers, logging, system info.
- `ModelNames.swift`, `ModelRegistry.swift`; `Sources/MachTaskSelfWrapper` (4-line C shim `SystemInfo` uses).

## What was removed

- Whole subsystems: `TTS/`, `Diarizer/`, `Speaker/`, `Enhancement/`, `ITN/`, `Decision/`.
- Other ASR families: Canary, Cohere, LFM3Audio, Nemotron Transcribe Lite, Paraformer, SenseVoice,
  Parakeet Unified, Parakeet EOU and Nemotron streaming (`ASR/Parakeet/Streaming/`), FSMN VAD.
- The sliding-window streaming manager (`SlidingWindowAsrManager`, `SlidingWindowAsrSession`,
  `SlidingWindowTokenUpdate`): it only emits text once 13 s of audio (11 s chunk + 2 s right context)
  have arrived, which never happens in most dictation. Sotto streams by re-decoding instead
  (`SottoKit/Transcription/RedecodingTranscriber.swift`).
- CTC keyword spotting and vocabulary rescoring (`CustomVocabulary/Rescorer`, `WordSpotting`, `BKTree`,
  `VocabularyBoostingSession`, `SlidingWindow/CTC`): only the removed streaming manager used them.
- Unused shared files: `AudioSource`, `AudioStream`, `AudioMelSpectrogram`, `AssetDownloader`,
  `CoreAIStorage`, `Float16Conversion`, `ModelWarmup`, `ZeroCopyFeatureProvider`, `LogitsArgmax`,
  `PunctuationCommitLayer`, `ParakeetLanguageModels`, `AudioBuffer`, `FluidAudioSwift.swift`.
- Targets and files outside the library: the `NemoTextProcessing` binary target (prebuilt Rust
  xcframework), `LuxTtsG2pResources`, `FastClusterWrapper`, the `fluidaudiocli` CLI and its benchmarks,
  `Tests/`, `Documentation/`, `Examples/`, `Scripts/`, `ThirdPartyLicenses/` (all of which cover removed code).

## What was changed (every edit to a kept file)

1. `ModelNames.swift`: `Repo` keeps only the ASR TDT family (v2, v3, Redux, Ultra, Phonon-2/2.5, Bark 3,
   TDT-CTC 110M, Japanese), the CTC 110M/0.6B entries and Silero VAD; `ModelNames` keeps `ASR`, `CTC`,
   `TDTJa` and `VAD`. Switch arms for removed repos were deleted; nothing else changed.
2. `ASR/Parakeet/AsrTypes.swift`: `ASRResult` loses `ctcReplacements` and `withRescoring(...)`, which carried
   the removed CTC rescorer's results.
3. `ASR/Parakeet/SlidingWindow/CustomVocabulary/CustomVocabularyContext.swift`: `loadWithCtcTokens(from:ctcVariant:)`
   is removed (it loads the CTC models).
4. `NemotronVocabularyBias.swift` moved from `ASR/Parakeet/Streaming/Nemotron/` to
   `ASR/Parakeet/SlidingWindow/TDT/Decoder/` (the TDT v3 decoder uses it), without its extension on the removed
   `StreamingNemotronMultilingualAsrManager`.
5. `ASR/Parakeet/WordBoundary.swift` (new): `isWordBoundary` and `stripWordBoundaryPrefix`, moved unchanged out
   of the removed `VocabularyRescorer+Utilities.swift`.

## How the trim was checked

FluidAudio needs CoreML, so it can't be built on Linux. Instead both trees, upstream and trimmed, were
type-checked on Linux (Swift 6.4.3, with and without `-D DEBUG`) against empty `CoreML`, `Accelerate`,
`AVFoundation`, `OSLog` and other Apple modules. Every error was keyed by file, source line and message.
The trimmed tree produces no error the upstream tree doesn't, so every name it uses still resolves to a
kept declaration. Methods called on Apple-typed values aren't covered by that check (the receiver's type
is unknown); the extensions FluidAudio adds to `MLModel`, `MLMultiArray`, `MLComputeUnits` and `Float`
were checked by hand, and the two in use (`MLModel+Prediction.swift`, `MLMultiArray+Extensions.swift`) are kept.
The first real compile is the macOS CI job's "Build vendored FluidAudio" step.

## Updating

Copy the same paths from a newer upstream commit, re-apply the five edits above, and run the check again.
Keep this file's commit and sizes current.
