import XCTest
@testable import Sotto

@MainActor
final class SpeedTests: XCTestCase {
    func testShortCleanPhrasesSkipTheRewrite() {
        XCTAssertFalse(DictationController.wantsRewrite("Sounds good."))
        XCTAssertFalse(DictationController.wantsRewrite("See you at five tomorrow."))
        XCTAssertTrue(DictationController.wantsRewrite("um can we move it"))
        XCTAssertTrue(DictationController.wantsRewrite("send it Tuesday scratch that Wednesday"))
        XCTAssertTrue(DictationController.wantsRewrite("I think we should probably push the launch to next week instead"))
    }

    func testUploadIsLosslessWav() {
        let samples = (0..<16_000).map { Float(sin(Double($0) * 0.05)) * 0.5 }
        let audio = AudioEncoder.encode(samples)
        XCTAssertEqual(audio.ext, "wav")
        XCTAssertEqual(audio.data.count, 44 + samples.count * 2)
        let first = audio.data.subdata(in: 46..<48).withUnsafeBytes { $0.load(as: Int16.self) }
        XCTAssertEqual(first, Int16(samples[1] * 32767))
    }

    func testEventTimestampsAreSeconds() {
        let uptime = ProcessInfo.processInfo.systemUptime
        XCTAssertEqual(HotkeyMonitor.seconds(CGEventTimestamp(uptime * 1_000_000_000)), uptime, accuracy: 0.01)
    }

    func testSoundsRenderCleanly() {
        for cue in SoundBoard.Cue.allCases {
            let s = Synth.render(cue)
            if cue == .done || cue == .error { XCTAssertTrue(s.isEmpty); continue }
            XCTAssertGreaterThan(s.count, 4800)
            XCTAssertLessThanOrEqual(s.map(abs).max() ?? 0, 0.51)
            XCTAssertFalse(s.contains { $0.isNaN })
        }
    }
}

@MainActor
final class ProfileTests: XCTestCase {
    func testDetectsCodingAgentsInTerminals() {
        var c = DictationContext(appName: "Terminal", bundleID: "com.apple.Terminal")
        c.windowTitle = "✳ Fix login"
        XCTAssertEqual(AppProfile.detect(c).name, "Claude Code")
        c.windowTitle = "zsh"; c.textBeforeCursor = "╭────╮\n│ > \n? for shortcuts"
        XCTAssertEqual(AppProfile.detect(c).name, "Claude Code")
        c.textBeforeCursor = "codex › ⏎ send"
        XCTAssertEqual(AppProfile.detect(c).name, "Codex")
        c.textBeforeCursor = "user@mac ~ %"
        XCTAssertEqual(AppProfile.detect(c).kind, .terminal)
    }

    func testDetectsBrowserTabs() {
        var c = DictationContext(appName: "Google Chrome", bundleID: "com.google.Chrome")
        c.windowTitle = "Inbox (3) - me@example.com - Gmail"
        XCTAssertEqual(AppProfile.detect(c).kind, .email)
        c.windowTitle = "ChatGPT"
        XCTAssertEqual(AppProfile.detect(c).kind, .aiChat)
        c.windowTitle = "Some blog"
        XCTAssertEqual(AppProfile.detect(c).kind, .general)
    }

    func testEditWithVoiceOnlyWritesWhenAsked() {
        XCTAssertFalse(Prompts.isWritingRequest("the sound is kinda loud and a bit annoying idk what do you think we should do"))
        XCTAssertFalse(Prompts.isWritingRequest("what time is it in Tokyo"))
        XCTAssertTrue(Prompts.isWritingRequest("write a short reply saying I can't make it"))
        XCTAssertTrue(Prompts.isWritingRequest("Draft a commit message for the login fix."))
    }

    func testTransientErrorsRetry() {
        XCTAssertTrue(EngineRouter.isTransient(URLError(.timedOut)))
        XCTAssertTrue(EngineRouter.isTransient(CloudError.server(503, "")))
        XCTAssertFalse(EngineRouter.isTransient(CloudError.unauthorized("bad key")))
        XCTAssertEqual(DictationController.friendly(URLError(.timedOut)), "The connection was too slow")
    }
}

@MainActor
final class QualityTests: XCTestCase {
    func testRewriteThatDropsASentenceIsRejected() {
        let said = "I need the spec as well please. I don't know what you just made, that's rubbish. Do it again and do it properly."
        let dropped = "I need the spec as well, please. Do it properly."
        XCTAssertFalse(DictationController.isSanePolish(original: said, polished: dropped))
        let light = "I need the spec as well, please. I don't know what you just made, that's rubbish. Do it again and do it properly."
        XCTAssertTrue(DictationController.isSanePolish(original: said, polished: light))
    }

    func testPunctuationIsPlain() {
        XCTAssertEqual(DictationController.normalizePunctuation("It's slow; we need to fix it"), "It's slow. We need to fix it")
        XCTAssertEqual(DictationController.normalizePunctuation("well\u{2011}branded"), "well-branded")
        XCTAssertEqual(DictationController.normalizePunctuation("Run `a; b` now"), "Run `a; b` now")
    }

    func testVoiceActivity() {
        let silence = [Float](repeating: 0.001, count: 16_000 * 3)
        XCTAssertLessThan(AudioRecorder.voicedSeconds(silence), 0.1)
        var speechish = silence
        for i in 16_000..<32_000 { speechish[i] = Float(sin(Double(i) * 0.15)) * 0.2 }
        XCTAssertGreaterThan(AudioRecorder.voicedSeconds(speechish), 0.8)
    }

    func testInventedSegmentsAreDropped() throws {
        let json = """
        {"text":" Ship it today. I'm going to go to the next video.","segments":[
          {"text":" Ship it today.","avg_logprob":-0.2,"no_speech_prob":0.01,"compression_ratio":1.1},
          {"text":" I'm going to go to the next video.","avg_logprob":-0.9,"no_speech_prob":0.85,"compression_ratio":1.0}]}
        """
        XCTAssertEqual(try CloudClient.parseTranscript(Data(json.utf8)), "Ship it today.")
    }
}
