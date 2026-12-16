import Foundation
import Testing
@testable import SottoKit

@Suite struct BarMeterTests {
    /// Bands after `seconds` of a steady level at 30 Hz.
    func bands(_ level: Double, seconds: Double = 1) -> BandTrail {
        var e = EnvelopeBands(), t = BandTrail()
        for i in 0...Int(seconds * 30) {
            e.push(level, dt: 1.0 / 30)
            t.push(e, at: Double(i) / 30)
        }
        return t
    }

    @Test func silenceBreathesButNeverGoesFlatOrDead() {
        let quiet = bands(0)
        let drives = (0..<8).map { i in (0..<84).map { BarMeter.drive(i, bands: quiet, at: Double($0) / 30) } }
        #expect(drives.allSatisfy { $0.min()! > 0.02 && $0.max()! <= 0.1 })
        // It swells: the same bar differs over the 2.8 s cycle.
        #expect(drives[3].max()! - drives[3].min()! > 0.03)
        #expect(BarMeter.height == 37.5)
    }

    @Test func onsetsKickAboveTheBodyAndFade() {
        var e = EnvelopeBands()
        e.push(1, dt: 1.0 / 30)
        #expect(e.onset > 0.5) // the fast follower jumps, the slow one lags
        for _ in 0..<30 { e.push(1, dt: 1.0 / 30) }
        #expect(e.onset < 0.05 && e.body > 0.9) // a held vowel is all body
    }

    @Test func voiceWidensTheMiddleBarsMost() {
        let loud = bands(1)
        let drives = (0..<8).map { BarMeter.drive($0, bands: loud, at: 1, motion: false) }
        #expect(drives[3] > drives[1] && drives[1] > drives[0])
        #expect(BarMeter.target(3, drive: 1) == .init(width: 13.5, opacity: 1))
        #expect(BarMeter.target(0, drive: 0) == BarMeter.silent[0])
    }

    @Test func outerBarsHearTheVoiceLate() {
        var e = EnvelopeBands(), t = BandTrail()
        t.push(e, at: 0)
        e.push(1, dt: 1.0 / 30)
        t.push(e, at: 0.1)
        let d = (0..<8).map { BarMeter.drive($0, bands: t, at: 0.1) }
        #expect(d[3] > d[0])
    }

    @Test func theTrailKeepsAQuarterSecond() {
        var t = LevelTrail()
        for i in 0..<300 { t.push(Double(i % 2), at: Double(i) / 60) }
        #expect(t.level(at: 0) == t.level(at: 299.0 / 60 - LevelTrail.span - 0.02))
    }

    @Test func barsChaseWithoutOvershootOrSteps() {
        let meter = PillMeter()
        meter.advance(to: 0, mode: .listening, bands: bands(0), reduceMotion: false)
        let loud = bands(1)
        var widths: [Double] = []
        for f in 1...120 {
            meter.advance(to: Double(f) / 120, mode: .listening, bands: loud, reduceMotion: false)
            widths.append(meter.bars[3].width)
        }
        // Critically damped: never past full width; and no jump bigger than a few points a frame.
        #expect(widths.max()! <= BarMeter.rest + BarMeter.grow + 1e-9)
        #expect(zip(widths, widths.dropFirst()).allSatisfy { abs($1 - $0) < 2.5 })
        #expect(widths.last! > 9)
        #expect(meter.rimOpacity > 0.9)
        let still = meter.bars
        meter.advance(to: 1, mode: .listening, bands: bands(0), reduceMotion: false) // same timestamp: no change
        #expect(meter.bars == still)
        // Back to idle, the bars ease down rather than snapping.
        meter.advance(to: 1 + 1.0 / 120, mode: .idle, bands: loud, reduceMotion: false)
        #expect(meter.bars[3].width > 9)
    }

    @Test func reduceMotionFollowsTheBandsWithoutWaveOrSpring() {
        let meter = PillMeter()
        let loud = bands(1)
        meter.advance(to: 1, mode: .listening, bands: loud, reduceMotion: true)
        #expect(meter.bars == (0..<8).map { BarMeter.target($0, drive: BarMeter.drive($0, bands: loud, at: 1, motion: false)) })
        #expect(meter.rimOpacity == 0.6)
    }

