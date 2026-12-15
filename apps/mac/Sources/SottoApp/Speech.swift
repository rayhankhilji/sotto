import AVFoundation
import Foundation
import Speech
import SottoKit

/// A recogniser for one utterance: fed microphone buffers, reports live words, returns the final text.
protocol Recognizer: AudioSink {
    /// Called on the main actor with (settled words, volatile tail).
    func begin(onPartial: @escaping @MainActor @Sendable (String, String) -> Void) async throws
    func finish() async throws -> String
    func cancel() async
}

enum SpeechFailure: Error {
    case unsupportedLocale
    case unavailable
}

/// Apple's on-device recogniser (SpeechAnalyzer + SpeechTranscriber, macOS 26). Audio never leaves the Mac.
final class AppleRecognizer: Recognizer, @unchecked Sendable {
    // @unchecked: `state` is guarded by `lock`; `consume` runs on the audio thread, the rest on tasks.
    private struct State {
        var input: AsyncStream<AnalyzerInput>.Continuation?
        var converter: BufferConverter?
        var analyzer: SpeechAnalyzer?
        var results: Task<String, Error>?
    }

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

    func begin(onPartial: @escaping @MainActor @Sendable (String, String) -> Void) async throws {
        guard SpeechTranscriber.isAvailable else { throw SpeechFailure.unavailable }
        guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else { throw SpeechFailure.unsupportedLocale }
        let transcriber = SpeechTranscriber(locale: supported, transcriptionOptions: [],
                                            reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw SpeechFailure.unavailable
        }
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        let results = Task<String, Error> {
            var settled = ""
            for try await result in transcriber.results {
                let text = String(result.text.characters)
                if result.isFinal {
                    settled += text
                    await onPartial(settled, "")
                } else {
                    await onPartial(settled, text)
                }
            }
            return settled
        }
        lock.withLock {
            state = State(input: continuation, converter: BufferConverter(to: format), analyzer: analyzer, results: results)
        }
        try await analyzer.start(inputSequence: stream)
    }

    func consume(_ buffer: AVAudioPCMBuffer) {
        let (input, converter) = lock.withLock { (state.input, state.converter) }
        guard let input, let converted = converter?.convert(buffer) else { return }
        input.yield(AnalyzerInput(buffer: converted))
    }

    func finish() async throws -> String {
        let s = lock.withLock { () -> State in
            let s = state
            state = State()
            return s
        }
        s.input?.finish()
        try await s.analyzer?.finalizeAndFinishThroughEndOfInput()
        return try await s.results?.value.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    func cancel() async {
        let s = lock.withLock { () -> State in
            let s = state
            state = State()
            return s
        }
        s.input?.finish()
        await s.analyzer?.cancelAndFinishNow()
        s.results?.cancel()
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
    }

    func begin(onPartial: @escaping @MainActor @Sendable (String, String) -> Void) async throws {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(Self.sampleRate), channels: 1,
                                         interleaved: false) else { throw SpeechFailure.unavailable }
        lock.withLock {
            samples = []
            converter = BufferConverter(to: format)
        }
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
