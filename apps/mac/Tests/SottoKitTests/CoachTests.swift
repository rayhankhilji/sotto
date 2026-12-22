import Foundation
import Testing
@testable import SottoKit

/// The prompt coach (`PromptCoach`, `CoachSurface`, `SwapStrategy`, `CoachPlacement`, `CoachMotion`): when it asks,
/// where it may look, what it does with stale answers, when Tab and Esc are its own, how it swaps, and where it sits.
@Suite struct CoachTests {
    static let target = Target(agent: .claudeCode)
    static let eight = "make the cards stop jumping around when the images load"
    static let suggestion = PromptSuggestion(worth: true, prompt: "Fix the layout shift (CLS) when card images load: reserve each image's box.",
                                             upgrades: [VocabularyUpgrade(said: "jumping around", term: "layout shift (CLS)",
                                                                          why: "Content moving after it first appears.")],
                                             gist: "Names the layout shift and says how to stop it", timings: Timings(totalMs: 900))

    /// A coach that's on, with the user's last keystroke at `t = 0`.
    static func coach() -> PromptCoach {
        var c = PromptCoach(enabled: true)
        _ = c.handle(.keystroke(at: 0))
        return c
    }

    /// Typing, then a pause long enough: the request it sends.
    static func ask(_ c: inout PromptCoach, _ text: String = eight, at t: Double = 2) -> PromptCoach.Request? {
        _ = c.handle(.keystroke(at: t - 1.3))
        let effects = c.handle(.paused(text: text, target: target, at: t))
        for case .request(let r) in effects { return r }
        return nil
    }

    // MARK: Trigger gating

    @Test func asksAfterAPauseOfEightWordsOrMore() {
        var c = Self.coach()
        #expect(c.gate("make the cards stop jumping around please", at: 2) == .tooShort) // seven words
        #expect(c.gate(Self.eight, at: 1.1) == .tooSoon)
        #expect(c.gate(Self.eight, at: 1.2) == .ask)
        #expect(c.gate(String(repeating: "word ", count: 2000), at: 2) == .tooLong)
        // Punctuation and stray symbols aren't words.
        #expect(c.gate("fix it - - - - - - - now", at: 2) == .tooShort)
        let effects = c.handle(.paused(text: Self.eight, target: Self.target, at: 2))
        guard case .request(let r) = effects.first else { Issue.record("expected a request"); return }
        #expect(r.text == Self.eight && r.target == Self.target && r.id == "coach-1")
        #expect(effects.last == .thinkingTimer(requestId: r.id, after: 0.3))
        #expect(c.phase == .waiting(r))
        // One request at a time.
        #expect(c.gate(Self.eight + " again", at: 5) == .busy)
    }

    @Test func aKeystrokeDuringThePauseResetsIt() {
        var c = Self.coach()
        _ = c.handle(.keystroke(at: 1.0))
        #expect(c.handle(.paused(text: Self.eight, target: Self.target, at: 1.5)).isEmpty)
        #expect(c.phase == .idle)
        #expect(!c.handle(.paused(text: Self.eight, target: Self.target, at: 2.2)).isEmpty)
    }

    @Test func onlyAskesAgainOnceTheTextChanged() throws {
        var c = Self.coach()
        let r = try #require(Self.ask(&c))
        _ = c.handle(.result(requestId: r.id, Self.suggestion))
        _ = c.handle(.keystroke(at: 3)) // collapses the panel
        #expect(c.gate(Self.eight, at: 5) == .unchanged)
        // Same words, different spacing: still the same text.
        #expect(c.gate(Self.eight.replacingOccurrences(of: " ", with: "  ") + "\n", at: 5) == .unchanged)
        #expect(c.gate(Self.eight + " on mobile", at: 5) == .ask)
    }

    @Test func neverCoachesWhatItJustSwappedIn() throws {
        var c = Self.coach()
        let r = try #require(Self.ask(&c))
        _ = c.handle(.result(requestId: r.id, Self.suggestion))
        _ = c.handle(.tab)
        _ = c.handle(.swapFinished(requestId: r.id, landed: true))
        _ = c.handle(.settled)
        #expect(c.gate(Self.suggestion.prompt, at: 9) == .ours)
    }

    @Test func neverCoachesAVoicePromptSottoInserted() {
        var c = Self.coach()
        let voice = "Add volumetric lighting to the pool hall lamps so they cast visible beams."
        _ = c.handle(.inserted(text: voice))
        #expect(c.gate(voice, at: 3) == .ours)
        #expect(c.handle(.paused(text: voice, target: Self.target, at: 3)).isEmpty)
    }

