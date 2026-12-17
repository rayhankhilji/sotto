import Foundation

/// How prompt mode learns which page a browser shows, so claude.ai compiles and a Google Doc dictates.
///
/// 1. Accessibility: the `AXURL` of the focused element's `AXWebArea`. Safari and Firefox always expose it.
///    Chromium browsers build their web accessibility tree only once an assistive app asks, so Sotto sets
///    `AXManualAccessibility` and `AXEnhancedUserInterface` on them when they come to the front
///    (`accessibilityAttributes(bundleId:)`).
/// 2. Apple Events: the browser's own answer for the active tab (`script(bundleId:)`), off the main thread
///    and bounded by `appleEventsTimeout`. macOS asks once per browser, on the first press there.
/// 3. The window title, which the routing rules read when there is no address.
public enum BrowserPageProbe {
    public enum Family: Sendable, Equatable { case chromium, safari, firefox }

    /// Where the address came from.
    public enum Source: Sendable, Equatable { case accessibility, appleEvents, windowTitle }

    /// What Accessibility found under the focused element.
    public enum Evidence: Sendable, Equatable {
        /// The page's address.
        case url(String)
        /// A web area without an address: the tree is there but incomplete.
        case webArea
        /// No web area above the focused element. `role` is the focused element's role: a text field means the
        /// browser's own chrome (address bar, find bar), where speech is dictation.
        case noWebArea(focusedRole: String?)
        /// A password field: nothing more is read.
        case secure
    }

    public static let chromium: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.dev", "com.google.Chrome.canary",
        "org.chromium.Chromium", "company.thebrowser.Browser", "company.thebrowser.dia", "com.brave.Browser",
        "com.brave.Browser.beta", "com.brave.Browser.nightly", "com.microsoft.edgemac", "com.microsoft.edgemac.Beta",
        "com.microsoft.edgemac.Dev", "com.microsoft.edgemac.Canary", "com.vivaldi.Vivaldi", "com.operasoftware.Opera",
        "com.openai.atlas", "ai.perplexity.comet",
    ]
    /// WebKit browsers (Orion is WebKit too).
    public static let safari: Set<String> = ["com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.kagi.kagimacOS"]
    public static let firefox: Set<String> = ["org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "org.mozilla.nightly", "app.zen-browser.zen"]

    /// Electron apps: Chromium underneath, with the same lazy tree, switched on by `AXManualAccessibility` alone.
    public static let electron: Set<String> = [
        "com.todesktop.230313mzl4w4u92", "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "com.vscodium",
        "com.exafunction.windsurf", "com.exafunction.windsurfNext", "com.anthropic.claudefordesktop", "com.linear",
        "com.tinyspeck.slackmacgap", "notion.id",
        // Multi-model agent apps whose composer's model picker `ModelPicker` reads: T3 Code and paradev.
        "com.t3tools.t3code", "com.superset.desktop",
    ]

    /// Browsers not known to answer the family's address script (Dia has no scripting dictionary; Atlas, Comet
    /// and Orion haven't been checked), so their window title decides.
    static let unscriptable: Set<String> = ["company.thebrowser.dia", "com.openai.atlas", "ai.perplexity.comet", "com.kagi.kagimacOS"]

    /// How long a press waits for the browser's Apple Event answer before the window title decides. The
    /// session is already listening, so an answer only refines what it will do with the words.
    public static let appleEventsTimeout: Duration = .milliseconds(800)

    public static func family(bundleId: String?) -> Family? {
        guard let id = bundleId else { return nil }
        if chromium.contains(id) { return .chromium }
        if safari.contains(id) { return .safari }
        if firefox.contains(id) { return .firefox }
        return nil
    }

    /// The attributes that make an app build its accessibility tree, set to true once per process.
    /// `AXEnhancedUserInterface` can break window-move animations, so it goes to browsers only (and is reset
    /// when Sotto quits); Electron apps take `AXManualAccessibility`, which has no side effects.
    public static func accessibilityAttributes(bundleId: String?) -> [String] {
        guard let id = bundleId else { return [] }
        if chromium.contains(id) { return ["AXManualAccessibility", "AXEnhancedUserInterface"] }
        if electron.contains(id) { return ["AXManualAccessibility"] }
        return []
    }

    /// The AppleScript that returns the active tab's address, addressed by bundle id so a renamed app still
    /// answers. Nil for browsers that can't be asked (Firefox has no scripting dictionary).
    public static func script(bundleId: String?) -> String? {
        guard let id = bundleId, !unscriptable.contains(id) else { return nil }
        switch family(bundleId: id) {
        case .chromium: return "tell application id \"\(id)\" to get URL of active tab of front window"
        case .safari: return "tell application id \"\(id)\" to get URL of front document"
        case .firefox, nil: return nil
        }
    }

    /// The steps to try, in order.
    public static func steps(evidence: Evidence, bundleId: String?) -> [Source] {
        switch evidence {
        case .url: return [.accessibility]
        case .secure: return [.windowTitle]
        case .noWebArea(let role) where role.map(chromeRoles.contains) == true: return [.windowTitle]
        case .webArea, .noWebArea: return script(bundleId: bundleId) == nil ? [.windowTitle] : [.appleEvents, .windowTitle]
        }
    }

    /// Focused roles that mean the browser's own text fields rather than a page.
    static let chromeRoles: Set<String> = ["AXTextField", "AXComboBox", "AXSearchField"]

    /// Resolves the page: Accessibility's address if it has one, else the browser's answer within `timeout`,
    /// else the title alone.
    public static func resolve(evidence: Evidence, title: String?, bundleId: String?, asking probe: any BrowserURLAsking,
                               timeout: Duration = appleEventsTimeout) async -> (page: BrowserPage, source: Source) {
        for step in steps(evidence: evidence, bundleId: bundleId) {
            switch step {
            case .accessibility:
                if case .url(let url) = evidence { return (BrowserPage(url: url, title: title), .accessibility) }
            case .appleEvents:
                guard let id = bundleId, let script = script(bundleId: id) else { continue }
                let answer = await Deadline.first(within: timeout) { await probe.activeTabURL(bundleId: id, script: script) }
                if let url = answer, !url.isEmpty { return (BrowserPage(url: url, title: title), .appleEvents) }
            case .windowTitle:
                break
            }
        }
        return (BrowserPage(url: nil, title: title), .windowTitle)
    }
}

/// Asks a browser for its active tab's address (Apple Events on the Mac; fakes in tests).
public protocol BrowserURLAsking: Sendable {
    func activeTabURL(bundleId: String, script: String) async -> String?
}

/// A result or nil, whichever comes first: the operation's answer or the deadline. The operation is not
/// awaited past the deadline (Apple Events can't be interrupted), so a slow answer never holds the caller.
public enum Deadline {
    public static func first<T: Sendable>(within timeout: Duration,
                                          _ operation: @escaping @Sendable () async -> T?) async -> T? {
        await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
            let once = Once(continuation)
            let work = Task { once.resume(await operation()) }
            Task {
                try? await Task.sleep(for: timeout)
                if once.resume(nil) { work.cancel() }
            }
        }
    }

    private final class Once<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<T?, Never>?

        init(_ continuation: CheckedContinuation<T?, Never>) { self.continuation = continuation }

        /// Resumes the first time only; returns whether this call did.
        @discardableResult
        func resume(_ value: T?) -> Bool {
            lock.lock()
            let c = continuation
            continuation = nil
            lock.unlock()
            c?.resume(returning: value)
            return c != nil
        }
    }
}
