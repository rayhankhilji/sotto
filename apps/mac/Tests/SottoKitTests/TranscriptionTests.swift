import Foundation
import Testing
@testable import SottoKit

/// A batch recogniser that answers from a script: the text for a given number of samples.
private final class ScriptedRecognizer: BatchSpeechRecognizer, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [Int] = []
    private let answer: @Sendable (Int) throws -> String
    private let speech: Bool?

    /// `speech` nil makes voice detection fail.
    init(speech: Bool? = true, answer: @escaping @Sendable (Int) throws -> String) {
        self.speech = speech
        self.answer = answer
    }

    var calls: [Int] { lock.withLock { _calls } }

    func transcribe(_ samples: [Float]) async throws -> String {
        lock.withLock { _calls.append(samples.count) }
        return try answer(samples.count)
    }

    func containsSpeech(_ samples: [Float]) async throws -> Bool {
        guard let speech else { throw CancellationError() }
        return speech
    }
}

private final class Partials: @unchecked Sendable {
    private let lock = NSLock()
    private var _all: [Transcript] = []
    var all: [Transcript] { lock.withLock { _all } }
    func add(_ t: Transcript) { lock.withLock { _all.append(t) } }
}

private let second = 16_000
private func audio(_ seconds: Double) -> [Float] { Array(repeating: 0.1, count: Int(seconds * Double(second))) }
/// The live loop never runs on its own in these tests: guesses are driven by calling `guess()`.
private let never: @Sendable (Double) async throws -> Void = { _ in try await Task.sleep(for: .seconds(3600)) }

@Suite struct PartialAgreementTests {
    @Test func confirmsWhatTwoGuessesAgreeOn() {
        var a = PartialAgreement()
        #expect(a.update(with: "Make the") == Transcript(confirmed: "", volatile: "Make the"))
        #expect(a.update(with: "Make the water") == Transcript(confirmed: "Make the", volatile: "water"))
        #expect(a.update(with: "Make the water shinier.") == Transcript(confirmed: "Make the water", volatile: "shinier."))
    }

    @Test func confirmedWordsNeverChange() {
        var a = PartialAgreement()
        _ = a.update(with: "light the hall")
        _ = a.update(with: "light the hallway")
        // A later guess rewrites an early word: what was confirmed stays as it was.
        let t = a.update(with: "Right, the hallway glows")
        #expect(t.confirmed == "light the")
        #expect(t.volatile == "hallway glows")
    }

    @Test func caseAndPunctuationDontBreakAgreement() {
        var a = PartialAgreement()
        _ = a.update(with: "ship it today")
        // Agreed words are confirmed as the newest guess spells them.
        #expect(a.update(with: "Ship it today. Thanks").confirmed == "Ship it today.")
    }

    @Test func theNewestWordStaysVolatile() {
        var a = PartialAgreement()
        _ = a.update(with: "hello")
        #expect(a.update(with: "hello") == Transcript(confirmed: "", volatile: "hello"))
        #expect(Transcript(confirmed: "a b", volatile: "c").text == "a b c")
        #expect(Transcript().text == "")
    }
}

@Suite struct RedecodingTranscriberTests {
    @Test func scheduleWaitsForEnoughNewAudio() {
        let s = RedecodingTranscriber.Schedule.standard
        #expect(!s.shouldGuess(samples: Int(0.5 * Double(second)), lastGuessSamples: 0)) // too little to hold a word
        #expect(s.shouldGuess(samples: Int(0.8 * Double(second)), lastGuessSamples: 0))
        #expect(!s.shouldGuess(samples: Int(1.0 * Double(second)), lastGuessSamples: Int(0.8 * Double(second))))
        #expect(s.shouldGuess(samples: Int(1.2 * Double(second)), lastGuessSamples: Int(0.8 * Double(second))))
        // Long hands-free dictation guesses less often.
        #expect(s.pause(afterRecordingSeconds: 5) == 0.6)
        #expect(s.pause(afterRecordingSeconds: 60) == 1.2)
        #expect(s.pause(afterRecordingSeconds: 300) == 6)
    }