    @Test func escSuppressesTheSameTextButNotTheNext() throws {
        var c = Self.coach()
        let r = try #require(Self.ask(&c))
        _ = c.handle(.result(requestId: r.id, Self.suggestion))
        #expect(c.takes(.escape, focusInField: true))
        #expect(c.handle(.escape).isEmpty)
        #expect(c.phase == .idle && c.exit == .dismissed)
        #expect(c.gate(Self.eight, at: 9) == .dismissed)
        #expect(c.gate(Self.eight + " on mobile", at: 9) == .ask)
    }

    @Test func typingBackToAnEarlierTextShowsTheCachedAnswerWithoutAsking() throws {
        var c = Self.coach()
        let a = try #require(Self.ask(&c, at: 2))
        _ = c.handle(.result(requestId: a.id, Self.suggestion))
        let other = Self.eight + " on the gallery page"
        let b = try #require(Self.ask(&c, other, at: 6))
        _ = c.handle(.result(requestId: b.id, PromptSuggestion(worth: false, prompt: "", gist: "", timings: Timings(totalMs: 1))))
        #expect(c.phase == .idle && c.exit == .quiet)
        // Back to the first text: the panel opens on the earlier answer, no request.
        _ = c.handle(.keystroke(at: 8))
        #expect(c.gate(Self.eight, at: 10) == .cached)
        #expect(c.handle(.paused(text: Self.eight, target: Self.target, at: 10)).isEmpty)
        #expect(c.phase.suggestion == Self.suggestion)
    }

    // MARK: Stale answers and cancelling

    @Test func typingCancelsTheRequestInFlight() throws {
        var c = Self.coach()
        let r = try #require(Self.ask(&c))
        _ = c.handle(.thinkingDue(requestId: r.id))
        #expect(c.phase == .thinking(r))
        #expect(c.handle(.keystroke(at: 2.4)) == [.cancel(requestId: r.id)])
        #expect(c.phase == .idle && c.exit == .typing)
        // Its answer arrives anyway: dropped, and not cached.
        #expect(c.handle(.partial(requestId: r.id, prompt: "Fix the")).isEmpty)
        #expect(c.handle(.result(requestId: r.id, Self.suggestion)).isEmpty)
        #expect(c.phase == .idle)
        #expect(c.gate(Self.eight + " now", at: 9) == .ask)
    }

    @Test func onlyTheNewestRequestIsHeard() throws {
        var c = Self.coach()
        let a = try #require(Self.ask(&c, at: 2))
        _ = c.handle(.keystroke(at: 2.5))
        let b = try #require(Self.ask(&c, Self.eight + " today", at: 5))
        #expect(a.id != b.id)
        _ = c.handle(.thinkingDue(requestId: a.id))
        #expect(c.phase == .waiting(b))
        _ = c.handle(.partial(requestId: a.id, prompt: "old"))
        _ = c.handle(.result(requestId: a.id, Self.suggestion))
        #expect(c.phase == .waiting(b))
        _ = c.handle(.partial(requestId: b.id, prompt: "Fix the layout"))
        #expect(c.phase == .streaming(b, preview: "Fix the layout"))
        _ = c.handle(.result(requestId: b.id, Self.suggestion))
        #expect(c.phase == .ready(b, Self.suggestion))
    }

    @Test func notWorthItShowsNothing() throws {
        var c = Self.coach()
        let r = try #require(Self.ask(&c))
        _ = c.handle(.thinkingDue(requestId: r.id))
        _ = c.handle(.result(requestId: r.id, PromptSuggestion(worth: false, prompt: "anything", gist: "", timings: Timings(totalMs: 3))))
        #expect(c.phase == .idle && c.exit == .quiet)
        // Worth it but empty is nothing too.
        var d = Self.coach()
        let s = try #require(Self.ask(&d))
        _ = d.handle(.result(requestId: s.id, PromptSuggestion(worth: true, prompt: "  \n", gist: "x", timings: Timings(totalMs: 3))))
        #expect(d.phase == .idle)
    }

