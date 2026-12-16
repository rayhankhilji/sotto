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
public struct BrowserPage: Sendable, Equatable {
    public var url: String?
    public var title: String?

    public init(url: String? = nil, title: String? = nil) {
        self.url = url
        self.title = title
    }
}

/// Web apps where speech is meant for an AI and should compile into a prompt.
public enum AIWebTargets {
    public struct Site: Sendable, Equatable {
        /// Matches the host and its subdomains.
        public var host: String
        /// Only paths under this prefix, when set (cursor.com is also a marketing site).
        public var pathPrefix: String?
        public var agent: AgentKind
    }

    /// Each target is compiled with the closest profile: Claude for claude.ai, the GPT-shaped Codex profile for
    /// ChatGPT, Gemini for Google's, Cursor for its web agents, and the generic one for app builders.
    public static let sites: [Site] = [
        Site(host: "claude.ai", agent: .claudeCode),
        Site(host: "chatgpt.com", agent: .codex),
        Site(host: "chat.openai.com", agent: .codex),
        Site(host: "gemini.google.com", agent: .geminiCLI),
        Site(host: "aistudio.google.com", agent: .geminiCLI),
        Site(host: "cursor.com", pathPrefix: "/agents", agent: .cursor),
        Site(host: "v0.dev", agent: .other),
        Site(host: "v0.app", agent: .other),
        Site(host: "bolt.new", agent: .other),
        Site(host: "lovable.dev", agent: .other),
        Site(host: "replit.com", agent: .other),
    ]

    /// The URL decides when there is one; the window title is the fallback.
    public static func agent(for page: BrowserPage) -> AgentKind? {
        if let url = page.url, URL(string: url)?.host != nil { return agent(url: url) }
        return page.title.flatMap(agent(windowTitle:))
    }

    public static func agent(url: String) -> AgentKind? {
        guard let parsed = URL(string: url), let scheme = parsed.scheme?.lowercased(), scheme == "https" || scheme == "http",
              var host = parsed.host?.lowercased() else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        let path = parsed.path.isEmpty ? "/" : parsed.path
        return sites.first { site in
            (host == site.host || host.hasSuffix("." + site.host)) && site.pathPrefix.map { path.hasPrefix($0) } ?? true
        }?.agent
    }

    /// Page titles end with the site's name ("Fix the shader - Claude", "Untitled prompt | Google AI Studio");
    /// browsers then append their own name and maybe a profile ("… - Google Chrome - Work"). The site name
    /// is the last part before the browser's.
    static let titleNames: [String: AgentKind] = [
        "claude": .claudeCode,
        "chatgpt": .codex,
        "gemini": .geminiCLI,
        "google gemini": .geminiCLI,
        "google ai studio": .geminiCLI,
        "v0 by vercel": .other,
        "lovable": .other,
        "replit": .other,
    ]

    static let browserNames: Set<String> = [
        "google chrome", "google chrome beta", "google chrome dev", "google chrome canary", "chromium", "brave",
        "microsoft edge", "mozilla firefox", "firefox developer edition", "firefox nightly", "arc", "dia", "vivaldi",
        "opera", "safari",
    ]

    public static func agent(windowTitle: String) -> AgentKind? {
        // Edge writes "Microsoft\u{200B} Edge"; Gemini starts its title with a left-to-right mark.
        let invisible = CharacterSet(charactersIn: "\u{200B}\u{200E}\u{200F}\u{FEFF}")
        var cleaned = String(String.UnicodeScalarView(windowTitle.unicodeScalars.filter { !invisible.contains($0) }))
        // Separators have spaces around them; a hyphen inside a word ("shader-pass") isn't one.
        for separator in [" - ", " | ", " \u{2013} ", " \u{2014} "] { cleaned = cleaned.replacingOccurrences(of: separator, with: "\u{1F}") }
        var parts = cleaned.split(separator: "\u{1F}")
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty }
        if let browser = parts.lastIndex(where: browserNames.contains) { parts = Array(parts[..<browser]) }
        guard let site = parts.last else { return nil }
        return titleNames[site]
    }
}