    @Test func compilingRunsASwellDownTheColumn() {
        let d = (0..<8).map { BarMeter.compiling($0, elapsed: 0.55) }
        #expect(abs(d[0] - 0.26) < 1e-9) // half a loop in, the top bar is fullest
        #expect(d[0] > d[1])
        #expect(abs(BarMeter.compiling(0, elapsed: 0) - 0.04) < 1e-9)
        #expect(abs(BarMeter.compiling(2, elapsed: 0.3) - BarMeter.compiling(2, elapsed: 1.4)) < 1e-9)
    }

    @Test func rimTurnsOncePerFiveSecondsAndFollowsTheLoudestBar() {
        #expect(abs(BarMeter.rimTurns(time: 2.5, compiling: false) - 0.5) < 1e-9)
        #expect(abs(BarMeter.rimTurns(time: 2.5, compiling: true)) < 1e-9)
        #expect(BarMeter.rimTarget(peak: 0, compiling: false, reduceMotion: false) == 0.35)
        #expect(BarMeter.rimTarget(peak: 0.87, compiling: false, reduceMotion: false) == 1)
        #expect(BarMeter.rimTarget(peak: 1, compiling: true, reduceMotion: false) == 0.6)
        #expect(BarMeter.rimTarget(peak: 1, compiling: false, reduceMotion: true) == 0.6)
    }