    @Test func errorsRetractSilentlyWithOneLogLineAndNoText() throws {
        var c = Self.coach()
        let r = try #require(Self.ask(&c))
        _ = c.handle(.thinkingDue(requestId: r.id))
        let effects = c.handle(.failed(requestId: r.id, .offline))
        #expect(effects == [.log("prompt.suggest failed: offline")])
        #expect(c.phase == .idle && c.exit == .quiet)
        for case .log(let line) in effects { #expect(!line.contains("cards")) }
        #expect(c.handle(.failed(requestId: "coach-99", .other)).isEmpty)
    }

    @Test func focusLeavingRetractsAndCancels() throws {
        var c = Self.coach()
        let r = try #require(Self.ask(&c))
        #expect(c.handle(.retract) == [.cancel(requestId: r.id)])
        #expect(c.phase == .idle && c.exit == .dismissed)
        #expect(c.handle(.retract).isEmpty)
    }

    // MARK: Tab and Esc

    @Test func tabIsTakenOnlyWhileReadyAndFocusedInTheField() throws {
        var c = Self.coach()
        let asked = Locked(0)
        func focus(_ answer: Bool) -> Bool {
            asked.mutate { $0 += 1 }
            return answer
        }
        // Each answer is taken before #expect, whose expansion would evaluate the autoclosure itself.
        let idle = c.takes(.tab, focusInField: focus(true))
        let r = try #require(Self.ask(&c))
        let waiting = c.takes(.tab, focusInField: focus(true))
        _ = c.handle(.thinkingDue(requestId: r.id))
        _ = c.handle(.partial(requestId: r.id, prompt: "Fix"))
        let streaming = c.takes(.tab, focusInField: focus(true)) // Swap waits for the result
        #expect(!idle && !waiting && !streaming)
        #expect(asked.value == 0) // focus is only asked about when it matters
        _ = c.handle(.result(requestId: r.id, Self.suggestion))
        let focused = c.takes(.tab, focusInField: focus(true)), elsewhere = c.takes(.tab, focusInField: focus(false))
        #expect(focused && !elsewhere)
        #expect(asked.value == 2)
        _ = c.handle(.setEnabled(false))
        #expect(!c.takes(.tab, focusInField: true))
    }

    @Test func escIsTakenOnlyWhileSomethingShows() throws {
        var c = Self.coach()
        #expect(!c.takes(.escape, focusInField: true))
        let r = try #require(Self.ask(&c))
        #expect(!c.takes(.escape, focusInField: true)) // waiting: nothing on screen yet
        _ = c.handle(.thinkingDue(requestId: r.id))
        #expect(c.takes(.escape, focusInField: false))
        #expect(c.handle(.escape) == [.cancel(requestId: r.id)])
        #expect(!c.takes(.escape, focusInField: true))
    }

    // MARK: Swapping

    @Test func tabSwapsThenChecksThenFolds() throws {
        var c = Self.coach()
        let r = try #require(Self.ask(&c))
        _ = c.handle(.result(requestId: r.id, Self.suggestion))
        #expect(c.handle(.tab) == [.swap(requestId: r.id, text: Self.suggestion.prompt)])
        #expect(c.phase == .swapping(r, Self.suggestion))
        // The keys Sotto posts to paste are filtered by the app; a real one mid-swap changes nothing either.
        #expect(c.handle(.keystroke(at: 3)).isEmpty)
        #expect(c.handle(.tab).isEmpty)
        #expect(c.handle(.retract).isEmpty)
        #expect(c.handle(.swapFinished(requestId: "coach-0", landed: true)).isEmpty)
        #expect(c.handle(.swapFinished(requestId: r.id, landed: true)) == [.settleTimer(after: 0.9)])
        #expect(c.phase == .swapped(r, Self.suggestion))
        _ = c.handle(.settled)
        #expect(c.phase == .idle && c.exit == .done)
    }

    @Test func aSwapThatDidNotLandCopiesInstead() throws {
        var c = Self.coach()
        let r = try #require(Self.ask(&c))
        _ = c.handle(.result(requestId: r.id, Self.suggestion))
        _ = c.handle(.tab)
        let effects = c.handle(.swapFinished(requestId: r.id, landed: false))
        #expect(effects == [.copy(Self.suggestion.prompt), .settleTimer(after: 2.4), .log("swap not confirmed; copied instead")])
        #expect(c.phase == .copied(r, Self.suggestion))
        // Typing on dismisses the note.
        _ = c.handle(.keystroke(at: 4))
        #expect(c.phase == .idle && c.exit == .done)
    }

    @Test func swapStrategyFollowsTheField() {
        #expect(SwapStrategy.plan(settable: true, inWebArea: false) == [.setValue, .selectAllAndPaste])
        #expect(SwapStrategy.plan(settable: true, inWebArea: true) == [.selectAllAndPaste])
        #expect(SwapStrategy.plan(settable: false, inWebArea: false) == [.selectAllAndPaste])
        #expect(SwapStrategy.plan(settable: false, inWebArea: true) == [.selectAllAndPaste])
    }

    @Test func aSwapLandsWhenTheWordsReadBack() {
        let prompt = "## Goal\nFix the layout shift.\n\n- Reserve each image's box"
        #expect(SwapCheck.landed(expected: prompt, actual: prompt))
        // A rich-text composer turns newlines into paragraphs and drops the trailing ones.
        #expect(SwapCheck.landed(expected: prompt, actual: "## Goal Fix the layout shift.\n- Reserve each image's box\n"))
        #expect(!SwapCheck.landed(expected: prompt, actual: "make the cards stop jumping"))
        #expect(!SwapCheck.landed(expected: prompt, actual: prompt + " and also"))
        #expect(!SwapCheck.landed(expected: prompt, actual: nil))
    }

    // MARK: Off

    @Test func turningItOffStopsEverythingAtOnce() throws {
        var c = Self.coach()
        let r = try #require(Self.ask(&c))
        _ = c.handle(.thinkingDue(requestId: r.id))
        #expect(c.handle(.setEnabled(false)) == [.cancel(requestId: r.id)])
        #expect(c.phase == .idle && !c.enabled)
        #expect(c.gate(Self.eight + " more", at: 20) == .off)
        #expect(c.handle(.paused(text: Self.eight + " more", target: Self.target, at: 20)).isEmpty)
        #expect(!c.takes(.escape, focusInField: true))
        _ = c.handle(.setEnabled(true))
        #expect(c.gate(Self.eight + " more", at: 20) == .ask)
    }

    @Test func runsOnlyWhenEverythingAllows() {
        var s = AppSettings(onboardingComplete: true)
        #expect(s.suggestAsYouType) // on by default
        #expect(PromptCoach.shouldRun(s, accessibility: true, paused: false, engineServes: true))
        #expect(!PromptCoach.shouldRun(s, accessibility: false, paused: false, engineServes: true))
        #expect(!PromptCoach.shouldRun(s, accessibility: true, paused: true, engineServes: true))
        #expect(!PromptCoach.shouldRun(s, accessibility: true, paused: false, engineServes: false))
        s.suggestAsYouType = false
        #expect(!PromptCoach.shouldRun(s, accessibility: true, paused: false, engineServes: true))
        #expect(!PromptCoach.shouldRun(AppSettings(onboardingComplete: false), accessibility: true, paused: false, engineServes: true))
    }

    @Test func theSettingSurvivesOlderSettingsFiles() throws {
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"onboardingComplete":true}"#.utf8))
        #expect(old.suggestAsYouType)
        var off = AppSettings()
        off.suggestAsYouType = false
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(off)).suggestAsYouType == false)
    }

    @Test func failuresAreSortedByWhatTheyMeanForTheCoach() {
        typealias K = PromptCoach.FailureKind
        #expect(K(.rpc(.init(code: JSONRPC.ErrorObject.methodNotFound, message: "Method not found"))) == .unsupported)
        #expect(K(.rpc(.init(code: -32001, message: "no model"))) == .other)
        #expect(K(.timeout(method: "prompt.suggest", seconds: 30)) == .timeout)
        #expect(K(.stopped) == .offline)
        #expect(K(.exited(status: 1, stderr: nil)) == .offline)
        #expect(K(.badResponse(method: "prompt.suggest", detail: "")) == .other)
    }
}

