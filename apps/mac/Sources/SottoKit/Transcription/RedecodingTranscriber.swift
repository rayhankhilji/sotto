import Foundation

/// Live words from a batch recogniser. While the user speaks it re-transcribes the whole recording every
/// half second or so and confirms words two guesses agree on; when they let go it transcribes once more,
/// or reuses the last guess if no audio came in since.
///
/// FluidAudio's own streaming mode waits for 13 s of audio before its first words, longer than most
/// dictation, while one Parakeet pass over a 15 s window costs a few tens of milliseconds on the Neural
/// Engine. The app binds the recogniser to a per-utterance reuse context, so on long recordings each
/// guess only decodes the windows that changed.
public final class RedecodingTranscriber: Transcriber, @unchecked Sendable {
    // @unchecked: `state` is guarded by `lock`. `append` runs on the audio thread, the rest on tasks.

    /// When to guess again.
    public struct Schedule: Sendable, Equatable {
        public var sampleRate: Int
        /// No guess before this much audio: a fresh decoder needs a word or two to go on.
        public var firstGuessAfter: Double
        /// At least this much new audio between guesses.
        public var minimumNewAudio: Double
        /// Base pause between guesses. It grows with the recording (1/50 of its length), so a five
        /// minute hands-free dictation guesses every 6 s instead of re-reading itself constantly.
        public var interval: Double
        /// Shorter recordings can't hold a word and come back empty without running the model.
        public var minimumUtterance: Double

        public init(sampleRate: Int = 16_000, firstGuessAfter: Double = 0.8, minimumNewAudio: Double = 0.4, interval: Double = 0.6,
                    minimumUtterance: Double = 0.25) {
            self.sampleRate = sampleRate
            self.firstGuessAfter = firstGuessAfter
            self.minimumNewAudio = minimumNewAudio
            self.interval = interval
            self.minimumUtterance = minimumUtterance
        }

        public static let standard = Schedule()

        public func pause(afterRecordingSeconds seconds: Double) -> Double { max(interval, seconds / 50) }

        public func shouldGuess(samples: Int, lastGuessSamples: Int) -> Bool {
            Double(samples) >= firstGuessAfter * Double(sampleRate)
                && Double(samples - lastGuessSamples) >= minimumNewAudio * Double(sampleRate)
        }
    }

    private struct Guess {
        var samples: Int
        var text: String
    }

    private struct State {
        var accepting = true
        var samples: [Float] = []
        var lastGuess: Guess?
        var agreement = PartialAgreement()
        var loop: Task<Void, Never>?
        var onPartial: (@Sendable (Transcript) async -> Void)?
    }

    private let recognizer: any BatchSpeechRecognizer
    private let schedule: Schedule
    private let sleep: @Sendable (Double) async throws -> Void
    private let lock = NSLock()
    private var state = State()

    /// - Parameter sleep: waits the given seconds; tests pass one that returns at once or never.
    public init(recognizer: any BatchSpeechRecognizer, schedule: Schedule = .standard,
                sleep: @escaping @Sendable (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.recognizer = recognizer
        self.schedule = schedule
        self.sleep = sleep
    }

    /// 16 kHz mono samples from the microphone. Called on the audio thread; cheap.
    public func append(_ samples: [Float]) {
        lock.withLock {
            guard state.accepting else { return }
            state.samples += samples
        }
    }

    public var recordedSeconds: Double {
        lock.withLock { Double(state.samples.count) / Double(schedule.sampleRate) }
    }

    public func start(onPartial: @escaping @Sendable (Transcript) async -> Void) async throws {
        lock.withLock {
            guard state.accepting, state.loop == nil else { return }
            state.onPartial = onPartial
            state.loop = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self else { return }
                    do { try await self.sleep(self.schedule.pause(afterRecordingSeconds: self.recordedSeconds)) } catch { return }
                    guard !Task.isCancelled else { return }
                    await self.guess()
                }
            }
        }
    }

    /// One live guess, if enough new audio came in. The loop calls it; tests call it directly.
    public func guess() async {
        let snapshot = lock.withLock { () -> [Float]? in
            guard state.accepting, schedule.shouldGuess(samples: state.samples.count, lastGuessSamples: state.lastGuess?.samples ?? 0)
            else { return nil }
            return state.samples
        }
        guard let snapshot else { return }
        // A failed guess only costs live words: the final pass transcribes the whole recording again
        // and reports its own error.
        guard let text = try? await recognizer.transcribe(snapshot) else { return }
        let update = lock.withLock { () -> (Transcript, @Sendable (Transcript) async -> Void)? in
            // Kept even if the user let go meanwhile: `finish` reuses it when no audio came in since.
            state.lastGuess = Guess(samples: snapshot.count, text: text)
            guard state.accepting, let onPartial = state.onPartial else { return nil }
            return (state.agreement.update(with: text), onPartial)
        }
        if let (transcript, onPartial) = update { await onPartial(transcript) }
    }

    public func finish() async throws -> String {
        let loop = lock.withLock { () -> Task<Void, Never>? in
            state.accepting = false
            return state.loop
        }
        loop?.cancel()
        // A guess in flight finishes first (a model call can't be interrupted); it may be the answer.
        await loop?.value
        let (samples, last) = lock.withLock { (state.samples, state.lastGuess) }
        guard Double(samples.count) >= schedule.minimumUtterance * Double(schedule.sampleRate) else { return "" }
        // If voice detection itself fails, transcribe anyway: dropping real words is worse than
        // transcribing noise.
        if let speech = try? await recognizer.containsSpeech(samples), !speech { return "" }
        let text = if let last, last.samples == samples.count { last.text } else { try await recognizer.transcribe(samples) }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func cancel() async {
        let loop = lock.withLock { () -> Task<Void, Never>? in
            state.accepting = false
            state.samples = []
            return state.loop
        }
        loop?.cancel()
    }
}
