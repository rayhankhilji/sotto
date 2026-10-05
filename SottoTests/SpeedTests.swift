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
            XCTAssertGreaterThan(s.count, 4800)
            XCTAssertLessThanOrEqual(s.map(abs).max() ?? 0, 0.61)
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