/// Where the coach may read: AI agent inputs only, never a password, a terminal or code.
@Suite struct CoachSurfaceTests {
    static let text = CoachSurface.Field(role: "AXTextArea")
    static let web = CoachSurface.Field(role: "AXTextArea", inWebArea: true)

    static func judge(_ bundleId: String?, focus: EditorFocus = .unknown, page: BrowserPage? = nil,
                      field: CoachSurface.Field = text, override: RouteOverride? = nil) -> CoachSurface.Verdict {
        CoachSurface.judge(bundleId: bundleId, focus: focus, page: page, field: field, override: override)
    }

    @Test func agentAppsAndAgentPagesAreWatched() throws {
        let claude = try #require(TargetCatalog.app(bundleId: "com.anthropic.claudefordesktop"))
        #expect(Self.judge("com.anthropic.claudefordesktop") == .watch(claude.target))
        #expect(Self.judge("com.anthropic.claudefordesktop", focus: .chat, field: Self.web) == .watch(claude.target))
        let chatgpt = BrowserPage(url: "https://chatgpt.com/c/123", title: "ChatGPT")
        #expect(Self.judge("com.google.Chrome", page: chatgpt, field: Self.web) == .watch(try #require(TargetCatalog.web(chatgpt)).target))
        let code = BrowserPage(url: "https://claude.ai/code/session_1", title: "Claude Code")
        #expect(Self.judge("com.apple.Safari", page: code, field: Self.web) == .watch(try #require(TargetCatalog.web(code)).target))
        let vscode = try #require(TargetCatalog.app(bundleId: "com.microsoft.VSCode"))
        #expect(Self.judge("com.microsoft.VSCode", focus: .chat) == .watch(vscode.target))
    }