    @Test func guessesBecomeLiveWordsAndTheFinalReusesTheLastGuess() async throws {
        let model = ScriptedRecognizer { n in n < 2 * second ? "Make the" : "Make the water shinier." }
        let t = RedecodingTranscriber(recognizer: model, sleep: never)
        let partials = Partials()
        try await t.start { partials.add($0) }
        t.append(audio(1))
        await t.guess()
        t.append(audio(0.2))
        await t.guess() // under 0.4 s of new audio: skipped
        t.append(audio(1))
        await t.guess()
        #expect(partials.all == [Transcript(confirmed: "", volatile: "Make the"),
                                 Transcript(confirmed: "Make the", volatile: "water shinier.")])
        // Nothing arrived since the last guess, so letting go costs no extra model call.
        #expect(try await t.finish() == "Make the water shinier.")
        #expect(model.calls == [1 * second, Int(2.2 * Double(second))])
    }

    @Test func finalPassCoversAudioAfterTheLastGuess() async throws {
        let model = ScriptedRecognizer { n in n >= 3 * second ? "  The whole thing. " : "The whole" }
        let t = RedecodingTranscriber(recognizer: model, sleep: never)
        try await t.start { _ in }
        t.append(audio(1))
        await t.guess()
        t.append(audio(2))
        #expect(try await t.finish() == "The whole thing.")
        #expect(model.calls == [second, 3 * second])
    }

    @Test func audioBeforeStartIsKept() async throws {
        let model = ScriptedRecognizer { _ in "first words" }
        let t = RedecodingTranscriber(recognizer: model, sleep: never)
        t.append(audio(1.5)) // the model was still loading
        try await t.start { _ in }
        #expect(try await t.finish() == "first words")
        #expect(model.calls == [Int(1.5 * Double(second))])
    }

    @Test func noiseWithoutSpeechIsNothingHeard() async throws {
        let model = ScriptedRecognizer(speech: false) { _ in "Thank you." }
        let t = RedecodingTranscriber(recognizer: model, sleep: never)
        try await t.start { _ in }
        t.append(audio(2))
        #expect(try await t.finish() == "")
        #expect(model.calls.isEmpty)
    }

    @Test func aFailedVoiceCheckStillTranscribes() async throws {
        let model = ScriptedRecognizer(speech: nil) { _ in "keep my words" }
        let t = RedecodingTranscriber(recognizer: model, sleep: never)
        try await t.start { _ in }
        t.append(audio(1))
        #expect(try await t.finish() == "keep my words")
    }

    @Test func tooShortToHoldAWordSkipsTheModel() async throws {
        let model = ScriptedRecognizer { _ in "x" }
        let t = RedecodingTranscriber(recognizer: model, sleep: never)
        try await t.start { _ in }
        t.append(audio(0.1))
        #expect(try await t.finish() == "")
        #expect(model.calls.isEmpty)
    }

    @Test func aFailedGuessOnlyCostsLiveWordsButAFailedFinalThrows() async throws {
        struct Boom: Error {}
        let model = ScriptedRecognizer { _ in throw Boom() }
        let t = RedecodingTranscriber(recognizer: model, sleep: never)
        let partials = Partials()
        try await t.start { partials.add($0) }
        t.append(audio(1))
        await t.guess()
        #expect(partials.all.isEmpty)
        await #expect(throws: Boom.self) { try await t.finish() }
    }

    @Test func cancelDropsTheAudioAndStopsGuessing() async throws {
        let model = ScriptedRecognizer { _ in "x" }
        let t = RedecodingTranscriber(recognizer: model, sleep: never)
        try await t.start { _ in }
        t.append(audio(1))
        await t.cancel()
        t.append(audio(1))
        await t.guess()
        #expect(t.recordedSeconds == 0)
        #expect(model.calls.isEmpty)
    }

    @Test func theLiveLoopGuessesOnItsOwn() async throws {
        let model = ScriptedRecognizer { _ in "live words" }
        let t = RedecodingTranscriber(recognizer: model, sleep: { _ in try await Task.sleep(for: .milliseconds(5)) })
        let partials = Partials()
        t.append(audio(1))
        try await t.start { partials.add($0) }
        for _ in 0..<200 where partials.all.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        #expect(partials.all.first == Transcript(confirmed: "", volatile: "live words"))
        #expect(try await t.finish() == "live words")
        #expect(model.calls == [second]) // the final reused the loop's guess
    }
}

@Suite struct SpeechEngineTests {
    @Test func parakeetOnlyOnceItsModelIsReady() {
        let ready = SpeechModelState.ready(diskBytes: 1)
        #expect(ActiveSpeechEngine.resolve(.automatic, model: ready, parakeetSupported: true) == .parakeet)
        #expect(ActiveSpeechEngine.resolve(.automatic, model: .notDownloaded, parakeetSupported: true) == .apple)
        #expect(ActiveSpeechEngine.resolve(.automatic, model: .downloading(fraction: 0.5), parakeetSupported: true) == .apple)
        #expect(ActiveSpeechEngine.resolve(.parakeet, model: .failed(.load("x")), parakeetSupported: true) == .apple)
        #expect(ActiveSpeechEngine.resolve(.parakeet, model: ready, parakeetSupported: true) == .parakeet)
        // Intel Macs: Apple's recogniser whatever was chosen.
        #expect(ActiveSpeechEngine.resolve(.parakeet, model: ready, parakeetSupported: false) == .apple)
        #expect(ActiveSpeechEngine.resolve(.apple, model: ready, parakeetSupported: true) == .apple)
        #expect(ActiveSpeechEngine.resolve(.provider(.groq), model: ready, parakeetSupported: true) == .provider(.groq))
    }

