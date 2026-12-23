import Foundation
import Testing
@testable import SottoKit

@Suite struct AgentDetectionTests {
    @Test func recognisesHarnessProcesses() {
        #expect(TargetCatalog.process(name: "claude")?.id == "claude-code")
        #expect(TargetCatalog.process(name: "codex")?.id == "codex")
        #expect(TargetCatalog.process(name: "gemini")?.id == "gemini-cli")
        #expect(TargetCatalog.process(name: "cursor-agent")?.id == "cursor-cli")
        #expect(TargetCatalog.process(name: "qwen")?.id == "qwen-code")
        #expect(TargetCatalog.process(name: "devin")?.id == "devin-cli")
        #expect(TargetCatalog.process(name: "Aider")?.id == "aider")
        #expect(TargetCatalog.process(name: "zsh") == nil)
        #expect(TargetCatalog.process(name: "vim") == nil)
    }

    @Test func recognisesInterpreterHostedAgents() {
        #expect(TargetCatalog.process(name: "node", arguments: ["node", "/opt/homebrew/lib/node_modules/@anthropic-ai/claude-code/cli.js"])?.id == "claude-code")
        #expect(TargetCatalog.process(name: "node", arguments: ["node", "/usr/local/bin/codex"])?.id == "codex")
        #expect(TargetCatalog.process(name: "node", arguments: ["node", "/x/node_modules/@google/gemini-cli/dist/index.js"])?.id == "gemini-cli")
        #expect(TargetCatalog.process(name: "node", arguments: ["node", "/x/node_modules/@qwen-code/qwen-code/cli.js"])?.id == "qwen-code")
        #expect(TargetCatalog.process(name: "node", arguments: ["node", "server.js"]) == nil)
        // A non-interpreter is judged by its own name only.
        #expect(TargetCatalog.process(name: "less", arguments: ["less", "claude.md"]) == nil)
    }

    @Test func classifiesApps() {
        #expect(AppCatalog.kind(bundleId: "com.mitchellh.ghostty") == .terminal)
        #expect(AppCatalog.kind(bundleId: "com.googlecode.iterm2") == .terminal)
        #expect(AppCatalog.kind(bundleId: "com.todesktop.230313mzl4w4u92") == .editor(harness("cursor")))
        #expect(AppCatalog.kind(bundleId: "com.microsoft.VSCode") == .editor(harness("vscode")))
        #expect(AppCatalog.kind(bundleId: "com.exafunction.windsurf") == .editor(harness("devin-desktop")))
        #expect(AppCatalog.kind(bundleId: "com.openai.codex") == .agentApp(harness("codex-app")))
        #expect(AppCatalog.kind(bundleId: "com.openai.chat") == .agentApp(harness("chatgpt-classic")))
        #expect(AppCatalog.kind(bundleId: "ai.opencode.desktop") == .agentApp(harness("opencode")))
        #expect(AppCatalog.kind(bundleId: "com.google.Chrome") == .browser)
        #expect(AppCatalog.kind(bundleId: "com.apple.Notes") == .other)
        #expect(AppCatalog.kind(bundleId: nil) == .other)
    }

    /// One name, several harnesses: each signal has its own table, so the kind of app decides.
    @Test func nameCollisionsResolveBySignal() {
        // The Grok Build app (a bundle id) vs the Grok Build TUI (the `grok` process) vs grok.com (a title).
        #expect(TargetCatalog.app(bundleId: "com.todesktop.230313mzl4w4u92")?.id == "cursor")
        #expect(TargetCatalog.process(name: "grok")?.id == "grok-build-cli")
        #expect(TargetCatalog.web(windowTitle: "Physics bug - Grok")?.id == "grok-web")
        #expect(TargetCatalog.web(url: "https://grok.com/build")?.id == "grok-build-web")
        // `claude` the process, "Claude" the page title and Claude the app.
        #expect(TargetCatalog.process(name: "claude")?.id == "claude-code")
        #expect(TargetCatalog.web(windowTitle: "Claude")?.id == "claude-web")
        #expect(TargetCatalog.app(bundleId: "com.anthropic.claudefordesktop")?.id == "claude-desktop")
        // `devin` in a terminal vs Devin in a browser.
        #expect(TargetCatalog.process(name: "devin")?.id == "devin-cli")
        #expect(TargetCatalog.web(windowTitle: "Refactor - Devin")?.id == "devin-web")
        // The Grok TUI inside the Grok Build app's terminal is the TUI; its chat panel is the app.
        func route(_ focus: EditorFocus, terminal: String?) -> Route {
            Situation.resolve(bundleId: "com.todesktop.230313mzl4w4u92", name: nil, terminal: terminal.map(harness), cwd: nil, focus: focus).route
        }
        #expect(route(.terminal, terminal: "grok-build-cli") == compile("grok-build-cli"))
        #expect(route(.chat, terminal: "grok-build-cli") == compile("cursor"))
    }

