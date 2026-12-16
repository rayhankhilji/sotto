import Foundation

/// Live words while the user speaks: `confirmed` no longer changes, `volatile` is the recogniser's current
/// guess at the rest and is replaced by each update.
public struct Transcript: Sendable, Equatable {
    public var confirmed: String
    public var volatile: String

    public init(confirmed: String = "", volatile: String = "") {
        self.confirmed = confirmed
        self.volatile = volatile
    }

    /// Both parts as one line.
    public var text: String {
        [confirmed, volatile].filter { !$0.isEmpty }.joined(separator: " ")
    }
}

/// One utterance's speech to text, whatever engine runs it. The app feeds it microphone audio (the
/// audio side is platform code and lives with the app), it reports live words through `onPartial`, and
/// `finish` returns the final text once the user lets go.
public protocol Transcriber: AnyObject, Sendable {
    /// Gets the engine ready. Audio that arrives before this returns is kept, so first words aren't lost.
    func start(onPartial: @escaping @Sendable (Transcript) async -> Void) async throws
    /// No more audio: the final text, trimmed. Empty when nothing was said.
    func finish() async throws -> String
    /// Throws the utterance away.
    func cancel() async
}

/// A recogniser that transcribes a whole recording at once (Parakeet through FluidAudio). The app binds
/// one per utterance so it can reuse work across repeated calls on the same growing recording.
public protocol BatchSpeechRecognizer: Sendable {
    /// Text for 16 kHz mono samples.
    func transcribe(_ samples: [Float]) async throws -> String
    /// Whether the samples hold any speech at all (voice activity detection), so room noise yields
    /// "nothing heard" rather than invented words.
    func containsSpeech(_ samples: [Float]) async throws -> Bool
}
