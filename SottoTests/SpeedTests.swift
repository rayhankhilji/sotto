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