    @Test func routesByWhatIsFocused() {
        func route(_ id: String, terminal: String? = nil, focus: EditorFocus = .unknown) -> Route {
            Situation.resolve(bundleId: id, name: nil, terminal: terminal.map(harness), cwd: nil, focus: focus).route
        }
        #expect(route("com.mitchellh.ghostty", terminal: "claude-code") == compile("claude-code"))
        #expect(route("com.mitchellh.ghostty") == .dictate) // a plain shell: just dictation
        #expect(route("com.todesktop.230313mzl4w4u92", focus: .chat) == compile("cursor"))
        #expect(route("com.todesktop.230313mzl4w4u92", terminal: "codex", focus: .terminal) == compile("codex"))
        #expect(route("com.todesktop.230313mzl4w4u92", focus: .codeEditor) == .dictate)
        #expect(route("com.microsoft.VSCode", focus: .chat) == .compile(Target(agent: .other, harness: "vscode")))
        #expect(route("com.microsoft.VSCode", terminal: "claude-code", focus: .terminal) == compile("claude-code"))
        #expect(route("com.anthropic.claudefordesktop") == compile("claude-desktop"))
        #expect(route("com.apple.mail") == .dictate)
    }

    @Test func situationCarriesAppAndCwd() {
        let s = Situation.resolve(bundleId: "com.apple.Terminal", name: "Terminal", terminal: harness("codex"), cwd: "/r", focus: .unknown)
        #expect(s.app == AppContext(bundleId: "com.apple.Terminal", name: "Terminal", agent: .codex))
        #expect(s.cwd == "/r")
    }

    @Test func classifiesEditorFocus() {
        #expect(EditorFocus.classify(labels: ["Terminal 1, zsh", nil]) == .terminal)
        #expect(EditorFocus.classify(labels: ["Editor content;Press Alt+F1 for Accessibility Options."]) == .codeEditor)
        #expect(EditorFocus.classify(labels: [nil, "Plan, search, build anything"]) == .chat)
        #expect(EditorFocus.classify(labels: ["Chat Input"]) == .chat)
        #expect(EditorFocus.classify(labels: ["Search files by name"]) == .unknown)
        #expect(EditorFocus.classify(labels: [nil, nil]) == .unknown)
    }
}

@Suite struct TextTargetTests {
    @Test func pastesUnlessTheFocusIsPlainlyNotText() {
        #expect(TextTarget.accepts(focusedRole: "AXTextArea"))
        #expect(TextTarget.accepts(focusedRole: "AXGroup")) // contenteditable in web views
        #expect(TextTarget.accepts(focusedRole: nil))       // terminals and Electron apps with no AX tree
        #expect(!TextTarget.accepts(focusedRole: "AXButton"))
        #expect(!TextTarget.accepts(focusedRole: "AXWindow"))
    }
}

@Suite struct TerminalResolverTests {
    // Ghostty (100) with two tabs: ttys 5 runs claude in ~/game, tty 6 is an idle zsh in ~/site.
    private let table: [ProcessEntry] = [
        ProcessEntry(pid: 100, ppid: 1, pgid: 100, tpgid: -1, tty: nil, name: "ghostty"),
        ProcessEntry(pid: 200, ppid: 100, pgid: 200, tpgid: 300, tty: 5, name: "login"),
        ProcessEntry(pid: 201, ppid: 200, pgid: 201, tpgid: 300, tty: 5, name: "zsh"),
        ProcessEntry(pid: 300, ppid: 201, pgid: 300, tpgid: 300, tty: 5, name: "claude"),
        ProcessEntry(pid: 301, ppid: 300, pgid: 300, tpgid: 300, tty: 5, name: "rg"),
        ProcessEntry(pid: 210, ppid: 100, pgid: 210, tpgid: 211, tty: 6, name: "login"),
        ProcessEntry(pid: 211, ppid: 210, pgid: 211, tpgid: 211, tty: 6, name: "zsh"),
        // Another terminal app's tab: must not be picked up.
        ProcessEntry(pid: 900, ppid: 1, pgid: 900, tpgid: -1, tty: nil, name: "iTerm2"),
        ProcessEntry(pid: 901, ppid: 900, pgid: 901, tpgid: 901, tty: 9, name: "codex"),
    ]

