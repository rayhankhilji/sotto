import Foundation

/// The user's per-app rule, set from a history row's menu.
public enum RouteOverride: String, Codable, Sendable, Hashable {
    /// Compile a prompt even though no agent was detected ("Always prompt in Notion").
    case alwaysPrompt
    /// Plain dictation even with an agent running ("Always dictate in Terminal").
    case alwaysDictate
}

/// The focused browser tab as Accessibility reports it: the focused web area's `AXURL` and the window's
/// `AXTitle`. Either may be missing (Firefox exposes no `AXURL`; Chromium builds its web tree lazily).
public struct BrowserPage: Codable, Sendable, Hashable {
    public var url: String?
    public var title: String?

    public init(url: String? = nil, title: String? = nil) {
        self.url = url
        self.title = title
    }
}
