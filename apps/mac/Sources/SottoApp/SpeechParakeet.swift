import AVFoundation
import FluidAudio
import Foundation
import SottoKit

/// Parakeet TDT 0.6B v3 on this Mac, through the vendored FluidAudio (`Vendor/FluidAudio`): the model's
/// files, downloading and deleting them, and holding the model in memory while it's in use.
///
/// Files live in `~/Library/Application Support/Sotto/Models` (`parakeet-tdt-0.6b-v3`, `silero-vad`),
/// never in the app bundle. An interrupted download leaves `.partial` files that the next one resumes by
/// byte range. The model loads on first use (or at launch, when Settings asks to keep it warm) and is
/// unloaded after `SpeechModelResidency.idleUnload` without an utterance.
actor ParakeetModel {
    enum Failure: Error {
        /// Core ML couldn't load the downloaded files.
        case load(String)
    }

    /// Parakeet's Core ML models need Apple silicon.
    nonisolated static var supported: Bool { SystemInfo.isAppleSilicon }

    /// `…/Sotto/Models`.
    nonisolated let root: URL
    /// The ASR models: `…/Sotto/Models/parakeet-tdt-0.6b-v3`.
    nonisolated var asrDirectory: URL { root.appendingPathComponent(Repo.parakeetV3.folderName, isDirectory: true) }
    /// `VadManager(modelDirectory:)` keeps its model under `<modelDirectory>/Models/silero-vad`, so it is given
    /// the parent of `root`.
    private nonisolated var vadBase: URL { root.deletingLastPathComponent() }

    private var asr: AsrManager?
    private var vad: VadManager?
    private var loading: Task<(AsrManager, VadManager?), Error>?
    private var idle: Task<Void, Never>?
    /// Told on the main actor when the model loads into memory (true) or is unloaded (false).
    private let residency: @Sendable (Bool) -> Void

    init(root: URL, residency: @escaping @Sendable (Bool) -> Void) {
        self.root = root
        self.residency = residency
    }

    static func defaultRoot() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return SpeechModelFiles.root(applicationSupport: support)
    }

    // MARK: Files

    /// Every ASR file is on disk and complete. The 1 MB VAD model isn't required: if it's missing it is
    /// fetched at load, and without it every recording counts as speech.
    nonisolated var isDownloaded: Bool { AsrModels.modelsExist(at: asrDirectory, version: .v3, encoderPrecision: .int8) }

    nonisolated func diskBytes() -> Int64 { SpeechModelFiles.diskBytes(at: root) }

    /// The state Settings shows, read from disk.
    nonisolated func stateOnDisk() -> SpeechModelState {
        isDownloaded ? .ready(diskBytes: diskBytes()) : .notDownloaded
    }

    /// Downloads the VAD and ASR models (int8 encoder, about 484 MB). Cancel the calling task to stop;
    /// partial files stay and the next call resumes them. `progress` gets the share of bytes on disk,
    /// polled twice a second (FluidAudio reports each model file's download as its own 0...1, which
    /// would make the bar jump back four times).
    nonisolated func download(progress: @escaping @Sendable (Double) -> Void) async throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let root = self.root
        let poll = Task.detached(priority: .utility) {
            while !Task.isCancelled {
                let bytes = SpeechModelFiles.diskBytes(at: root)
                progress(min(0.99, Double(bytes) / Double(TranscriptionEngineStatus.downloadBytes)))
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        defer { poll.cancel() }
        _ = try await VadManager(config: .default, modelDirectory: vadBase)
        try await AsrModels.download(to: asrDirectory, version: .v3, encoderPrecision: .int8)
    }

    /// Unloads the model and removes every file, partial downloads included.
    func delete() throws {
        unload()
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
    }

    // MARK: Memory

    /// Loads the model if it isn't loaded, and holds it until `utteranceEnded` starts the idle clock again.
    /// The first load compiles the encoder for the Neural Engine (seconds); later ones hit Core ML's cache.
    func load() async throws {
        idle?.cancel()
        idle = nil
        if asr != nil { return }
        let task: Task<(AsrManager, VadManager?), Error>
        if let loading {
            task = loading
        } else {
            let asrDirectory = self.asrDirectory
            let vadBase = self.vadBase
            task = Task {
                let models = try await AsrModels.load(from: asrDirectory, version: .v3, encoderPrecision: .int8)
                let manager = AsrManager(config: .default)
                try await manager.loadModels(models)
                // Without VAD a silent recording is decoded anyway, so a failure here doesn't stop dictation.
                let vad = try? await VadManager(config: .default, modelDirectory: vadBase)
                return (manager, vad)
            }
            loading = task
        }
        do {
            let (manager, vad) = try await task.value
            loading = nil
            if asr == nil {
                asr = manager
                self.vad = vad
                residency(true)
            }
        } catch {
            loading = nil
            throw Failure.load(error.localizedDescription)
        }
    }

    /// Starts the idle clock: unloaded after `SpeechModelResidency.idleUnload` unless another utterance
    /// loads it first.
    func utteranceEnded() {
        idle?.cancel()
        idle = Task { [weak self] in
            try? await Task.sleep(for: SpeechModelResidency.idleUnload)
            guard !Task.isCancelled else { return }
            await self?.unload()
        }
    }

    func unload() {
        idle?.cancel()
        idle = nil
        loading?.cancel()
        loading = nil
        guard let asr else { return }
        self.asr = nil
        vad = nil
        Task { await asr.cleanup() }
        residency(false)
    }

    // MARK: Recognition

    /// Text for 16 kHz mono samples. `reuse` is the utterance's: repeated calls on its growing recording
    /// skip windows already decoded.
    func transcribe(_ samples: [Float], reuse: BatchWindowReuseContext) async throws -> String {
        guard let asr else { throw Failure.load("Parakeet isn't loaded") }
        var state = TdtDecoderState.make(decoderLayers: await asr.decoderLayerCount)
        return try await asr.transcribe(samples, decoderState: &state, reuse: reuse).text
    }

    /// Whether Silero VAD finds any speech in the samples. True when VAD isn't available.
    func containsSpeech(_ samples: [Float]) async throws -> Bool {
        guard let vad else { return true }
        let segments = try await vad.segmentSpeech(samples)
        return !segments.isEmpty
    }
}

