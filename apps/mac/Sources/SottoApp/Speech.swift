import AVFoundation
import Foundation
import Speech
import SottoKit

/// A recogniser for one utterance: SottoKit's `Transcriber` (live words, final text), fed microphone buffers.
/// Three engines: Parakeet (`SpeechParakeet.swift`), Apple's SpeechAnalyzer and a provider through the daemon.
protocol Recognizer: Transcriber, AudioSink {}

enum SpeechFailure: Error {
    case unsupportedLocale
    case unavailable
}

/// Apple's on-device recogniser (SpeechAnalyzer + SpeechTranscriber, macOS 26). Audio never leaves the Mac.
///
/// The microphone starts before the analyzer is ready (locale lookup, model check, format negotiation all
/// await), so buffers that arrive early are held and fed in once it is, and the first words aren't lost.
final class AppleRecognizer: Recognizer, @unchecked Sendable {
    // @unchecked: `state` is guarded by `lock`; `consume` runs on the audio thread, the rest on tasks.
    private struct State {
        /// False once finished or cancelled: later buffers are dropped and a late setup is torn down.
        var accepting = true
        var pending: [AVAudioPCMBuffer] = []
        var setup: Task<Void, Error>?
        var input: AsyncStream<AnalyzerInput>.Continuation?
        var converter: BufferConverter?
        var analyzer: SpeechAnalyzer?
        var results: Task<String, Error>?
    }

    /// Early buffers held while the analyzer sets up: 500 taps of 1024 frames is about 10 s at 48 kHz.
    private static let maxPending = 500

    private let lock = NSLock()
    private var state = State()
    private let locale: Locale

    init(locale: Locale = .current) { self.locale = locale }

    /// Downloads the model for the user's language if needed. Call early (launch, onboarding) so the first
    /// utterance doesn't wait.
    static func prepare(locale: Locale = .current) async throws {
        guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else { throw SpeechFailure.unsupportedLocale }
        let transcriber = SpeechTranscriber(locale: supported, transcriptionOptions: [], reportingOptions: [], attributeOptions: [])
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
    }

    func start(onPartial: @escaping @Sendable (Transcript) async -> Void) async throws {
        let setup = lock.withLock { () -> Task<Void, Error>? in
            guard state.accepting, state.setup == nil else { return nil }
            let task = Task { try await self.setUp(onPartial: onPartial) }
            state.setup = task
            return task
        }
        try await setup?.value
    }

    private func setUp(onPartial: @escaping @Sendable (Transcript) async -> Void) async throws {
        guard SpeechTranscriber.isAvailable else { throw SpeechFailure.unavailable }
        guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else { throw SpeechFailure.unsupportedLocale }
        let transcriber = SpeechTranscriber(locale: supported, transcriptionOptions: [],
                                            reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw SpeechFailure.unavailable
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        let results = Task<String, Error> {
            var settled = ""
            for try await result in transcriber.results {
                let text = String(result.text.characters)
                if result.isFinal {
                    settled += text
                    await onPartial(Transcript(confirmed: settled.trimmingCharacters(in: .whitespaces)))
                } else {
                    await onPartial(Transcript(confirmed: settled.trimmingCharacters(in: .whitespaces),
                                               volatile: text.trimmingCharacters(in: .whitespaces)))
                }
            }
            return settled
        }
        let converter = BufferConverter(to: format)
        let live = lock.withLock { () -> Bool in
            guard state.accepting else { return false }
            for buffer in state.pending {
                if let converted = converter.convert(buffer) { continuation.yield(AnalyzerInput(buffer: converted)) }
            }
            state.pending = []
            state.input = continuation
            state.converter = converter
            state.analyzer = analyzer
            state.results = results
            return true
        }
        guard live else {
            // Cancelled while setting up: nothing was handed over, so tear down here.
            continuation.finish()
            results.cancel()
            throw CancellationError()
        }
        try await analyzer.start(inputSequence: stream)
    }

    func consume(_ buffer: AVAudioPCMBuffer) {
        lock.withLock {
            guard state.accepting else { return }
            guard let input = state.input, let converter = state.converter else {
                if state.pending.count < Self.maxPending { state.pending.append(buffer) }
                return
            }
            if let converted = converter.convert(buffer) { input.yield(AnalyzerInput(buffer: converted)) }
        }
    }

    func finish() async throws -> String {
        // Let a setup still in flight finish: it feeds in the held audio.
        let setup = lock.withLock { state.setup }
        try await setup?.value
        let s = take()
        s.input?.finish()
        try await s.analyzer?.finalizeAndFinishThroughEndOfInput()
        return try await s.results?.value.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    func cancel() async {
        let s = take()
        s.setup?.cancel()
        s.input?.finish()
        await s.analyzer?.cancelAndFinishNow()
        s.results?.cancel()
    }

    /// Hands the live analyzer to the caller and stops accepting audio.
    private func take() -> State {
        lock.withLock {
            let s = state
            state = State(accepting: false)
            return s
        }
    }
}

/// Provider speech to text (Groq or OpenAI through the daemon's `transcribe.run`). Records 16 kHz mono and
/// sends one WAV when the user lets go. No live words.
final class ProviderRecognizer: Recognizer, @unchecked Sendable {
    // @unchecked: `samples` and `converter` are guarded by `lock`.
    private let lock = NSLock()
    private var samples: [Float] = []
    private var converter: BufferConverter?
    private let provider: ProviderKind
    private let daemon: DaemonClient

    static let sampleRate = 16_000

    init(provider: ProviderKind, daemon: DaemonClient) {
        self.provider = provider
        self.daemon = daemon
        // Ready before the microphone starts (start runs a beat later), so no early audio is dropped.
        converter = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(Self.sampleRate), channels: 1,
                                  interleaved: false).map { BufferConverter(to: $0) }
    }

    func start(onPartial: @escaping @Sendable (Transcript) async -> Void) async throws {
        guard lock.withLock({ converter != nil }) else { throw SpeechFailure.unavailable }
    }

    func consume(_ buffer: AVAudioPCMBuffer) {
        lock.withLock {
            guard let out = converter?.convert(buffer), let data = out.floatChannelData?[0] else { return }
            samples.append(contentsOf: UnsafeBufferPointer(start: data, count: Int(out.frameLength)))
        }
    }

    func finish() async throws -> String {
        let audio = lock.withLock { () -> [Float] in
            let a = samples
            samples = []
            converter = nil
            return a
        }
        guard !AudioMath.isSilent(audio, sampleRate: Double(Self.sampleRate)) else { return "" }
        let wav = AudioMath.wav(audio, sampleRate: Self.sampleRate)
        let result = try await daemon.transcribe(RPC.TranscribeRun.Params(audioBase64: wav.base64EncodedString(), mimeType: "audio/wav",
                                                                           provider: provider))
        return result.text
    }

    func cancel() async {
        lock.withLock {
            samples = []
            converter = nil
        }
    }
}
