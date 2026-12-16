import Foundation

/// What kind of app the user is speaking into, from its bundle id.
public enum AppKind: Sendable, Equatable {
    /// A terminal emulator. Whether it is an agent context depends on what runs in the focused tab.
    case terminal
    /// An editor with an integrated terminal and possibly a built-in agent (VS Code, Cursor, Windsurf, Zed).
    case editor(builtInAgent: AgentKind?)
    /// An app that is itself a coding agent (Claude desktop, Codex app, ChatGPT desktop).
    case agentApp(AgentKind)
    /// A web browser. Whether it is an agent context depends on the focused tab (`AIWebTargets`).
    case browser
    case other
}

public enum AppCatalog {
    public static let terminals: [String: String] = [
        "com.apple.Terminal": "Terminal",
        "com.googlecode.iterm2": "iTerm2",
        "com.mitchellh.ghostty": "Ghostty",
        "dev.warp.Warp-Stable": "Warp",
        "dev.warp.Warp-Preview": "Warp",
        "com.github.wez.wezterm": "WezTerm",
        "net.kovidgoyal.kitty": "kitty",
        "org.alacritty": "Alacritty",
        "co.zeit.hyper": "Hyper",
        "com.raphaelamorim.rio": "Rio",
        "app.tabby": "Tabby",
    ]

    public static let editors: [String: AgentKind?] = [
        "com.todesktop.230313mzl4w4u92": .cursor, // Cursor
        "com.microsoft.VSCode": nil,
        "com.microsoft.VSCodeInsiders": nil,
        "com.vscodium": nil,
        "com.exafunction.windsurf": .other,
        "dev.zed.Zed": nil,
        "dev.zed.Zed-Preview": nil,
    ]

    /// ChatGPT compiles with the Codex profile: both are OpenAI GPT models, and it is the GPT-shaped format.
    public static let agentApps: [String: AgentKind] = [
        "com.anthropic.claudefordesktop": .claudeCode,
        "com.openai.codex": .codex,
        "com.openai.chat": .codex, // ChatGPT desktop
    ]

    public static let browsers: [String: String] = [
        "com.apple.Safari": "Safari",
        "com.apple.SafariTechnologyPreview": "Safari Technology Preview",
        "com.google.Chrome": "Chrome",
        "com.google.Chrome.beta": "Chrome Beta",
        "com.google.Chrome.dev": "Chrome Dev",
        "com.google.Chrome.canary": "Chrome Canary",
        "org.chromium.Chromium": "Chromium",
        "company.thebrowser.Browser": "Arc",
        "company.thebrowser.dia": "Dia",
        "com.brave.Browser": "Brave",
        "com.brave.Browser.beta": "Brave Beta",
        "com.brave.Browser.nightly": "Brave Nightly",
        "com.microsoft.edgemac": "Edge",
        "com.microsoft.edgemac.Beta": "Edge Beta",
        "com.microsoft.edgemac.Dev": "Edge Dev",
        "com.microsoft.edgemac.Canary": "Edge Canary",
        "org.mozilla.firefox": "Firefox",
        "org.mozilla.firefoxdeveloperedition": "Firefox Developer Edition",
        "org.mozilla.nightly": "Firefox Nightly",
        "com.vivaldi.Vivaldi": "Vivaldi",
        "com.operasoftware.Opera": "Opera",
    ]

    public static func kind(bundleId: String?) -> AppKind {
        guard let id = bundleId else { return .other }
        if terminals[id] != nil { return .terminal }
        if let agent = editors[id] { return .editor(builtInAgent: agent) }
        if let agent = agentApps[id] { return .agentApp(agent) }
        if browsers[id] != nil { return .browser }
        return .other
    }
}

/// Recognises coding agents from a process's executable name and arguments.
public enum AgentProcess {
    /// - Parameters:
    ///   - name: the executable's base name (`p_comm`), e.g. "claude", "node".
    ///   - arguments: argv, when readable. Node-based installs show up as `node …/claude-code/cli.js`.
    public static func agent(name: String, arguments: [String] = []) -> AgentKind? {
        if let a = match(name) { return a }
        guard ["node", "bun", "deno", "python", "python3"].contains(name.lowercased()) || name.lowercased().hasPrefix("node") else { return nil }
        for arg in arguments.prefix(4) {
            let lower = arg.lowercased()
            if lower.contains("@anthropic-ai/claude-code") || lower.contains("claude-code/cli") { return .claudeCode }
            if lower.contains("@openai/codex") { return .codex }
            if lower.contains("@google/gemini-cli") || lower.contains("gemini-cli") { return .geminiCLI }
            if let a = match((arg as NSString).lastPathComponent) { return a }
        }
        return nil
    }

    private static func match(_ executable: String) -> AgentKind? {
        switch executable.lowercased() {
        case "claude": .claudeCode
        case "codex", "codex-cli": .codex
        case "gemini": .geminiCLI
        case "cursor-agent": .cursor
        case "opencode", "aider", "amp", "goose", "crush", "qwen": .other
        default: nil
        }
    }
}