    @Test func springsSettleWithinHalfASecond() {
        // SPEC §2: everything is at rest within 500 ms. The settle spring (rim) and the bars' own spring.
        for (response, damping) in [(0.3, 0.88), (0.14, 1.0)] {
            var v = SpringValue(0, response: response, damping: damping)
            for _ in 0..<30 { v.step(to: 1, dt: 1.0 / 60) }
            #expect(abs(v.value - 1) < 0.02)
        }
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

    @Test func thePillSitsLeftOfTheFieldBottomAligned() {
        let field = CGRect(x: 400, y: 200, width: 600, height: 40)
        let caret = CGRect(x: 600, y: 210, width: 1, height: 18)
        #expect(OverlayPlacement.pill(size: pill, caret: caret, focused: field, window: nil, screen: screen) == CGRect(x: 348, y: 200, width: 40, height: 112))
    }

    @Test func aTallEditorAlignsWithTheCaretLine() {
        let editor = CGRect(x: 400, y: 100, width: 600, height: 500)
        let caret = CGRect(x: 600, y: 300, width: 1, height: 18)
        #expect(OverlayPlacement.pill(size: pill, caret: caret, focused: editor, window: nil, screen: screen).origin == CGPoint(x: 348, y: 300))
        #expect(OverlayPlacement.pill(size: pill, caret: nil, focused: editor, window: nil, screen: screen).origin == CGPoint(x: 348, y: 100))
    }

    @Test func fallsBackToTheCaretThenTheWindowThenTheScreen() {
        let caret = CGRect(x: 600, y: 300, width: 1, height: 18)
        #expect(OverlayPlacement.pill(size: pill, caret: caret, focused: nil, window: nil, screen: screen).origin == CGPoint(x: 548, y: 300))
        let window = CGRect(x: 100, y: 100, width: 800, height: 600)
        #expect(OverlayPlacement.pill(size: pill, caret: .null, focused: nil, window: window, screen: screen).origin == CGPoint(x: 116, y: 116))
        #expect(OverlayPlacement.pill(size: pill, caret: nil, focused: nil, window: nil, screen: screen).origin == CGPoint(x: 500, y: 24))
    }

    @Test func staysOnScreen() {
        let atLeftEdge = CGRect(x: 10, y: 2, width: 300, height: 20)
        let p = OverlayPlacement.pill(size: pill, caret: nil, focused: atLeftEdge, window: nil, screen: screen)
        #expect(p.origin == CGPoint(x: 8, y: 8))
        let offScreen = CGRect(x: 5000, y: 5000, width: 10, height: 10)
        #expect(OverlayPlacement.pill(size: pill, caret: offScreen, focused: nil, window: nil, screen: screen).origin == CGPoint(x: 500, y: 24))
    }

    @Test func thePanelHoldsThePillAt48AndSlidesBackOnScreen() {
        let size = CGSize(width: 560, height: 660)
        let p = CGRect(x: 548, y: 100, width: 40, height: 112)
        let panel = OverlayPlacement.panel(size: size, around: p, margin: 48, screen: screen)
        #expect(panel.origin == CGPoint(x: 500, y: 52))
        #expect(OverlayPlacement.local(p, in: panel) == CGRect(x: 48, y: 500, width: 40, height: 112))
        let nearCorner = OverlayPlacement.panel(size: size, around: CGRect(x: 1390, y: 800, width: 40, height: 112), margin: 48, screen: screen)
        #expect(nearCorner.maxX == 1440 && nearCorner.maxY == 875)
    }

    @Test func cardsGrowUpFromThePillOrHangFromItsTop() {
        let panel = CGSize(width: 560, height: 660)
        let home = OverlayPlacement.grow(width: 440, cardHeight: 520, from: CGRect(x: 48, y: 500, width: 40, height: 112), panel: panel, margin: 48)
        #expect(home == .init(leading: 48, edge: 612, fromTop: false))
        // Near the right edge the card's x moves left by the overflow.
        let right = OverlayPlacement.grow(width: 440, cardHeight: 520, from: CGRect(x: 200, y: 500, width: 40, height: 112), panel: panel, margin: 48)
        #expect(right.leading == 72 && !right.fromTop)
        // Near the top of the screen there's no room above: it hangs down from the pill's top-left.
        let high = OverlayPlacement.grow(width: 440, cardHeight: 520, from: CGRect(x: 48, y: 60, width: 40, height: 112), panel: panel, margin: 48)
        #expect(high == .init(leading: 48, edge: 60, fromTop: true))
    }

    @Test func axFramesFlipToCocoa() {
        #expect(OverlayPlacement.cocoa(fromAX: CGRect(x: 10, y: 100, width: 50, height: 20), primaryHeight: 900) == CGRect(x: 10, y: 780, width: 50, height: 20))
    }
}

@Suite struct ErrorCardTests {
    @Test func audioProblemsShowTheMicAndTheRecording() {
        #expect(SottoError.nothingHeard.isAudio)
        #expect(SottoError.nothingHeard.fix?.fixTitle == "Check microphone")
        #expect(SottoError.nothingHeard.message.contains("Play the recording back"))
        #expect(SottoError.noMicrophone.isAudio)
        #expect(!SottoError.noAccessibility.isAudio)
        let model = SottoError("No model reachable", "x", actions: [.insertAsSpoken, .openModels])
        #expect(model.fix == .openModels && model.fix?.fixTitle == "Open model settings")
        let insert = SottoError.insertFailed(app: "Ghostty")
        #expect(insert.title == "Couldn't type into Ghostty" && insert.fix?.fixTitle == "Copy prompt")
    }
}

@Suite struct HistoryStatsTests {
    @Test func groupsDigitsTheSameOnEveryLocale() {
        #expect(HistoryStats.grouped(3980) == "3,980")
        #expect(HistoryStats.grouped(1_234_567) == "1,234,567")
        #expect(HistoryStats.grouped(42) == "42")
    }