    @Test func prewarmsOnlyWhatWouldBeUsed() {
        let ready = SpeechModelState.ready(diskBytes: 1)
        #expect(SpeechModelResidency.prewarmAtLaunch(model: ready, setting: true, choice: .automatic, parakeetSupported: true))
        #expect(!SpeechModelResidency.prewarmAtLaunch(model: ready, setting: false, choice: .automatic, parakeetSupported: true))
        #expect(!SpeechModelResidency.prewarmAtLaunch(model: .notDownloaded, setting: true, choice: .automatic, parakeetSupported: true))
        #expect(!SpeechModelResidency.prewarmAtLaunch(model: ready, setting: true, choice: .apple, parakeetSupported: true))
        #expect(!SpeechModelResidency.prewarmAtLaunch(model: ready, setting: true, choice: .parakeet, parakeetSupported: false))
        #expect(SpeechModelResidency.idleUnload == .seconds(600))
    }

    @Test func settingsRowSaysWhereTheModelStands() {
        func status(_ m: SpeechModelState, supported: Bool = true, loaded: Bool = false) -> TranscriptionEngineStatus {
            TranscriptionEngineStatus(choice: .automatic, model: m, parakeetSupported: supported, loaded: loaded)
        }
        #expect(status(.notDownloaded).detail == "Runs on this Mac. 484 MB download. Until then Sotto uses Apple's speech.")
        #expect(status(.notDownloaded).actions == [.download])
        #expect(status(.downloading(fraction: 0.426)).detail == "Downloading, 42% of 484 MB")
        #expect(status(.downloading(fraction: 0.4)).actions == [.cancelDownload])
        #expect(status(.ready(diskBytes: 483_105_645)).detail == "Ready, 483 MB on disk")
        #expect(status(.ready(diskBytes: 483_105_645), loaded: true).detail == "Ready, 483 MB on disk, loaded")
        #expect(status(.ready(diskBytes: 1)).actions == [.delete])
        #expect(status(.failed(.download("offline"))).actions == [.download])
        #expect(status(.failed(.load("bad"))).actions == [.delete])
        #expect(status(.failed(.load("bad"))).detail == "The model didn't load. Delete it and download it again.")
        #expect(status(.ready(diskBytes: 1), supported: false).actions.isEmpty)
        #expect(status(.ready(diskBytes: 1), supported: false).active == .apple)
        #expect(status(.ready(diskBytes: 1)).active == .parakeet)
    }

    @Test func formatsSizesLikeFinder() {
        #expect(ByteSize.format(512) == "512 bytes")
        #expect(ByteSize.format(1_100) == "1 KB")
        #expect(ByteSize.format(484_169_070) == "484 MB")
        #expect(ByteSize.format(1_260_000_000) == "1.3 GB")
    }

    @Test func modelsLiveInApplicationSupportAndAreMeasuredOnDisk() throws {
        let support = FileManager.default.temporaryDirectory.appendingPathComponent("sotto-models-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: support) }
        let root = SpeechModelFiles.root(applicationSupport: support)
        #expect(root.path.hasSuffix("/Sotto/Models"))
        #expect(SpeechModelFiles.diskBytes(at: root) == 0)
        let bundle = root.appendingPathComponent("parakeet-tdt-0.6b-v3/Encoder.mlmodelc/weights", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try Data(count: 1_000).write(to: bundle.appendingPathComponent("weight.bin"))
        try Data(count: 24).write(to: root.appendingPathComponent("parakeet-tdt-0.6b-v3/parakeet_vocab.json"))
        #expect(SpeechModelFiles.diskBytes(at: root) == 1_024)
    }

    @Test func olderSettingsKeepTheirEngineAndNewOnesStartAutomatic() throws {
        #expect(AppSettings().speechEngine == .automatic)
        #expect(AppSettings().prewarmSpeechModel)
        let old = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(AppSettings(speechEngine: .apple)))
        #expect(old.speechEngine == .apple)
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(AppSettings(speechEngine: .parakeet, prewarmSpeechModel: false)))
        #expect(back.speechEngine == .parakeet)
        #expect(!back.prewarmSpeechModel)
    }
}
