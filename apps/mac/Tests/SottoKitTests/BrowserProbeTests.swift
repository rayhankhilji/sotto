import Foundation
import Testing
@testable import SottoKit

/// A browser that answers after `delay`, counting how often it was asked.
private final class FakeBrowser: BrowserURLAsking, @unchecked Sendable {
    let answer: String?
    let delay: Duration
    private let lock = NSLock()
    private var _asked: [String] = []
    var asked: [String] { lock.withLock { _asked } }

    init(answer: String?, delay: Duration = .zero) {
        self.answer = answer
        self.delay = delay
    }

    func activeTabURL(bundleId: String, script: String) async -> String? {
        lock.withLock { _asked.append(script) }
        if delay > .zero { try? await Task.sleep(for: delay) }
        return answer
    }
}

@Suite struct BrowserPageProbeTests {
    let chrome = "com.google.Chrome"

    @Test func accessibilityWinsWithoutAskingTheBrowser() async {
        let browser = FakeBrowser(answer: "https://claude.ai/new")
        let r = await BrowserPageProbe.resolve(evidence: .url("https://chatgpt.com/"), title: "ChatGPT", bundleId: chrome, asking: browser)
        #expect(r.page == BrowserPage(url: "https://chatgpt.com/", title: "ChatGPT"))
        #expect(r.source == .accessibility)
        #expect(browser.asked.isEmpty)
    }

    @Test func aFreshChromeAsksByAppleEvents() async {
        let browser = FakeBrowser(answer: "https://claude.ai/new")
        let r = await BrowserPageProbe.resolve(evidence: .noWebArea(focusedRole: "AXGroup"), title: "Claude", bundleId: chrome, asking: browser)
        #expect(r.page.url == "https://claude.ai/new")
        #expect(r.source == .appleEvents)
        #expect(browser.asked == ["tell application id \"com.google.Chrome\" to get URL of active tab of front window"])
        let webArea = await BrowserPageProbe.resolve(evidence: .webArea, title: nil, bundleId: chrome, asking: browser)
        #expect(webArea.source == .appleEvents)
    }

    @Test func aSlowBrowserFallsBackToTheTitleOnTime() async {
        let browser = FakeBrowser(answer: "https://claude.ai/new", delay: .seconds(5))
        let start = ContinuousClock.now
        let r = await BrowserPageProbe.resolve(evidence: .webArea, title: "Claude", bundleId: chrome, asking: browser,
                                               timeout: .milliseconds(50))
        #expect(r == (BrowserPage(url: nil, title: "Claude"), .windowTitle))
        #expect(ContinuousClock.now - start < .seconds(1))
    }

    @Test func theAddressBarAndPasswordsNeverAsk() async {
        let browser = FakeBrowser(answer: "https://claude.ai/new")
        let bar = await BrowserPageProbe.resolve(evidence: .noWebArea(focusedRole: "AXTextField"), title: "Claude", bundleId: chrome, asking: browser)
        #expect(bar.source == .windowTitle)
        let secure = await BrowserPageProbe.resolve(evidence: .secure, title: "Claude", bundleId: chrome, asking: browser)
        #expect(secure.source == .windowTitle)
        #expect(browser.asked.isEmpty)
    }

    @Test func emptyOrMissingAnswersFallBack() async {
        for answer in [nil, ""] as [String?] {
            let r = await BrowserPageProbe.resolve(evidence: .webArea, title: "Docs", bundleId: chrome, asking: FakeBrowser(answer: answer))
            #expect(r.source == .windowTitle)
        }
    }

    @Test func scriptsPerFamily() {
        #expect(BrowserPageProbe.script(bundleId: "com.apple.Safari") == "tell application id \"com.apple.Safari\" to get URL of front document")
        #expect(BrowserPageProbe.script(bundleId: "company.thebrowser.Browser") ==
            "tell application id \"company.thebrowser.Browser\" to get URL of active tab of front window")
        #expect(BrowserPageProbe.script(bundleId: "com.brave.Browser")?.contains("active tab of front window") == true)
        #expect(BrowserPageProbe.script(bundleId: "org.mozilla.firefox") == nil)
        #expect(BrowserPageProbe.script(bundleId: "company.thebrowser.dia") == nil)
        #expect(BrowserPageProbe.script(bundleId: "com.apple.Notes") == nil)
        #expect(BrowserPageProbe.steps(evidence: .webArea, bundleId: "org.mozilla.firefox") == [.windowTitle])
    }

    @Test func onlyChromiumGetsEnhancedUserInterface() {
        #expect(BrowserPageProbe.accessibilityAttributes(bundleId: chrome) == ["AXManualAccessibility", "AXEnhancedUserInterface"])
        #expect(BrowserPageProbe.accessibilityAttributes(bundleId: "com.microsoft.VSCode") == ["AXManualAccessibility"])
        #expect(BrowserPageProbe.accessibilityAttributes(bundleId: "com.apple.Safari").isEmpty)
        #expect(BrowserPageProbe.accessibilityAttributes(bundleId: nil).isEmpty)
    }

    /// Every browser the routing knows is in exactly one family, so none is skipped.
    @Test func everyKnownBrowserHasAFamily() {
        for id in TargetCatalog.browsers.keys { #expect(BrowserPageProbe.family(bundleId: id) != nil, "\(id)") }
    }

    @Test func deadlineReturnsTheFasterResult() async {
        let fast = await Deadline.first(within: .seconds(2)) { 7 }
        #expect(fast == 7)
        let slow: Int? = await Deadline.first(within: .milliseconds(20)) {
            try? await Task.sleep(for: .seconds(5))
            return 7
        }
        #expect(slow == nil)
    }
}

@Suite struct SessionRefineTests {
    let chrome = Situation(app: AppContext(bundleId: "com.google.Chrome", name: "Chrome"), cwd: nil, route: .dictate)
    let claude = Situation(app: AppContext(bundleId: "com.google.Chrome", name: "Chrome", agent: .claudeCode), cwd: nil,
                           route: .compile(Target(agent: .claudeCode)))

    @Test func aTabAddressArrivingWhileListeningTurnsDictationIntoAPrompt() {
        var s = DictationSession(idPrefix: "t")
        #expect(s.handle(.startHold(chrome)) == [.startCapture])
        #expect(s.handle(.refine(claude, session: s.session)) == [.gatherContext(claude)])
        #expect(s.situation == claude)
        _ = s.handle(.finishSpeaking)
        #expect(s.handle(.transcribed("add dark mode")).first ==
            .compile(requestId: "t-1", utterance: "add dark mode", target: Target(agent: .claudeCode), mode: .compile, answers: [:]))
    }

    @Test func lateOrStaleRefinementsAreIgnored() {
        var s = DictationSession(idPrefix: "t")
        _ = s.handle(.startHold(chrome))
        let first = s.session
        _ = s.handle(.finishSpeaking)
        #expect(s.handle(.refine(claude, session: first)).isEmpty)
        #expect(s.situation == chrome)
        _ = s.handle(.cancel)
        _ = s.handle(.startHold(chrome))
        #expect(s.handle(.refine(claude, session: first)).isEmpty)
        #expect(s.handle(.refine(chrome, session: s.session)).isEmpty)
    }
}