    @Test func findsOneSessionPerTTYWithItsForegroundJob() {
        let sessions = TerminalResolver.sessions(appPid: 100, processes: table)
        #expect(sessions.map(\.tty) == [5, 6])
        #expect(sessions[0].foreground.pid == 300)
        #expect(sessions[0].target?.id == "claude-code")
        #expect(sessions[1].foreground.pid == 211)
        #expect(sessions[1].target == nil)
    }

    @Test func picksTheTabTypedInLast() {
        let sessions = TerminalResolver.sessions(appPid: 100, processes: table)
        #expect(TerminalResolver.focused(sessions, lastInput: [5: 50, 6: 10], windowTitle: nil)?.tty == 5)
        #expect(TerminalResolver.focused(sessions, lastInput: [5: 50, 6: 90], windowTitle: nil)?.tty == 6)
    }

    @Test func windowTitleWinsWhenItNamesOneTab() {
        let sessions = TerminalResolver.sessions(appPid: 100, processes: table)
        let cwds: [Int32: String] = [300: "/Users/a/game", 211: "/Users/a/site"]
        let pick = TerminalResolver.focused(sessions, lastInput: [5: 10, 6: 90], windowTitle: "✳ game — claude", cwds: cwds)
        #expect(pick?.tty == 5)
    }

    @Test func findsITermSessionsUnderItsServerDaemon() {
        // iTerm2's session server is adopted by launchd, so its shells aren't iTerm2's descendants.
        let iterm: [ProcessEntry] = [
            ProcessEntry(pid: 500, ppid: 1, pgid: 500, tpgid: -1, tty: nil, name: "iTerm2"),
            ProcessEntry(pid: 510, ppid: 1, pgid: 510, tpgid: -1, tty: nil, name: "iTermServer-3.5."),
            ProcessEntry(pid: 520, ppid: 510, pgid: 520, tpgid: 530, tty: 7, name: "login"),
            ProcessEntry(pid: 521, ppid: 520, pgid: 521, tpgid: 530, tty: 7, name: "zsh"),
            ProcessEntry(pid: 530, ppid: 521, pgid: 530, tpgid: 530, tty: 7, name: "codex"),
        ] + table
        #expect(TerminalResolver.sessions(appPid: 500, processes: iterm).isEmpty)
        let roots = TerminalResolver.hostRoots(bundleId: "com.googlecode.iterm2", processes: iterm)
        #expect(roots == [510])
        let sessions = TerminalResolver.sessions(appPid: 500, hostRoots: roots, processes: iterm)
        #expect(sessions.map(\.tty) == [7])
        #expect(sessions[0].target?.id == "codex")
        #expect(TerminalResolver.hostRoots(bundleId: "com.mitchellh.ghostty", processes: iterm).isEmpty)
    }

    @Test func noTerminalChildrenMeansNoSession() {
        #expect(TerminalResolver.sessions(appPid: 4242, processes: table).isEmpty)
        #expect(TerminalResolver.focused([], lastInput: [:], windowTitle: nil) == nil)
    }

    @Test func agentRunningAToolStillCounts() {
        // claude's child is in the foreground group but claude (the leader) is what's detected.
        let sessions = TerminalResolver.sessions(appPid: 100, processes: table)
        #expect(sessions.first { $0.tty == 5 }?.foreground.name == "claude")
    }
}

@Suite struct TargetOverrideTests {
    @Test func overrideRetargetsCompilesOnly() {
        let terminal = Situation.resolve(bundleId: "com.mitchellh.ghostty", name: "Ghostty", terminal: harness("claude-code"), cwd: "/r", focus: .unknown)
        let forced = terminal.overriding(target: .codex)
        #expect(forced.route == .compile(Target(agent: .codex)))
        #expect(forced.app.agent == .codex)
        #expect(terminal.overriding(target: nil) == terminal)
        let mail = Situation.resolve(bundleId: "com.apple.mail", name: "Mail", terminal: nil, cwd: nil, focus: .unknown)
        #expect(mail.overriding(target: .codex) == mail)
    }

    @Test func settingsKeepTheOverride() throws {
        let s = AppSettings(targetOverride: .geminiCLI)
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        #expect(back.targetOverride == .geminiCLI)
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).targetOverride == nil)
    }
}
