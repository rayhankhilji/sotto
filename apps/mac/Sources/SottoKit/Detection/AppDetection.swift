import Foundation

/// What kind of app the user is speaking into, from its bundle id and the target catalog.
public enum AppKind: Sendable, Equatable {
    /// A terminal emulator. Whether it is an agent context depends on what runs in the focused tab.
    case terminal
    /// An editor with an integrated terminal (VS Code, Grok Build, Devin Desktop, Zed). Its own agent, if it has
    /// one, is `editor.agent`.
    case editor(TargetCatalog.Entry)
    /// An app that is itself a harness: Claude desktop, the Codex app, T3 Code, a desktop chat.
    case agentApp(TargetCatalog.Entry)
    /// A web browser. Whether it is an agent context depends on the focused tab.
    case browser
    case other
}

public enum AppCatalog {
    public static func kind(bundleId: String?) -> AppKind {
        guard let id = bundleId else { return .other }
        if TargetCatalog.terminals[id] != nil { return .terminal }
        if TargetCatalog.browsers[id] != nil { return .browser }
        guard let entry = TargetCatalog.app(bundleId: id) else { return .other }
        return entry.kind == .editor ? .editor(entry) : .agentApp(entry)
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
    /// The frontmost window's title (an editor's names its workspace) and, in a browser, the focused tab: what
    /// `context.gather` matches a project against when there's no cwd.
    public var windowTitle: String?
    public var page: BrowserPage?
    /// In an editor or agent app: what had focus (its chat composer, code, a terminal), read from Accessibility
    /// labels. Decides whether the composer's model picker is worth reading.
    public var focus: EditorFocus?

    public init(app: AppContext, cwd: String?, route: Route, windowTitle: String? = nil, page: BrowserPage? = nil,
                focus: EditorFocus? = nil) {
        self.app = app
        self.cwd = cwd
        self.route = route
        self.windowTitle = windowTitle
        self.page = page
        self.focus = focus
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

    /// Decides the route: a harness on the other end compiles, anything else dictates (DIRECTION-v3 §9).
    /// - Parameters:
    ///   - bundleId/name: the frontmost app.
    ///   - terminal: the harness found in the focused terminal's foreground process (terminal or editor terminal).
    ///   - focus: for editors, what the focused element is.
    ///   - page: for browsers, the focused tab's URL and window title.
    ///   - override: the user's per-app rule for this bundle id ("Always prompt" / "Always dictate").
    ///   - promptAgent: the agent an "Always prompt" app compiles for when none is detected (the default target).
    public static func resolve(bundleId: String?, name: String?, terminal: TargetCatalog.Entry?, cwd: String?,
                               focus: EditorFocus, page: BrowserPage? = nil, windowTitle: String? = nil,
                               override: RouteOverride? = nil, promptAgent: AgentKind = .claudeCode) -> Situation {
        let kind = AppCatalog.kind(bundleId: bundleId)
        func make(_ target: Target?) -> Situation {
            let app = AppContext(bundleId: bundleId, name: name, agent: target?.agent)
            let isBrowser = kind == .browser
            let focused: EditorFocus? = switch kind {
            case .editor, .agentApp: focus
            default: nil
            }
            return Situation(app: app, cwd: cwd, route: target.map { .compile($0) } ?? .dictate,
                             windowTitle: isBrowser ? nil : windowTitle, page: isBrowser ? page : nil, focus: focused)
        }
        let detected: TargetCatalog.Entry? = switch kind {
        case .terminal:
            terminal
        case .editor(let editor):
            switch focus {
            case .terminal: terminal
            // A chat panel: the editor's own agent, or its chat extensions (the editor's entry, contract "other").
            case .chat: editor
            case .codeEditor: nil
            // Electron often reports nothing focused. In an editor whose main input is its agent (Grok Build),
            // speech is far more likely meant for the agent than for the code.
            case .unknown: editor.agent == nil ? nil : editor
            }
        case .agentApp(let entry):
            entry
        case .browser:
            page.flatMap(TargetCatalog.web)
        case .other:
            nil
        }
        switch override {
        case .alwaysDictate: return make(nil)
        case .alwaysPrompt: return make(detected?.target ?? Target(agent: promptAgent))
        case nil: return make(detected?.target)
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
