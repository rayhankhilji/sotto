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
    /// "owner/repo" from the repo button beside a coding agent's composer (`ModelPicker.read`), sent to the
    /// engine as `page.repo`: a claude.ai/code or Codex session's address and title don't name its repo.
    public var repo: String?

    public init(url: String? = nil, title: String? = nil, repo: String? = nil) {
        self.url = url
        self.title = title
        self.repo = repo
    }
}

extension BrowserPage {
    /// Hosts whose pages are sessions named by their path (claude.ai/code/session_…, chatgpt.com/codex/tasks/…,
    /// app.devin.ai/sessions/…), whose titles repeat across sessions.
    public static let sessionHosts: Set<String> = ["claude.ai", "chatgpt.com", "chat.openai.com", "app.devin.ai",
                                                   "jules.google.com"]

    var parsed: URL? { url.flatMap { URL(string: $0) } }

    /// The address's host, lowercased.
    public var host: String? { parsed?.host?.lowercased() }

    /// A coding agent's page, whose composer shows the repo the session works in: claude.ai/code, chatgpt.com/codex,
    /// Devin and Jules.
    public var showsRepo: Bool {
        guard let host, let path = parsed?.path else { return false }
        func under(_ prefix: String) -> Bool { path == prefix || path.hasPrefix(prefix + "/") }
        switch host {
        case "claude.ai": return under("/code")
        case "chatgpt.com", "chat.openai.com": return under("/codex")
        case "app.devin.ai", "jules.google.com": return true
        default: return false
        }
    }

    /// "host/path" for a session host's page with a path, without query or fragment: one session, whatever its
    /// title says. Nil elsewhere.
    public var sessionKey: String? {
        guard let host, Self.sessionHosts.contains(host), let path = parsed?.path, path.count > 1 else { return nil }
        return host + path
    }
}