/// Where the words go, decided when the talk key goes down.
public enum Route: Sendable, Equatable, Codable {
    /// An agent is on the other end: compile a prompt for it.
    case compile(Target)
    /// Anywhere else: clean dictation straight into the field.
    case dictate
}

/// Everything known about the place the user is speaking into, captured at key-down.
public struct Situation: Sendable, Equatable {
    public var app: AppContext
    /// The focused terminal's working directory, if found.
    public var cwd: String?
    public var route: Route

    public init(app: AppContext, cwd: String?, route: Route) {
        self.app = app
        self.cwd = cwd
        self.route = route
    }

    /// What `provider.warm` should get ready on key-down: the compile target, or nil for plain dictation
    /// (the daemon then warms whatever it would use).
    public var warmTarget: Target? {
        if case .compile(let t) = route { return t }
        return nil
    }

    /// The menu bar's fixed target: compiles go to `agent` instead of the detected one. Plain dictation stays
    /// dictation, because a text field in Mail is not an agent whatever the menu says.
    public func overriding(target agent: AgentKind?) -> Situation {
        guard let agent, case .compile = route else { return self }
        var s = self
        s.route = .compile(Target(agent: agent))
        s.app.agent = agent
        return s
    }

    /// Decides the route: an agent on the other end compiles, anything else dictates (DIRECTION-v3 §9).
    /// - Parameters:
    ///   - bundleId/name: the frontmost app.
    ///   - terminalAgent: the agent found in the focused terminal's foreground process (terminal or editor terminal).
    ///   - focus: for editors, what the focused element is.
    ///   - page: for browsers, the focused tab's URL and window title.
    ///   - override: the user's per-app rule for this bundle id ("Always prompt" / "Always dictate").
    ///   - promptAgent: the agent an "Always prompt" app compiles for when none is detected (the default target).
    public static func resolve(bundleId: String?, name: String?, terminalAgent: AgentKind?, cwd: String?,
                               focus: EditorFocus, page: BrowserPage? = nil, override: RouteOverride? = nil,
                               promptAgent: AgentKind = .claudeCode) -> Situation {
        func make(_ agent: AgentKind?) -> Situation {
            let app = AppContext(bundleId: bundleId, name: name, agent: agent)
            return Situation(app: app, cwd: cwd, route: agent.map { .compile(Target(agent: $0)) } ?? .dictate)
        }
        let detected: AgentKind? = switch AppCatalog.kind(bundleId: bundleId) {
        case .terminal:
            terminalAgent
        case .editor(let builtIn):
            switch focus {
            case .terminal: terminalAgent
            case .chat: builtIn ?? .other
            case .codeEditor: nil
            // Electron often reports nothing focused. In an editor whose main input is its agent (Cursor),
            // speech is far more likely meant for the agent than for the code.
            case .unknown: builtIn
            }
        case .agentApp(let agent):
            agent
        case .browser:
            page.flatMap(AIWebTargets.agent(for:))
        case .other:
            nil
        }
        switch override {
        case .alwaysDictate: return make(nil)
        case .alwaysPrompt: return make(detected ?? promptAgent)
        case nil: return make(detected)
        }
    }
}

/// What has focus inside an editor, read from the focused element's accessibility labels.
public enum EditorFocus: Sendable, Equatable {
    case terminal
    case codeEditor
    case chat
    case unknown

    /// Electron editors expose their widgets' aria-labels as AXDescription / AXTitle / placeholder.
    /// VS Code's terminal reads "Terminal 1, zsh", Monaco reads "Editor content", chat inputs read
    /// "Chat input" or carry a placeholder such as Cursor's "Plan, search, build anything".
    public static func classify(labels: [String?]) -> EditorFocus {
        let text = labels.compactMap { $0?.lowercased() }.joined(separator: " | ")
        guard !text.isEmpty else { return .unknown }
        if text.contains("terminal") { return .terminal }
        if text.contains("editor content") || text.contains("the editor is not accessible") { return .codeEditor }
        let chatMarkers = ["chat", "composer", "ask anything", "build anything", "message", "prompt", "agent"]
        if chatMarkers.contains(where: text.contains) { return .chat }
        return .unknown
    }
}

/// Whether ⌘V should go to the focused element, judged from its Accessibility role.
public enum TextTarget {
    /// Focused things that never take typed text.
    static let refusedRoles: Set<String> = ["AXButton", "AXMenuItem", "AXMenuBarItem", "AXImage", "AXWindow", "AXApplication"]

    /// `role` is nil when Accessibility can't say what is focused. Many terminals (Alacritty, kitty,
    /// WezTerm) and Electron apps expose little or nothing, and they are where prompts go most, so an
    /// unknown target gets the paste. Web views report contenteditable regions as AXGroup, so anything
    /// focused that isn't plainly a control or a window counts too.
    public static func accepts(focusedRole role: String?) -> Bool {
        guard let role else { return true }
        return !refusedRoles.contains(role)
    }
}