    @Test func homeTotalsCountPromptsTermsWordsAndTimeSaved() {
        let d = Date(timeIntervalSince1970: 0)
        let long = Array(repeating: "word", count: 80).joined(separator: " ")
        let entries = [
            HistoryEntry(date: d, utterance: "make it moody", text: long, kind: .prompt, terms: [Fixtures.prompt.terms[0]]),
            HistoryEntry(date: d, utterance: "see you at five", text: "See you at five.", kind: .dictation),
            HistoryEntry(date: d, utterance: "", text: "", kind: .silent),
        ]
        let t = HistoryStats.totals(entries)
        #expect(t.prompts == 1 && t.terms == 1 && t.wordsSaid == 7)
        // 80 words typed at 40 wpm is 120 s; 3 spoken at 150 wpm is 1.2 s. Dictation saves 6 − 1.6 s.
        #expect(abs(t.secondsSaved - (120 - 1.2 + 6 - 1.6)) < 1e-9)
        typealias M = HistoryStats.Measure
        #expect(HistoryStats.duration(30) == [M(value: "0", unit: "min")])
        #expect(HistoryStats.duration(12 * 60) == [M(value: "12", unit: "min")])
        #expect(HistoryStats.duration(80 * 60) == [M(value: "1", unit: "h"), M(value: "20", unit: "min")])
        #expect(HistoryStats.duration(120 * 60) == [M(value: "2", unit: "h")])
        #expect(HistoryStats.count(1, "prompt") == [M(value: "1", unit: "prompt")])
        #expect(HistoryStats.count(3980, "word") == [M(value: "3,980", unit: "words")])
    }

    @Test func aRunOfSilentRecordingsIsOneRow() {
        let d = Date(timeIntervalSince1970: 0)
        let silent = { HistoryEntry(date: d, utterance: "", text: "", kind: .silent) }
        let said = HistoryEntry(date: d, utterance: "hi", text: "Hi.", kind: .dictation)
        let rows = HistoryRow.rows([silent(), silent(), silent(), said, silent()])
        #expect(rows.count == 3)
        if case .silent(_, let n) = rows[0] { #expect(n == 3) } else { Issue.record("expected a silent row") }
        #expect(rows[1] == .entry(said))
    }

    @Test func setUpShowsUntilTheRequiredTasksAreDone() {
        let fresh = SetupProgress(prompted: false, hasModel: true, readsGitHub: false, choseAgent: false)
        #expect(!fresh.complete && fresh.next == .talkToAgent && fresh.done == [.chooseModel])
        let almost = SetupProgress(prompted: true, hasModel: true, readsGitHub: false, choseAgent: true)
        #expect(almost.complete && almost.next == .connectGitHub) // GitHub is optional
    }

    @Test func settingsKeepNewFieldsAndReadOldOnes() throws {
        var s = AppSettings()
        s.appearance = .dark
        s.choseDefaultAgent = true
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        #expect(back == s)
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"hotkey":"fn"}"#.utf8))
        #expect(old.appearance == .system && !old.choseDefaultAgent)
    }

    @Test func agentsOfferOnlyModelsTheCompilerTellsApart() {
        #expect(AgentProfiles.format(.claudeCode) == "XML tags")
        #expect(AgentProfiles.models(.claudeCode).map(\.id) == ["claude-opus-5-5", "claude-sonnet-5-5", "claude-fable-5-2"])
        #expect(AgentProfiles.models(.geminiCLI).isEmpty)
        #expect(AgentProfiles.modelName("claude-opus-5-5", for: .claudeCode) == "Claude Opus 5.5")
        #expect(AgentProfiles.modelName(nil, for: .codex) == "GPT-6.2")
        #expect(AgentProfiles.modelName("gpt-6.3", for: .claudeCode) == "Claude")
    }
}

@Suite struct PromptLayoutTests {
    @Test func segmentsKeepThePromptAndNumberTermsInPromptOrder() {
        let prompt = Fixtures.prompt
        let segments = PromptSegments.split(prompt.prompt, terms: prompt.terms)
        #expect(segments.map(\.text).joined() == prompt.prompt)
        #expect(segments.first?.kind == .plain)
        #expect(segments.contains(.init(kind: .term(0), text: "global illumination")))
        #expect(PromptSegments.split("## Goal\nDone when:\n<task>", terms: []) == [.init(kind: .plain, text: "## Goal\nDone when:\n<task>")])
    }

