import Foundation
import Testing
@testable import SottoKit

@Suite struct DotMeterTests {
    @Test func silenceIsEightSmallDots() {
        let dots = DotMeter.listening(level: 0, time: 0.4)
        #expect(dots == DotMeter.silent)
        #expect(dots.count == 8 && dots.allSatisfy { $0.width == 3 && $0.opacity == 0.45 })
        #expect(DotMeter.height == 45)
    }

    @Test func voiceWidensTheMiddleDotsMost() {
        let dots = DotMeter.listening(level: 1, time: 0)
        #expect(dots[3].width > dots[1].width && dots[1].width > dots[0].width)
        #expect(dots.allSatisfy { $0.width <= 14 && $0.opacity <= 1 })
        #expect(abs(dots[0].width - (3 + 11 * 0.45 * min(1 + 0.18 * sin(0.0), 1))) < 1e-9)
    }

    @Test func dotsRippleRatherThanPumpInSync() {
        let a = DotMeter.listening(level: 0.5, time: 0)
        let b = DotMeter.listening(level: 0.5, time: 0.1)
        #expect(a != b)
        // Dots 3 and 4 share an envelope but not a phase.
        #expect(a[3].width != a[4].width)
    }

    @Test func compilingRunsAWaveDownTheColumn() {
        let dots = DotMeter.compiling(time: 0.55)
        #expect(dots.allSatisfy { $0.width == 3 && $0.opacity >= 0.35 && $0.opacity <= 1 })
        #expect(abs(dots[0].opacity - 1) < 1e-9) // half a loop in, the top dot is brightest
        #expect(dots[0].opacity > dots[1].opacity)
        #expect(zip(DotMeter.compiling(time: 0), DotMeter.compiling(time: 1.1)).allSatisfy { abs($0.opacity - $1.opacity) < 1e-9 })
    }

    @Test func rimTurnsOncePerFiveSecondsAndFollowsTheVoice() {
        #expect(abs(DotMeter.rimTurns(time: 2.5, compiling: false) - 0.5) < 1e-9)
        #expect(abs(DotMeter.rimTurns(time: 2.5, compiling: true)) < 1e-9)
        #expect(DotMeter.rimOpacity(level: 0, compiling: false) == 0.35)
        #expect(DotMeter.rimOpacity(level: 1, compiling: false) == 1)
        #expect(DotMeter.rimOpacity(level: 1, compiling: true) == 0.6)
    }

    @Test func theRecordingKeepsPeaksForTheWaveform() {
        var r = Recording()
        #expect(r.waveform(10).isEmpty)
        for i in 0..<60 { r.push(i == 30 ? 1 : 0.1) }
        let wave = r.waveform(6)
        #expect(wave.count == 6)
        #expect(wave[3] == 1 && wave[0] == 0.1)
        for _ in 0..<Recording.capacity { r.push(0.2) }
        #expect(r.levels.count == Recording.capacity && r.levels.allSatisfy { $0 == 0.2 })
    }
}

