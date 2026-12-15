import Foundation
import Testing
@testable import SottoKit

@Suite struct HairpinTests {
    let silence = Array(repeating: 0.0, count: 14)

    @Test func silenceIsADottedHairpinThatNarrowsIntoThePoint() {
        let bars = Hairpin.flowing(levels: silence, phase: 0)
        #expect(bars.count == 13)
        #expect(bars.allSatisfy { $0.height == 0 && $0.armOpacity == 0.3 })
        #expect(zip(bars, bars.dropFirst()).allSatisfy { $0.arm > $1.arm }) // the arms close toward the point
        #expect(bars.map(\.x) == bars.map(\.x).sorted())
        #expect(bars.last!.x < Hairpin.pointCenterX - 3) // the point sits right of the last bar
        #expect(Hairpin.pointCenterX + Hairpin.pointDiameter / 2 <= Hairpin.width + 12)
    }

    @Test func fullVoiceFollowsTheEnvelopeAndHidesTheArms() {
        let bars = Hairpin.flowing(levels: Array(repeating: 1, count: 14), phase: 0)
        #expect(bars[0].height == 20)
        #expect(abs(bars[12].height - 20 * 0.18) < 1e-9)
        #expect(zip(bars, bars.dropFirst()).allSatisfy { $0.height > $1.height })
        #expect(bars.allSatisfy { $0.arm == 0 })
    }

    @Test func aWhisperDrawsNoBarButALoudSoundAtLeastTwoPoints() {
        #expect(Hairpin.flowing(levels: [0.05] + silence.dropFirst(), phase: 0)[0].height == 0) // 1 pt raw
        #expect(Hairpin.flowing(levels: [0.09] + silence.dropFirst(), phase: 0)[0].height == 2) // 1.8 pt raw
    }

    @Test func soundFlowsTowardThePointBetweenTicks() {
        let levels = [1.0] + silence.dropFirst()
        #expect(Hairpin.flowing(levels: levels, phase: 0)[0].height == 20)
        #expect(Hairpin.flowing(levels: levels, phase: 0.5)[0].height == 10)
        #expect(Hairpin.flowing(levels: levels, phase: 1)[0].height == 0)
        // Bars hold their places; only levels move.
        #expect(Hairpin.flowing(levels: levels, phase: 0.5).map(\.x) == Hairpin.flowing(levels: levels, phase: 0).map(\.x))
    }

    @Test func releaseConvergesEveryBarOnThePoint() {
        let levels = Array(repeating: 0.8, count: 14)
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
        let quiet = Hairpin.still(levels: silence)
        let loud = Hairpin.still(levels: Array(repeating: 0.7, count: 14))
        #expect(quiet.bars == loud.bars)
        #expect(quiet.bars[0].height == 20)
        #expect(quiet.opacity == 0.35 && loud.opacity == 1)
    }
}

@Suite struct LevelRingTests {
    @Test func newestEntersAtTheWideEndAndShiftsRight() {
        var ring = LevelRing()
        ring.push(0.5)
        ring.push(2) // clamped
        #expect(ring.levels.prefix(3) == [1, 0.5, 0])
        #expect(ring.levels.count == Hairpin.bars + 1)
        #expect(ring.ticks == 2)
        for _ in 0..<14 { ring.push(0.1) }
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

@Suite struct PromptLayoutTests {
    @Test func segmentsMarkLabelsAndNumberTermsInPromptOrder() {
        let prompt = Fixtures.prompt
        let segments = PromptSegments.split(prompt.prompt, terms: prompt.terms)
        #expect(segments.map(\.text).joined() == prompt.prompt)
        #expect(segments.first == .init(kind: .label, text: "<task>"))
        #expect(segments.last == .init(kind: .label, text: "</task>"))
        #expect(segments.contains(.init(kind: .term(0), text: "global illumination")))
    }

    @Test func headingsAndDoneWhenLinesAreLabels() {
        let text = "## Goal\nShip it.\nDone when:\nIt runs at 60 fps. Not a label: this one."
        let labels = PromptSegments.split(text, terms: []).filter { $0.kind == .label }.map(\.text)
        #expect(labels == ["## Goal", "Done when:"])
        #expect(PromptSegments.split("a < b and c > d", terms: []).allSatisfy { $0.kind == .plain })
    }

    @Test func landingStaggersLinesThenSweepsUnderlines() {
        #expect(PromptLanding.line(0, at: 0.05) == 0)
        #expect(PromptLanding.line(0, at: 0.2) > PromptLanding.line(5, at: 0.2))
        #expect(PromptLanding.line(30, at: 0.3) == PromptLanding.line(12, at: 0.3)) // at most 12 lines staggered
        let begin = PromptLanding.underlinesBegin(lines: 6)
        #expect(PromptLanding.underline(0, lines: 6, at: begin) == 0)
        #expect(PromptLanding.underline(0, lines: 6, at: begin + 0.18) == 1)
        #expect(PromptLanding.underline(1, lines: 6, at: begin + 0.18) == 0)
        let total = PromptLanding.duration(lines: 6, terms: 2)
        #expect(PromptLanding.underline(1, lines: 6, at: total) == 1)
        #expect(abs(PromptLanding.line(5, at: total) - 1) < 0.02)
    }

    @Test func liveWordsKeepTheLastSeventyCharactersWithStableIds() {
        let w = LiveWords.window(settled: "make the pool hall", tail: "feel moody")
        #expect(w.words.map(\.text) == ["make", "the", "pool", "hall", "feel", "moody"])
        #expect(w.words.map(\.volatile) == [false, false, false, false, true, true])
        #expect(!w.clipped)
        let long = String(repeating: "word ", count: 30)
        let clipped = LiveWords.window(settled: long, tail: "")
        #expect(clipped.clipped)
        #expect(clipped.words.map(\.text).joined(separator: " ").count <= 70)
        #expect(clipped.words.last?.id == 29)
        #expect(LiveWords.window(settled: "", tail: "").words.isEmpty)
    }
}