    @Test func underlinesDrawInOneAfterAnother() {
        #expect(PromptLanding.underline(0, at: PromptLanding.start) == 0)
        #expect(PromptLanding.underline(0, at: PromptLanding.start + PromptLanding.underline) == 1)
        #expect(PromptLanding.underline(1, at: PromptLanding.start + PromptLanding.underline) == 0)
        #expect(PromptLanding.underline(1, at: PromptLanding.duration(terms: 2)) == 1)
    }
}

@Suite struct LogoTests {
    @Test func parsesPathData() {
        #expect(Logo.parse("M1 2H5V-3.5Q0 0 1 1Z") == [.move(.init(1, 2)), .line(.init(5, 2)), .line(.init(5, -3.5)),
                                                         .quad(.init(1, 1), control: .init(0, 0)), .close])
        #expect(Logo.parse("M0 0C1 2 3 4 5 6L7 8Z") == [.move(.init(0, 0)),
                                                        .cubic(.init(5, 6), control1: .init(1, 2), control2: .init(3, 4)),
                                                        .line(.init(7, 8)), .close])
    }

    @Test func quadsBecomeExactCubics() {
        #expect(Logo.cubics("M0 0Q3 3 6 0") == [.move(.init(0, 0)), .cubic(.init(6, 0), control1: .init(2, 2), control2: .init(4, 2))])
    }

    /// The ink extent of a path: its points, with each cubic sampled along its length.
    static func extent(_ d: String) -> (minX: Double, minY: Double, maxX: Double, maxY: Double) {
        var xs: [Double] = [], ys: [Double] = []
        var current = Logo.Point(0, 0)
        func add(_ p: Logo.Point) { xs.append(p.x); ys.append(p.y) }
        for segment in Logo.cubics(d) {
            switch segment {
            case .move(let p), .line(let p): current = p; add(p)
            case .cubic(let p, let c1, let c2):
                for k in 1...64 {
                    let t = Double(k) / 64, u = 1 - t
                    func at(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double {
                        u * u * u * a + 3 * u * u * t * b + 3 * u * t * t * c + t * t * t * d
                    }
                    add(Logo.Point(at(current.x, c1.x, c2.x, p.x), at(current.y, c1.y, c2.y, p.y)))
                }
                current = p
            case .quad, .close: break
            }
        }
        return (xs.min() ?? 0, ys.min() ?? 0, xs.max() ?? 0, ys.max() ?? 0)
    }

    static func closedContours(_ d: String) -> (moves: Int, closes: Int) {
        let segments = Logo.parse(d)
        return (segments.filter { if case .move = $0 { return true } else { return false } }.count,
                segments.filter { $0 == .close }.count)
    }

    /// Every path parses into closed contours (M/L/H/V/C/Z only) and fills the box design gives for it.
    @Test func pathsParseAndFitTheirBoxes() {
        let tolerance = 0.05
        func fits(_ d: String, x: Double, y: Double, width: Double, height: Double, tight: Bool) -> Bool {
            let e = Self.extent(d)
            let inside = e.minX >= x - tolerance && e.minY >= y - tolerance
                && e.maxX <= x + width + tolerance && e.maxY <= y + height + tolerance
            let fills = abs(e.minX - x) < tolerance && abs(e.minY - y) < tolerance
                && abs(e.maxX - (x + width)) < tolerance && abs(e.maxY - (y + height)) < tolerance
            return inside && (!tight || fills)
        }
        for d in [Logo.mark, Logo.markSmall, Logo.lockupMark, Logo.lockupMarkSmall, Logo.lockupWordmark] {
            #expect(!d.contains { "QqSsTtAa".contains($0) })
            let c = Self.closedContours(d)
            #expect(c.moves > 0 && c.moves == c.closes)
        }
        let box = Logo.markBox
        #expect(fits(Logo.mark, x: box.x, y: box.y, width: box.width, height: box.height, tight: true))
        #expect(fits(Logo.mark, x: 0, y: 0, width: 24, height: 24, tight: false))
        let small = Logo.markSmallBox
        // The menu bar crop is the small cut's ink box plus half a unit all round.
        #expect(fits(Logo.markSmall, x: small.x + 0.5, y: small.y + 0.5, width: small.width - 1, height: small.height - 1, tight: true))
        let lockup = Logo.lockup
        #expect(fits(Logo.lockupMark, x: 0, y: 0, width: lockup.width, height: lockup.height, tight: false))
        #expect(fits(Logo.lockupWordmark, x: 0, y: 0, width: lockup.width, height: lockup.height, tight: false))
        // The mark starts the lockup at x 0 and its tail is the lockup's lowest point; the wordmark ends it.
        #expect(abs(Self.extent(Logo.lockupMark).minX) < tolerance)
        #expect(abs(Self.extent(Logo.lockupMark).maxY - lockup.height) < tolerance)
        // The small cut shares the disc: the same left edge and top, and it stays inside the lockup.
        #expect(fits(Logo.lockupMarkSmall, x: 0, y: 0, width: lockup.width, height: lockup.height, tight: false))
        #expect(abs(Self.extent(Logo.lockupMarkSmall).minX) < tolerance)
        #expect(abs(Self.extent(Logo.lockupMarkSmall).minY - Self.extent(Logo.lockupMark).minY) < tolerance)
        #expect(abs(Self.extent(Logo.lockupWordmark).maxX - lockup.width) < tolerance)
        // s, o (two contours), the joined tt, o (two contours).
        #expect(Self.closedContours(Logo.lockupWordmark).moves == 6)
    }

    /// The generated geometry still matches design's files; rerun scripts/make-logo.py when this fails.
    @Test func generatedGeometryMatchesDesign() throws {
        let logo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../design/logo").standardized
        let lockup = try String(contentsOf: logo.appendingPathComponent("lockup-on-dark.svg"), encoding: .utf8)
        #expect(lockup.contains("d=\"\(Logo.lockupMark)\""))
        #expect(lockup.contains("d=\"\(Logo.lockupWordmark)\""))
        let mark = try String(contentsOf: logo.appendingPathComponent("mark-on-dark.svg"), encoding: .utf8)
        #expect(mark.contains("d=\"\(Logo.mark)\""))
        let menubar = try String(contentsOf: logo.appendingPathComponent("../icon/menubar/SottoTemplate.svg").standardized, encoding: .utf8)
        #expect(menubar.contains("d=\"\(Logo.markSmall)\""))
    }
}