/// One utterance's view of the model, for `RedecodingTranscriber`: every call shares the utterance's
/// window-reuse context.
private struct ParakeetUtterance: BatchSpeechRecognizer {
    let model: ParakeetModel
    let reuse = BatchWindowReuseContext()

    func transcribe(_ samples: [Float]) async throws -> String { try await model.transcribe(samples, reuse: reuse) }
    func containsSpeech(_ samples: [Float]) async throws -> Bool { try await model.containsSpeech(samples) }
}

/// Parakeet for one utterance: microphone buffers resampled to 16 kHz mono, live words from re-decoding the
/// growing recording (`RedecodingTranscriber`), and a last pass when the user lets go.
final class ParakeetRecognizer: Recognizer, @unchecked Sendable {
    // @unchecked: `converter` is guarded by `lock`; `consume` runs on the audio thread, the rest on tasks.
    private let lock = NSLock()
    private var converter: BufferConverter?
    private let model: ParakeetModel
    private let transcriber: RedecodingTranscriber

    init(model: ParakeetModel) {
        self.model = model
        transcriber = RedecodingTranscriber(recognizer: ParakeetUtterance(model: model))
        // Ready before the microphone starts, so audio that arrives while the model loads is kept.
        converter = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(RedecodingTranscriber.Schedule.standard.sampleRate),
                                  channels: 1, interleaved: false).map { BufferConverter(to: $0) }
    }

    func start(onPartial: @escaping @Sendable (Transcript) async -> Void) async throws {
        guard lock.withLock({ converter != nil }) else { throw SpeechFailure.unavailable }
        try await model.load()
        try await transcriber.start(onPartial: onPartial)
    }

    func consume(_ buffer: AVAudioPCMBuffer) {
        lock.withLock {
            guard let out = converter?.convert(buffer), let data = out.floatChannelData?[0] else { return }
            transcriber.append(Array(UnsafeBufferPointer(start: data, count: Int(out.frameLength))))
        }
    }

    func finish() async throws -> String {
        lock.withLock { converter = nil }
        defer { Task { [model] in await model.utteranceEnded() } }
        // Released before the model finished loading: wait for it, the held audio is still worth decoding.
        try await model.load()
        return try await transcriber.finish()
    }

    func cancel() async {
        lock.withLock { converter = nil }
        await transcriber.cancel()
        await model.utteranceEnded()
    }
}