@Suite struct OverlayPlacementTests {
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 875)
    let pill = CGSize(width: 40, height: 112)

    @Test func thePillSitsLeftOfTheCaretBottomAligned() {
        let caret = CGRect(x: 600, y: 300, width: 1, height: 18)
        let p = OverlayPlacement.pill(size: pill, caret: caret, focused: CGRect(x: 400, y: 200, width: 600, height: 400), window: nil, screen: screen)
        #expect(p == CGRect(x: 548, y: 300, width: 40, height: 112))
    }

    @Test func fallsBackToTheFocusedFrameThenTheWindowThenTheScreen() {
        let focused = CGRect(x: 400, y: 200, width: 600, height: 400)
        #expect(OverlayPlacement.pill(size: pill, caret: nil, focused: focused, window: nil, screen: screen).origin == CGPoint(x: 348, y: 200))
        let window = CGRect(x: 100, y: 100, width: 800, height: 600)
        #expect(OverlayPlacement.pill(size: pill, caret: .null, focused: nil, window: window, screen: screen).origin == CGPoint(x: 116, y: 116))
        #expect(OverlayPlacement.pill(size: pill, caret: nil, focused: nil, window: nil, screen: screen).origin == CGPoint(x: 360, y: 24))
    }

    @Test func staysOnScreen() {
        let atLeftEdge = CGRect(x: 10, y: 2, width: 300, height: 20)
        let p = OverlayPlacement.pill(size: pill, caret: nil, focused: atLeftEdge, window: nil, screen: screen)
        #expect(p.origin == CGPoint(x: 8, y: 8))
        let offScreen = CGRect(x: 5000, y: 5000, width: 10, height: 10)
        #expect(OverlayPlacement.pill(size: pill, caret: offScreen, focused: nil, window: nil, screen: screen).origin == CGPoint(x: 360, y: 24))
    }

    @Test func thePanelHoldsThePillAndSlidesBackOnScreen() {
        let size = CGSize(width: 488, height: 568)
        let p = CGRect(x: 548, y: 100, width: 40, height: 112)
        let panel = OverlayPlacement.panel(size: size, around: p, margin: 24, screen: screen)
        #expect(panel.origin == CGPoint(x: 524, y: 76))
        #expect(OverlayPlacement.local(p, in: panel) == CGRect(x: 24, y: 432, width: 40, height: 112))
        let nearCorner = OverlayPlacement.panel(size: size, around: CGRect(x: 1390, y: 800, width: 40, height: 112), margin: 24, screen: screen)
        #expect(nearCorner.maxX == 1440 && nearCorner.maxY == 875)
    }

    @Test func cardsGrowFromThePillButStayInThePanel() {
        let panel = CGSize(width: 488, height: 568)
        let home = OverlayPlacement.grow(width: 440, maxHeight: 520, from: CGRect(x: 24, y: 432, width: 40, height: 112), panel: panel, margin: 24)
        #expect(home.leading == 24 && home.bottom == 544)
        // The panel slid left and down: the pill is far right and high, the card still fits.
        let pushed = OverlayPlacement.grow(width: 440, maxHeight: 520, from: CGRect(x: 300, y: 100, width: 40, height: 112), panel: panel, margin: 24)
        #expect(pushed.leading == 24 && pushed.bottom == 544)
    }

    @Test func axFramesFlipToCocoa() {
        #expect(OverlayPlacement.cocoa(fromAX: CGRect(x: 10, y: 100, width: 50, height: 20), primaryHeight: 900) == CGRect(x: 10, y: 780, width: 50, height: 20))
    }
}

@Suite struct ErrorCardTests {
    @Test func audioProblemsShowTheMicAndTheRecording() {
        #expect(SottoError.nothingHeard.isAudio && SottoError.nothingHeard.symbol == "mic.slash.fill")
        #expect(SottoError.nothingHeard.fix?.fixTitle == "Check microphone")
        #expect(SottoError.noMicrophone.isAudio)
        #expect(!SottoError.noAccessibility.isAudio && SottoError.noAccessibility.symbol == "hand.raised.fill")
        let model = SottoError("No model reachable", "x", actions: [.insertAsSpoken, .openModels])
        #expect(model.fix == .openModels && model.fix?.fixTitle == "Open model settings" && model.symbol == "network.slash")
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

    @Test func underlinesDrawInOneAfterAnother() {
        #expect(PromptLanding.underline(0, at: PromptLanding.start) == 0)
        #expect(PromptLanding.underline(0, at: PromptLanding.start + PromptLanding.underline) == 1)
        #expect(PromptLanding.underline(1, at: PromptLanding.start + PromptLanding.underline) == 0)
        #expect(PromptLanding.underline(1, at: PromptLanding.duration(terms: 2)) == 1)
    }
}