@Suite struct TypedInTests {
    @Test func dictationRowsSayWhereTheyLanded() {
        let notes = AppContext(bundleId: "com.apple.Notes", name: "Notes")
        #expect(HistoryEntry(date: .now, utterance: "u", text: "t", kind: .dictation, app: notes).typedIn == "Typed in Notes")
        #expect(HistoryEntry(date: .now, utterance: "u", text: "t", kind: .prompt, app: notes).typedIn == nil)
        #expect(HistoryEntry(date: .now, utterance: "u", text: "t", kind: .dictation, app: AppContext(name: " ")).typedIn == nil)
        #expect(HistoryEntry(date: .now, utterance: "u", text: "t", kind: .dictation).typedIn == nil)
    }
}

@Suite struct MorphTimingTests {
    let morph = SpringCurve(duration: 0.42, bounce: 0.12)

    @Test func springMatchesSwiftUIsMapping() {
        #expect(morph.progress(at: 0) == 0)
        // Settles near 1, overshooting a little with bounce; critically damped never overshoots.
        #expect(abs(morph.progress(at: 2) - 1) < 1e-4)
        #expect((0..<400).map { morph.progress(at: Double($0) / 400) }.max()! > 1)
        let settle = SpringCurve(duration: 0.32, bounce: 0)
        #expect((0..<400).map { settle.progress(at: Double($0) / 400) }.allSatisfy { $0 <= 1 })
        #expect(settle.time(toReach: 0.5) < settle.time(toReach: 0.9))
    }