    @Test func passwordFieldsAreNeverRead() {
        for bundle in ["com.anthropic.claudefordesktop", "com.google.Chrome", "com.microsoft.VSCode", "com.apple.Notes"] {
            let page = BrowserPage(url: "https://chatgpt.com/", title: "ChatGPT")
            #expect(Self.judge(bundle, focus: .chat, page: page,
                               field: CoachSurface.Field(role: "AXTextField", subrole: "AXSecureTextField", inWebArea: true)) == .skip(.secure))
            #expect(Self.judge(bundle, focus: .chat, page: page, field: CoachSurface.Field(role: "AXSecureTextField", inWebArea: true))
                    == .skip(.secure))
        }
    }

    @Test func terminalsAreLeftOut() {
        for bundle in ["com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "com.github.wez.wezterm"] {
            #expect(Self.judge(bundle) == .skip(.terminal), "\(bundle)")
            #expect(!CoachSurface.mightWatch(bundleId: bundle))
        }
        #expect(Self.judge("com.microsoft.VSCode", focus: .terminal) == .skip(.terminal))
    }

    @Test func codeAndUnlabelledEditorFieldsAreLeftOut() {
        #expect(Self.judge("com.microsoft.VSCode", focus: .codeEditor) == .skip(.code))
        #expect(Self.judge("com.microsoft.VSCode", focus: .unknown) == .skip(.code))
        #expect(Self.judge("com.anthropic.claudefordesktop", focus: .codeEditor) == .skip(.code))
    }

    @Test func nonAgentAppsAndPagesAreNeverWatched() {
        #expect(Self.judge("com.apple.Notes") == .skip(.notAgent))
        #expect(Self.judge(nil) == .skip(.notAgent))
        #expect(!CoachSurface.mightWatch(bundleId: "com.apple.Notes"))
        // "Always prompt" makes speech compile there, but the coach only reads surfaces Sotto recognises.
        #expect(Self.judge("com.apple.Notes", override: .alwaysPrompt) == .skip(.notAgent))
        #expect(Self.judge("com.anthropic.claudefordesktop", override: .alwaysDictate) == .skip(.dictateRule))
        #expect(Self.judge("com.google.Chrome", page: BrowserPage(url: "https://mail.google.com/", title: "Inbox"), field: Self.web)
                == .skip(.notAgent))
        // The address bar of an agent's tab is the browser's, not the agent's.
        #expect(Self.judge("com.google.Chrome", page: BrowserPage(url: "https://chatgpt.com/", title: "ChatGPT"),
                           field: CoachSurface.Field(role: "AXTextField")) == .skip(.browserChrome))
    }

    @Test func onlyTextInputsAreRead() {
        for role in ["AXButton", "AXWebArea", "AXGroup", "AXList", "AXWindow"] {
            #expect(Self.judge("com.anthropic.claudefordesktop", field: CoachSurface.Field(role: role)) == .skip(.notText))
        }
        #expect(Self.judge("com.anthropic.claudefordesktop", field: CoachSurface.Field(role: nil)) == .skip(.notText))
        #expect(CoachSurface.mightWatch(bundleId: "com.google.Chrome") && CoachSurface.mightWatch(bundleId: "com.anthropic.claudefordesktop"))
    }

    @Test func textHashesAreStableAndKeepNoWords() {
        #expect(TextHash("a  b\nc") == TextHash(" a b c "))
        #expect(TextHash("a b c") != TextHash("a b d"))
        #expect(TextHash("").description == "cbf29ce484222325")
        #expect(TextHash.words("one, two — three 4") == 4)
    }
}

