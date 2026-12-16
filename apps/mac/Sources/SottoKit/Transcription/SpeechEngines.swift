import Foundation

/// The engine that transcribes this utterance, after resolving the user's choice against what's installed.
public enum ActiveSpeechEngine: Sendable, Equatable {
    /// Parakeet TDT 0.6B v3 through FluidAudio, on the Neural Engine.
    case parakeet
    /// Apple's SpeechAnalyzer, on device.
    case apple
    /// A provider's speech to text through the daemon.
    case provider(ProviderKind)

    /// - Parameters:
    ///   - choice: Settings › Dictation.
    ///   - model: the Parakeet model on this Mac.
    ///   - parakeetSupported: Parakeet's Core ML models need Apple silicon.
    /// Parakeet is used only once its model is on disk; until then, and if it failed, Apple's recogniser
    /// takes over so dictation always works.
    public static func resolve(_ choice: SpeechEngine, model: SpeechModelState, parakeetSupported: Bool) -> ActiveSpeechEngine {
        switch choice {
        case .automatic, .parakeet:
            return parakeetSupported && model.isReady ? .parakeet : .apple
        case .apple:
            return .apple
        case .provider(let kind):
            return .provider(kind)
        }
    }
}

/// Where the Parakeet model stands on this Mac.
public enum SpeechModelState: Sendable, Equatable {
    case notDownloaded
    /// `fraction` in 0...1.
    case downloading(fraction: Double)
    /// On disk (bytes used), whether or not it is loaded into memory right now.
    case ready(diskBytes: Int64)
    case failed(SpeechModelFailure)

    public var isReady: Bool {
        if case .ready = self { return true }
        return false
    }
}

public enum SpeechModelFailure: Sendable, Equatable {
    /// The download stopped (network, disk space, Hugging Face). Partial files stay so a retry resumes.
    case download(String)
    /// The files are there but Core ML couldn't load them.
    case load(String)
}

/// The Settings › Dictation row: which engine, the model's state, and what the row offers. The app keeps
/// it current; the view renders it and calls the matching action.
public struct TranscriptionEngineStatus: Sendable, Equatable {
    public enum Action: Sendable, Equatable { case download, cancelDownload, delete }

    public var choice: SpeechEngine
    public var model: SpeechModelState
    public var parakeetSupported: Bool
    /// Loaded into memory right now (it unloads after `SpeechModelResidency.idleUnload`).
    public var loaded: Bool

    public init(choice: SpeechEngine, model: SpeechModelState, parakeetSupported: Bool, loaded: Bool = false) {
        self.choice = choice
        self.model = model
        self.parakeetSupported = parakeetSupported
        self.loaded = loaded
    }

    public static let modelName = "Parakeet TDT 0.6B v3"
    /// Preprocessor, int8 encoder, decoder, joint and vocabulary (483.1 MB) plus Silero VAD (1.1 MB), from the
    /// Hugging Face tree of `FluidInference/parakeet-tdt-0.6b-v3-coreml` and `FluidInference/silero-vad-coreml`.
    public static let downloadBytes: Int64 = 484_169_070

    public var active: ActiveSpeechEngine { .resolve(choice, model: model, parakeetSupported: parakeetSupported) }

    /// One line under the row's title.
    public var detail: String {
        guard parakeetSupported else { return "Parakeet needs Apple silicon, so Sotto uses Apple's on-device speech." }
        switch model {
        case .notDownloaded:
            return "Runs on this Mac. \(ByteSize.format(Self.downloadBytes)) download. Until then Sotto uses Apple's speech."
        case .downloading(let fraction):
            return "Downloading, \(Int((fraction * 100).rounded(.down)))% of \(ByteSize.format(Self.downloadBytes))"
        case .ready(let bytes):
            return loaded ? "Ready, \(ByteSize.format(bytes)) on disk, loaded" : "Ready, \(ByteSize.format(bytes)) on disk"
        case .failed(.download):
            return "The download stopped. Check your connection and try again; it picks up where it left off."
        case .failed(.load):
            return "The model didn't load. Delete it and download it again."
        }
    }

    /// The row's buttons, primary first.
    public var actions: [Action] {
        guard parakeetSupported else { return [] }
        switch model {
        case .notDownloaded, .failed(.download): return [.download]
        case .downloading: return [.cancelDownload]
        case .ready, .failed(.load): return [.delete]
        }
    }
}

/// When the Parakeet model is held in memory.
public enum SpeechModelResidency {
    /// Unloaded after this long without an utterance, to give the memory back.
    public static let idleUnload: Duration = .seconds(600)

    /// Load at launch only when it is on disk, the user wants it warm, and it would be the engine used.
    public static func prewarmAtLaunch(model: SpeechModelState, setting: Bool, choice: SpeechEngine, parakeetSupported: Bool) -> Bool {
        setting && ActiveSpeechEngine.resolve(choice, model: model, parakeetSupported: parakeetSupported) == .parakeet
    }
}

/// Where downloaded speech models live: `~/Library/Application Support/Sotto/Models`, never the app bundle.
public enum SpeechModelFiles {
    public static func root(applicationSupport: URL) -> URL {
        applicationSupport.appendingPathComponent("Sotto", isDirectory: true).appendingPathComponent("Models", isDirectory: true)
    }

    /// Bytes used by every regular file under `url`, partial downloads included. 0 if it doesn't exist.
    public static func diskBytes(at url: URL, fileManager: FileManager = .default) -> Int64 {
        guard let items = fileManager.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let item as URL in items {
            guard let values = try? item.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true else { continue }
            total += Int64(values.fileSize ?? 0)
        }
        return total
    }
}

/// Sizes as Finder shows them (decimal units).
public enum ByteSize {
    public static func format(_ bytes: Int64) -> String {
        let b = Double(bytes)
        switch b {
        case ..<1_000: return "\(bytes) bytes"
        case ..<1_000_000: return "\(Int((b / 1_000).rounded())) KB"
        case ..<1_000_000_000: return "\(Int((b / 1_000_000).rounded())) MB"
        default: return String(format: "%.1f GB", b / 1_000_000_000)
        }
    }
}

extension SottoError {
    public static let speechModelFailed = SottoError(
        "Parakeet didn't load",
        "Sotto will use Apple's speech until it's fixed. Hold the key and say it again; if this keeps happening, delete and download the model in Settings.",
        actions: [.openSettings])
}
