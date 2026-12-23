import Foundation

/// Model repositories on HuggingFace
public enum Repo: String, CaseIterable, Sendable {
    case vad = "FluidInference/silero-vad-coreml"
    case parakeetV3 = "FluidInference/parakeet-tdt-0.6b-v3-coreml"
    /// Parakeet Redux: moondream's ternary ({-1, 0, +1}) re-training of
    /// parakeet-tdt-0.6b-v3. Same tokenizer, 15 s window and decoder/joint
    /// contract as v3; the encoder ships as exact 2-bit palettized weights
    /// (~180 MB vs ~425 MB). Loaded through `AsrModelVersion.redux`.
    case parakeetRedux = "FluidInference/parakeet-redux-coreml"
    /// Parakeet Ultra: moondream's full-precision post-training of
    /// parakeet-tdt-0.6b-v3. Same tokenizer, window and decoder/joint contract
    /// as v3; int8-linear encoder (~595 MB). Loaded through `AsrModelVersion.ultra`.
    case parakeetUltra = "FluidInference/parakeet-ultra-coreml"
    /// Phonon-2: Fermion Research's quantization-aware re-training of
    /// parakeet-tdt-0.6b-v3 (English). Same tokenizer, window and decoder/joint
    /// contract as v3; the default encoder keeps the checkpoint's exact
    /// five-value weights as a sparsity mask plus fp16 palettes (321 MB,
    /// iOS 18+). Loaded through `AsrModelVersion.phonon2`.
    case phonon2 = "FluidInference/phonon-2-coreml"
    /// Phonon-2.5 multilingual. The encoder uses the sparse five-value layout with
    /// silu/sigmoid in exact exp form, so it runs on the Neural Engine with transcripts
    /// identical to the GPU build. Conversion: FluidInference/mobius#113 plus `--exact-sigmoid`.
    case phonon25 = "ferdinandl007/phonon-2.5-ane-coreml"
    /// Underdog Bark 3.0 (Conway Research): post-training of parakeet-tdt-0.6b-v3
    /// (via moondream/parakeet-ultra), English, verbatim. Same tokenizer, window and
    /// decoder/joint contract as v3; the encoder keeps the checkpoint's exact
    /// five-value weights as a sparsity mask plus palettes per 8 rows (399 MB,
    /// iOS 18+). One repo with a folder per Bark model. Loaded through `AsrModelVersion.bark3`.
    case bark3 = "FluidInference/bark-3.0-coreml/bark-3.0"
    /// Underdog Bark 3.0 Clean: Bark 3.0 Plus trained to drop fillers, false starts
    /// and repeated words. Same contract and encoder encoding as `.bark3` (410 MB).
    /// Loaded through `AsrModelVersion.bark3Clean`.
    case bark3Clean = "FluidInference/bark-3.0-coreml/bark-3.0-clean"
    case parakeetV2 = "FluidInference/parakeet-tdt-0.6b-v2-coreml"
    case parakeetCtc110m = "FluidInference/parakeet-ctc-110m-coreml"
    case parakeetCtc06b = "FluidInference/parakeet-ctc-0.6b-coreml"
    // Japanese hybrid TDT: INT8 CTC-trained preprocessor+encoder paired with a
    // TDT decoder+joint. CTC-only inference for Japanese was removed in
    // 846924a1d; only the preprocessor+encoder files from this repo are reused.
    case parakeetJa = "FluidInference/parakeet-0.6b-ja-coreml"
    case parakeetTdtCtc110m = "FluidInference/parakeet-tdt-ctc-110m-coreml"

    /// Repository slug (without owner)
    public var name: String {
        switch self {
        case .vad:
            return "silero-vad-coreml"
        case .parakeetV3:
            return "parakeet-tdt-0.6b-v3-coreml"
        case .parakeetRedux:
            return "parakeet-redux-coreml"
        case .parakeetUltra:
            return "parakeet-ultra-coreml"
        case .phonon2:
            return "phonon-2-coreml"
        case .phonon25:
            return "phonon-2.5-coreml"
        case .bark3, .bark3Clean:
            return "bark-3.0-coreml"
        case .parakeetV2:
            return "parakeet-tdt-0.6b-v2-coreml"
        case .parakeetCtc110m:
            return "parakeet-ctc-110m-coreml"
        case .parakeetCtc06b:
            return "parakeet-ctc-0.6b-coreml"
        case .parakeetJa:
            return "parakeet-0.6b-ja-coreml"
        case .parakeetTdtCtc110m:
            return "parakeet-tdt-ctc-110m-coreml"
        }
    }