/// Where the coach sits and how it moves.
@Suite struct CoachPlacementTests {
    static let screens = [CGRect(x: 0, y: 0, width: 1024, height: 640), CGRect(x: 0, y: 25, width: 1280, height: 775),
                          CGRect(x: 0, y: 80, width: 1440, height: 795), CGRect(x: 0, y: 0, width: 1728, height: 1079),
                          CGRect(x: 2560, y: 0, width: 2560, height: 1415)]

    @Test func everyCornerStaysOnScreenAndClearOfTheVoiceOverlay() {
        for visible in Self.screens {
            let voice = CoachPlacement.voiceZone(visible)
            for corner in ScreenCorner.allCases {
                for icon in [false, true] {
                    let layout = CoachPlacement.layout(corner: corner, visible: visible, iconShown: icon)
                    let window = layout.window
                    #expect(visible.contains(window), "\(corner) on \(visible) is off screen: \(window)")
                    #expect(!window.intersects(voice), "\(corner) on \(visible) meets the voice overlay")
                    #expect(layout.maxSize.width >= CoachMotion.panelMinWidth && layout.maxSize.height >= CoachMotion.panelMinHeight)
                    // The pill, the smallest shape, sits at the anchor in the corner.
                    let pill = layout.frame(CoachMotion.pill)
                    #expect(window.contains(pill))
                    let gap = Double(abs((corner.isLeft ? pill.minX : pill.maxX) - (corner.isLeft ? visible.minX : visible.maxX)))
                    #expect(abs(gap - CoachMotion.inset) < 0.001)
                }
            }
        }
    }

    @Test func itGrowsFromThePinnedCornerTowardTheMiddle() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        for corner in ScreenCorner.allCases {
            let layout = CoachPlacement.layout(corner: corner, visible: visible, iconShown: false)
            let small = layout.frame(CoachMotion.pill), big = layout.frame(CGSize(width: 300, height: 200))
            let pinned = { (r: CGRect) in CGPoint(x: corner.isLeft ? r.minX : r.maxX, y: corner.isBottom ? r.minY : r.maxY) }
            #expect(pinned(small) == layout.anchor && pinned(big) == layout.anchor)
            #expect(abs(big.midX - visible.midX) < abs(small.midX - visible.midX))
            #expect(abs(big.midY - visible.midY) < abs(small.midY - visible.midY))
        }
    }

    @Test func itSitsBesideTheCornerIconNotUnderIt() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        for corner in ScreenCorner.allCases {
            let icon = CornerDock.frame(corner, in: visible)
            let layout = CoachPlacement.layout(corner: corner, visible: visible, iconShown: true)
            #expect(!layout.frame(CoachMotion.pill).intersects(icon))
            #expect(!layout.window.intersects(icon))
        }
    }

    @Test func motionUsesTheWillowCurves() {
        #expect(CoachMotion.liquify == TimingCurve(0, 0, 0.3, 1, duration: 0.8))
        #expect(abs(CoachMotion.contentShare - 0.375) < 1e-9)
        #expect(CoachMotion.contentScale == 0.98)
        #expect(CoachMotion.radius == 12 && CoachMotion.pillHeight == 34.5)
        #expect(CoachMotion.contentOpacity(at: 0.29) == 0 && CoachMotion.contentOpacity(at: 0.8) == 1)
        let mid = CoachMotion.liquifying(from: CoachMotion.pill, to: CGSize(width: 380, height: 300), at: 0.3)
        #expect(mid.width > 56 && mid.width < 380 && mid.height > 34.5 && mid.height < 300)
        // Fast at the start, like the pill's stretch: half-way in a quarter of the time, two thirds by the content.
        #expect(CoachMotion.liquify.progress(at: 0.2) > 0.5)
        #expect(CoachMotion.liquify.progress(at: CoachMotion.contentDelay) > 0.66)
        #expect(CoachMotion.dismissGone == OverlayMotion.cardGone)
        #expect(abs(CoachMotion.foldGone - 0.86) < 0.001)
        #expect(CoachMotion.panelHeight(content: 90, limit: 400) == 148 && CoachMotion.panelHeight(content: 900, limit: 400) == 400)
    }
}