    @Test func pillToCardRevealsOnlyOnceTheCardContainsItsContent() {
        let plan = MorphTiming.plan(from: CGSize(width: 40, height: 112), to: CGSize(width: 440, height: 300),
                                    inset: 20, exit: 0.16, spring: morph)
        #expect(plan.containerDelay == 0)
        // By then the container is at least 420 wide, past the content's ink.
        #expect(40 + 400 * morph.progress(at: plan.revealDelay) >= 420)
        #expect(40 + 400 * morph.progress(at: plan.revealDelay - 0.01) < 420)
    }

    @Test func ridingCardArrivesAtEightyPercentWidthAndAlwaysFits() {
        let from = CGSize(width: 40, height: 112), to = CGSize(width: 440, height: 400)
        let plan = MorphTiming.plan(from: from, to: to, inset: 20, exit: 0.16, spring: morph, riding: true)
        let strict = MorphTiming.plan(from: from, to: to, inset: 20, exit: 0.16, spring: morph)
        // Earlier than waiting for the full width: the container is never long and empty.
        #expect(plan.revealDelay < strict.revealDelay)
        let w = { (t: Double) in 40 + 400 * morph.progress(at: t) }
        #expect(w(plan.revealDelay) / 440 >= MorphTiming.arrive)
        #expect(plan.revealDelay <= 0.16 || w(plan.revealDelay - 0.002) / 440 < MorphTiming.arrive)
        // Scaled by the container's width, the card is inside the container on every frame of the spring.
        for i in 0...600 {
            let p = morph.progress(at: Double(i) / 1000)
            let cw = 40 + 400 * p, ch = 112 + 288 * p
            let s = MorphTiming.ridingScale(container: cw, width: 440)
            #expect(440 * s <= cw + 1e-9)
            #expect(400 * s <= ch + 1e-9)
        }
        #expect(MorphTiming.ridingScale(container: 500, width: 440) == 1)
    }

    @Test func ridingNeverArrivesBeforeTheOldContentLeaves() {
        // The error card (380) becoming a card (440): already past 80%, so it waits only for the exit.
        let plan = MorphTiming.plan(from: CGSize(width: 380, height: 200), to: CGSize(width: 440, height: 300),
                                    inset: 20, exit: 0.16, spring: morph, riding: true)
        #expect(plan.containerDelay == 0)
        #expect(plan.revealDelay == 0.16)
    }

    @Test func collapseWaitsForTheContentToLeave() {
        let plan = MorphTiming.plan(from: CGSize(width: 440, height: 300), to: CGSize(width: 40, height: 112),
                                    inset: 10, exit: 0.16, spring: morph)
        #expect(plan.containerDelay == 0.16)
        #expect(plan.revealDelay == 0.16)
    }

    @Test func sizeCrossing() {
        #expect(MorphTiming.time(toReach: 30, from: 40, to: 112, spring: morph) == 0)
        let t = MorphTiming.time(toReach: 101, from: 40, to: 112, spring: morph)
        #expect(40 + 72 * morph.progress(at: t) >= 101)
    }
}

@Suite struct ImageCatalogTests {
    @Test func slotsAreDesignsSeventeenNames() {
        #expect(ImageCatalog.Slot.allCases.count == 17)
        #expect(ImageCatalog.Slot.onboardWelcome.rawValue == "onboard-1-welcome")
        #expect(ImageCatalog.Slot.emptyLexicon.rawValue == "empty-lexicon")
        #expect(ImageCatalog.Slot.agent(.geminiCLI) == .agentGemini)
        #expect(Set(AgentKind.allCases.map(ImageCatalog.Slot.agent)).count == AgentKind.allCases.count)
    }

    @Test func theUsersFileWinsThenTheBundled() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("images-\(UUID().uuidString)")
        let bundled = root.appendingPathComponent("bundled"), user = root.appendingPathComponent("user")
        for dir in [bundled, user] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        defer { try? fm.removeItem(at: root) }
        for name in ["plan.jpg", "setup-2-model.jpg", "empty-history.txt"] { try Data().write(to: bundled.appendingPathComponent(name)) }
        try Data().write(to: user.appendingPathComponent("Plan.HEIC"))
        let folders = [user, bundled, root.appendingPathComponent("missing")]
        #expect(ImageCatalog.url(for: .plan, in: folders)?.lastPathComponent == "Plan.HEIC")
        #expect(ImageCatalog.url(for: .setupModel, in: folders)?.lastPathComponent == "setup-2-model.jpg")
        #expect(ImageCatalog.url(for: .emptyHistory, in: folders) == nil)
    }
}

