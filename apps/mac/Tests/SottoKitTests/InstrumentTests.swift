import Foundation
import Testing
@testable import SottoKit

@Suite struct HairpinTests {
    @Test func silenceIsADottedHairpinThatNarrowsIntoThePoint() {
        let bars = Hairpin.flowing(levels: Array(repeating: 0, count: 13), phase: 0)
        #expect(bars.count == 13)
        #expect(bars.allSatisfy { $0.height == Hairpin.minBar })
        #expect(bars.map(\.x) == bars.map(\.x).sorted())
        #expect(bars.last!.x < Hairpin.pointCenterX - 3) // the point sits right of the last bar
        #expect(Hairpin.pointCenterX + Hairpin.pointDiameter / 2 <= Hairpin.width + 12)
    }

    @Test func fullVoiceFollowsTheEnvelope() {
        let bars = Hairpin.flowing(levels: Array(repeating: 1, count: 13), phase: 0)
        #expect(bars[0].height == 20)
        #expect(abs(bars[12].height - 20 * 0.18) < 1e-9)
        #expect(zip(bars, bars.dropFirst()).allSatisfy { $0.height > $1.height })
    }

    @Test func soundFlowsRightBetweenTicksAndFadesIntoThePoint() {
        let levels = (0..<13).map { Double($0) / 12 }
        let still = Hairpin.flowing(levels: levels, phase: 0)
        let moved = Hairpin.flowing(levels: levels, phase: 0.5)
        #expect(zip(still, moved).allSatisfy { abs($1.x - $0.x - Hairpin.pitch / 2) < 1e-9 })
        #expect(moved[12].opacity == 0.5)
        #expect(moved[0].opacity == 1)
    }

    @Test func releaseConvergesEveryBarOnThePoint() {
        let levels = Array(repeating: 0.8, count: 13)
        let start = Hairpin.converging(levels: levels, phase: 0.3, elapsed: 0)
        #expect(start == Hairpin.flowing(levels: levels, phase: 0.3))
        // Bar 0 leaves first; bar 12 hasn't started 50 ms in.
        let early = Hairpin.converging(levels: levels, phase: 0.3, elapsed: 0.05)
        #expect(early[0].x > start[0].x)
        #expect(early[12] == start[12] || early[12].x - start[12].x < early[0].x - start[0].x)
        let end = Hairpin.converging(levels: levels, phase: 0.3, elapsed: Hairpin.convergeDuration)
        #expect(end.allSatisfy { abs($0.x - Hairpin.pointCenterX) < 1 && $0.height < 0.3 })
        #expect(Hairpin.convergeDuration < 0.45) // DIRECTION-v2: settle within 450 ms
    }

    @Test func reduceMotionHoldsStillAndFadesWithTheVoice() {
        let quiet = Hairpin.still(level: 0)
        let loud = Hairpin.still(level: 1)
        #expect(quiet.bars == loud.bars)
        #expect(quiet.opacity < loud.opacity && loud.opacity == 1)
    }
}

@Suite struct LevelRingTests {
    @Test func newestEntersAtTheWideEndAndShiftsRight() {
        var ring = LevelRing()
        ring.push(0.5)
        ring.push(2) // clamped
        #expect(ring.levels.prefix(3) == [1, 0.5, 0])
        #expect(ring.levels.count == Hairpin.bars)
        #expect(ring.ticks == 2)
        #expect(ring.recentPeak == 1)
        for _ in 0..<13 { ring.push(0.1) }
        #expect(ring.levels.allSatisfy { $0 == 0.1 })
    }
}

@Suite struct SpringCurveTests {
    @Test func startsAtRestOvershootsAndSettles() {
        let s = SpringCurve.pop
        #expect(s.value(at: 0) == 0)
        #expect(s.value(at: -1) == 0)
        let samples = stride(from: 0.0, through: 1.0, by: 0.005).map { s.value(at: $0) }
        #expect(samples.max()! > 1) // pop overshoots
        #expect(abs(s.value(at: s.settleTime) - 1) < 0.011)
        #expect(SpringCurve.snappy.settleTime < SpringCurve.morph.settleTime)
    }
}

@Suite struct HistoryStatsTests {
    @Test func comparesWordsSaidWithWordsSent() {
        let d = Date(timeIntervalSince1970: 0)
        let term = Fixtures.prompt.terms[0]
        let entries = [
            HistoryEntry(date: d, utterance: "make the pool hall feel moody", text: "Moody pool hall with baked lighting", kind: .prompt,
                         terms: [term]),
            HistoryEntry(date: d, utterance: "um add a jukebox", text: "Add a jukebox.", kind: .prompt),
            HistoryEntry(date: d, utterance: "see you at five", text: "See you at five.", kind: .dictation),
        ]
        #expect(HistoryStats.line(entries) == "2 prompts · 10 words said → 9 sent · 1 term added")
        #expect(HistoryStats.line([entries[2]]) == nil)
        #expect(HistoryStats.grouped(3980) == "3,980")
        #expect(HistoryStats.grouped(1_234_567) == "1,234,567")
        #expect(HistoryStats.grouped(42) == "42")
    }
}
