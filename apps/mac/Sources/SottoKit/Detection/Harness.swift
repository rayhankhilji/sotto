import Foundation

/// Detection over the target catalog (catalog/targets.json, generated as `TargetCatalog`): which harness the
/// user is speaking to, from the frontmost app's bundle id, a terminal's foreground process, or a browser tab.
/// Each signal has its own table, so one name can mean different things by kind without colliding: the Grok
/// Build app is a bundle id, the Grok Build TUI is the `grok` process, and "Grok" in a window title is grok.com.
extension TargetCatalog {
    /// The harness for a frontmost app's bundle id. Terminals and browsers aren't harnesses: what they show is.
    public static func app(bundleId: String) -> Entry? {
        byBundleId[bundleId].flatMap(entry(id:))
    }

    /// Interpreters that host agents installed as scripts (`node …/claude-code/cli.js`, `python -m aider`).
    static let interpreters: Set<String> = ["node", "bun", "deno", "python", "python3"]

    /// The harness running as a terminal process.
    /// - Parameters:
    ///   - name: the executable's base name (`p_comm`), e.g. "claude", "node".
    ///   - arguments: argv, when readable; only consulted for interpreters.
    public static func process(name: String, arguments: [String] = []) -> Entry? {
        let lower = name.lowercased()
        if let id = byProcess[lower] { return entry(id: id) }
        guard interpreters.contains(lower) || lower.hasPrefix("node") else { return nil }
        for arg in arguments.prefix(4) {
            let a = arg.lowercased()
            if let hit = entries.first(where: { $0.argvMarkers.contains { a.contains($0.lowercased()) } }) { return hit }
            if let id = byProcess[(a as NSString).lastPathComponent] { return entry(id: id) }
        }
        return nil
    }

    /// The harness a browser tab shows: the URL decides when there is one, the window title otherwise.
    public static func web(_ page: BrowserPage) -> Entry? {
        if let url = page.url, URL(string: url)?.host != nil { return web(url: url) }
        return page.title.flatMap(web(windowTitle:))
    }

    /// First match in catalog order wins, so a path under a host (claude.ai/code) beats the bare host.
    public static func web(url: String) -> Entry? {
        guard let parsed = URL(string: url), let scheme = parsed.scheme?.lowercased(), scheme == "https" || scheme == "http",
              var host = parsed.host?.lowercased() else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        let path = parsed.path.isEmpty ? "/" : parsed.path
        let site = webSites.first { site in
            (host == site.host || host.hasSuffix("." + site.host)) && site.pathPrefix.map { path.hasPrefix($0) } ?? true
        }
        return site.flatMap { entry(id: $0.target) }
    }

    /// Browsers append their own name, and maybe a profile, after the page's ("… - Google Chrome - Work").
    static let browserTitleNames: Set<String> = [
        "google chrome", "google chrome beta", "google chrome dev", "google chrome canary", "chromium", "brave",
        "microsoft edge", "mozilla firefox", "firefox developer edition", "firefox nightly", "arc", "dia", "vivaldi",
        "opera", "safari", "chatgpt atlas", "comet", "zen", "orion",
    ]

    /// Page titles end with the site's name ("Fix the shader - Claude", "Untitled prompt | Google AI Studio"); the
    /// site name is the last part before the browser's. Only names the catalog lists count.
    public static func web(windowTitle: String) -> Entry? {
        // Edge writes "Microsoft\u{200B} Edge"; Gemini starts its title with a left-to-right mark.
        let invisible = CharacterSet(charactersIn: "\u{200B}\u{200E}\u{200F}\u{FEFF}")
        var cleaned = String(String.UnicodeScalarView(windowTitle.unicodeScalars.filter { !invisible.contains($0) }))
        // Separators have spaces around them; a hyphen inside a word ("shader-pass") isn't one.
        for separator in [" - ", " | ", " \u{2013} ", " \u{2014} "] { cleaned = cleaned.replacingOccurrences(of: separator, with: "\u{1F}") }
        var parts = cleaned.split(separator: "\u{1F}")
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty }
        if let browser = parts.lastIndex(where: browserTitleNames.contains) { parts = Array(parts[..<browser]) }
        guard let site = parts.last else { return nil }
        return byTitleName[site].flatMap(entry(id:))
    }
}

extension TargetCatalog.Entry {
    /// The agent id the engine's contract carries (one of the five; "other" for everything without its own).
    public var wireAgent: AgentKind { agent ?? .other }

    /// What a compile for this harness sends: the contract agent, and the catalog id when it says more.
    public var target: Target { Target(agent: wireAgent, harness: id == wireAgent.rawValue ? nil : id) }

    /// The name without the catalog's note: "Grok Build (formerly Cursor)" → "Grok Build".
    public var shortName: String {
        guard let open = name.range(of: " (") else { return name }
        return String(name[..<open.lowerBound])
    }

    /// The Agents page's three groups.
    public enum Group: String, CaseIterable, Sendable {
        case terminal = "Terminal"
        case desktop = "Editors & desktop"
        case web = "Web"
    }

    public var group: Group {
        switch kind {
        case .terminal: .terminal
        case .editor, .desktop: .desktop
        case .web: .web
        }
    }

    /// The provider's initial for a neutral tile ("A" for anthropic); the name's when there's no provider.
    public var initial: String {
        String((provider ?? name).prefix(1)).uppercased()
    }
}

extension Target {
    /// The catalog id this compile is for: the harness when one was detected, else the contract agent's own id.
    public var harnessId: String { harness ?? agent.rawValue }

    /// "Qwen Code", "Grok Build", or the agent's own name.
    public var displayName: String {
        guard let harness, let entry = TargetCatalog.entry(id: harness) else { return agent.productName }
        return entry.shortName
    }
}