    /// Fully qualified HuggingFace repo path (owner/name)
    public var remotePath: String {
        switch self {
        case .parakeetCtc110m:
            return "FluidInference/parakeet-ctc-110m-coreml"
        case .parakeetCtc06b:
            return "FluidInference/parakeet-ctc-0.6b-coreml"
        case .parakeetTdtCtc110m:
            return "FluidInference/parakeet-tdt-ctc-110m-coreml"
        case .bark3, .bark3Clean:
            return "FluidInference/bark-3.0-coreml"
        case .phonon25:
            return rawValue
        default:
            return "FluidInference/\(name)"
        }
    }

    /// Immutable Hugging Face revision used for downloads.
    ///
    /// Most repositories retain the historical `main` behavior. Repositories
    /// with reviewed supply-chain metadata can opt into a pinned commit so a
    /// mutable Hub branch cannot silently change the files loaded by a released
    /// FluidAudio version.
    public var revision: String {
        switch self {
        case .phonon25:
            return "a3de99843d5a0c69ea83ba83aa2ff60f28783da8"
        default:
            return "main"
        }
    }

    /// Subdirectory within repo (for repos with multiple model variants)
    public var subPath: String? {
        switch self {
        case .bark3:
            return "bark-3.0"
        case .bark3Clean:
            return "bark-3.0-clean"
        default:
            return nil
        }
    }

    /// Whether a repo-root download (no `subPath`) also sweeps in every loose
    /// `.json`/`.txt` file at the repository root, beyond the required-model
    /// patterns. Most root-level repos rely on this allowance for tokenizer
    /// and config files their required set does not name. Download-policy
    /// detail consumed only by `ModelHub.download`; not public API.
    ///
    /// The kokoro root opts out. Its required set (`ModelNames.G2P.requiredModels`,
    /// returned for every variant) already names `g2p_vocab.json`, and the
    /// root also carries ~40 MB of per-language lexicon caches
    /// (`us_`/`es_`/`fr_lexicon_cache.json`, `us_`/`gb_gold.json`,
    /// `us_`/`gb_silver.json`) that the sweep pulled for every caller — most
    /// of it never read by an English-only setup (#1044). Each language
    /// frontend fetches its own lexicon on demand via
    /// `KokoroAneResourceDownloader.ensureLexiconCache` /
    /// `ensureEnglishLexicon` instead, so a bare `ModelHub.download(.kokoro)`
    /// no longer leaves `us_lexicon_cache.json` in the cache.
    ///
    /// Supertonic-3 opts out too (#1191): its repo root has both `Config.json`
    /// and `config.json`, which collide on a case-insensitive volume (macOS,
    /// the iOS Simulator) and fail the download. The two root files it reads,
    /// `tts.json` and `unicode_indexer.json`, are in its required files.
    var sweepsRootMetadata: Bool {
        switch self {
        default:
            return true
        }
    }

    /// Local folder name used for caching
    public var folderName: String {
        switch self {
        case .parakeetCtc110m:
            return "parakeet-ctc-110m-coreml"
        case .parakeetCtc06b:
            return "parakeet-ctc-0.6b-coreml"
        case .parakeetJa:
            return "parakeet-ja"
        case .parakeetTdtCtc110m:
            return "parakeet-tdt-ctc-110m"
        // Single path component: AsrModels resolves `<parent>/<folderName>` from the cache directory.
        case .bark3:
            return "bark-3.0"
        case .bark3Clean:
            return "bark-3.0-clean"
        default:
            return name.replacingOccurrences(of: "-coreml", with: "")
        }
    }
}

/// Encoder precision for the v3 Parakeet TDT 0.6B encoder.
public enum ParakeetEncoderPrecision: String, Sendable, CaseIterable {
    case int8
    /// Opt-in int8 per-channel linear re-quantization of the v3 encoder
    /// (`Encoder_v2.mlmodelc`, 568M vs 425M). Avoids token corruption the
    /// original 6-bit-LUT palettized `Encoder.mlmodelc` exhibits under
    /// specific right-context (issue #760). `.int8` remains the default and
    /// keeps loading the original file; select this explicitly to use the
    /// rebuild.
    case int8V2 = "int8-v2"
    case int4

    public var encoderFileName: String {
        switch self {
        case .int8:
            return ModelNames.ASR.encoderFile
        case .int8V2:
            return ModelNames.ASR.encoderV2File
        case .int4:
            return ModelNames.ASR.encoderInt4File
        }
    }
}

/// Centralized model names for all FluidAudio components
public enum ModelNames {

    /// ASR model names
    public enum ASR {
        public static let preprocessor = "Preprocessor"
        public static let encoder = "Encoder"
        public static let decoder = "Decoder"
        public static let joint = "JointDecision"
        public static let ctcHead = "CtcHead"

        // Shared vocabulary file across all model versions
        public static let vocabularyFile = "parakeet_vocab.json"