@Suite struct HistoryFormatTests {
    func prompt(_ agent: AgentKind, inserted: Bool = true, submitted: Bool = false, cwd: String? = "/Users/sam/code/pool-hall") -> HistoryEntry {
        HistoryEntry(date: .now, utterance: Array(repeating: "word", count: 42).joined(separator: " "),
                     text: Array(repeating: "w", count: 118).joined(separator: "\n"), kind: .prompt, cwd: cwd,
                     target: Target(agent: agent), submitted: submitted, inserted: inserted)
    }

    @Test func metaLineSaysWordsResultAgentAndRepo() {
        #expect(prompt(.claudeCode).metaLine == "42 → 118 words · inserted · Claude Code in pool-hall")
        #expect(prompt(.codex, submitted: true, cwd: nil).metaLine == "42 → 118 words · sent · Codex")
        #expect(prompt(.cursor, inserted: false).result == "not inserted")
        #expect(prompt(.codex, cwd: "/").repo == nil)
    }

    @Test func filterChipsFollowTheAgentsPromptedFor() {
        let dictation = HistoryEntry(date: .now, utterance: "a", text: "a", kind: .dictation)
        let entries = [prompt(.codex), prompt(.claudeCode), dictation, prompt(.codex)]
        #expect(HistoryFilter.chips(for: entries) == [.all, .prompts, .dictation, .agent(.claudeCode), .agent(.codex)])
        #expect(entries.filter(HistoryFilter.agent(.codex).matches).count == 2)
        #expect(entries.filter(HistoryFilter.dictation.matches) == [dictation])
        #expect(entries.filter(HistoryFilter.prompts.matches).count == 3)
        #expect(HistoryFilter.agent(.geminiCLI).title == "Gemini")
    }
}

@Suite struct IconSyncTests {
    /// SottoUI's icon set is design's generated file, byte for byte; rerun scripts/sync-icons.sh when this fails.
    @Test func iconSetMatchesDesign() throws {
        let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let ours = try Data(contentsOf: here.appendingPathComponent("../../Sources/SottoUI/Theme/SottoIcons.generated.swift").standardized)
        let design = try Data(contentsOf: here.appendingPathComponent("../../../../design/icons/swift/SottoIcons.generated.swift").standardized)
        #expect(ours == design)
    }
}

@Suite struct BrandIconCatalogTests {
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../../../design/brand-icons").standardized

    /// Every brand's file is design's, and its fit matches the table in SOURCE.md.
    @Test func filesAndFitsMatchDesign() throws {
        let source = try String(contentsOf: Self.folder.appendingPathComponent("SOURCE.md"), encoding: .utf8)
        for brand in BrandIconCatalog.Brand.allCases {
            #expect(FileManager.default.fileExists(atPath: Self.folder.appendingPathComponent(brand.file).path), "\(brand.file)")
            let row = source.components(separatedBy: "\n").first { $0.contains("`\(brand.file)`") }
            let fit = brand.fit == .full ? "| full |" : "| mark |"
            #expect(row?.replacingOccurrences(of: "  ", with: " ").contains(fit) == true, "\(brand.file) is \(fit)")
        }
    }

    @Test func agentsAndAppsMapToTheirBrands() {
        #expect(BrandIconCatalog.brand(for: .codex) == .codex)
        #expect(BrandIconCatalog.brand(for: .other) == nil)
        #expect(BrandIconCatalog.brand(forBundleId: "com.googlecode.iterm2") == .iterm2)
        #expect(BrandIconCatalog.brand(forBundleId: "com.apple.Terminal") == nil)
    }
}