        public static let preprocessorFile = preprocessor + ".mlmodelc"
        public static let encoderFile = encoder + ".mlmodelc"
        public static let decoderFile = decoder + ".mlmodelc"
        public static let jointFile = joint + ".mlmodelc"
        /// Joint decoder variant for v3 that exposes top-K outputs
        /// (`top_k_ids`, `top_k_logits`) used for language-aware script filtering.
        public static let jointV3File = "JointDecisionv3.mlmodelc"
        /// v3 encoder re-quantized as int8 per-channel linear (issue #760).
        /// Published alongside the immutable original `Encoder.mlmodelc`;
        /// HF repo files are never mutated in place, fixes ship as new names.
        public static let encoderV2File = "Encoder_v2.mlmodelc"
        public static let encoderInt4File = "EncoderInt4.mlmodelc"
        public static let ctcHeadFile = ctcHead + ".mlmodelc"

        /// Required models for v2 / legacy split-frontend loaders.
        /// v3 uses `requiredModelsV3(precision:)` (with `jointV3File`).
        public static let requiredModels: Set<String> = [
            preprocessorFile,
            encoderFile,
            decoderFile,
            jointFile,
        ]

        public static func requiredModelsV3(
            precision: ParakeetEncoderPrecision = .int8
        ) -> Set<String> {
            [
                preprocessorFile,
                precision.encoderFileName,
                decoderFile,
                jointV3File,
            ]
        }

        /// Required models for fused frontend (110m hybrid: preprocessor contains encoder)
        public static let requiredModelsFused: Set<String> = [
            preprocessorFile,
            decoderFile,
            jointFile,
        ]

        /// Get vocabulary filename for specific model version
        public static func vocabulary(for repo: Repo) -> String {
            // All Parakeet models use the same vocabulary file (format varies: dict for v2/v3, array for 110m)
            return vocabularyFile
        }
    }

    /// CTC model names
    public enum CTC {
        public static let melSpectrogram = "MelSpectrogram"
        public static let audioEncoder = "AudioEncoder"

        public static let melSpectrogramPath = melSpectrogram + ".mlmodelc"
        public static let audioEncoderPath = audioEncoder + ".mlmodelc"

        // Vocabulary JSON path (shared by Python/Nemo and CoreML exports).
        public static let vocabularyPath = "vocab.json"

        public static let requiredModels: Set<String> = [
            melSpectrogramPath,
            audioEncoderPath,
        ]

        /// `requiredModels` plus `vocab.json`: what a CTC cache needs to load.
        /// `ModelHub` and `CtcModels.modelsExist` judge the cache by the same
        /// set, so a missing vocabulary triggers the download that fetches it
        /// (issue #1147).
        public static let requiredFiles: Set<String> = requiredModels.union([vocabularyPath])
    }

    /// TDT ja (Japanese) model names.
    ///
    /// Hybrid layout: the CTC-trained preprocessor + encoder from the
    /// `parakeetJa` repo are reused as the acoustic frontend, paired with a TDT
    /// decoder + joint (filenames `Decoderv2.mlmodelc` / `Jointerv2.mlmodelc`
    /// from the same repo). CTC-only inference for Japanese was removed in
    /// 846924a1d.
    public enum TDTJa {
        public static let preprocessor = "Preprocessor"
        public static let encoder = "Encoder"
        public static let decoder = "Decoderv2"
        public static let joint = "Jointerv2"

        public static let preprocessorFile = preprocessor + ".mlmodelc"
        public static let encoderFile = encoder + ".mlmodelc"
        public static let decoderFile = decoder + ".mlmodelc"
        public static let jointFile = joint + ".mlmodelc"

        public static let vocabularyFile = "vocab.json"

        public static let requiredModels: Set<String> = [
            preprocessorFile,
            encoderFile,
            decoderFile,
            jointFile,
        ]
    }

    /// VAD model names
    public enum VAD {
        public static let sileroVad = "silero-vad-unified-256ms-v6.2.1"

        public static let sileroVadFile = sileroVad + ".mlmodelc"

        public static let requiredModels: Set<String> = [
            sileroVadFile
        ]
    }

    static func getRequiredModelNames(for repo: Repo, variant: String?) -> Set<String> {
        switch repo {
        case .vad:
            return ModelNames.VAD.requiredModels
        case .parakeetV3:
            let precision = ParakeetEncoderPrecision(rawValue: variant ?? "") ?? .int8
            return ModelNames.ASR.requiredModelsV3(precision: precision)
        case .parakeetRedux, .parakeetUltra, .phonon2, .phonon25, .bark3, .bark3Clean:
            // Single encoder build; no precision variants.
            return ModelNames.ASR.requiredModelsV3()
        case .parakeetV2:
            return ModelNames.ASR.requiredModels
        case .parakeetTdtCtc110m:
            return ModelNames.ASR.requiredModelsFused
        case .parakeetCtc110m, .parakeetCtc06b:
            return ModelNames.CTC.requiredFiles
        case .parakeetJa:
            return ModelNames.TDTJa.requiredModels
        }
    }
}
