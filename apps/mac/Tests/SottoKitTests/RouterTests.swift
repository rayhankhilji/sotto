import Foundation
import Testing
@testable import SottoKit

/// DIRECTION-v3 §9: an AI on the other end compiles a prompt, everything else dictates.
@Suite struct RouterTests {
    private func route(_ bundleId: String?, agent: AgentKind? = nil, focus: EditorFocus = .unknown, page: BrowserPage? = nil,
                       override: RouteOverride? = nil, promptAgent: AgentKind = .claudeCode) -> Route {
        Situation.resolve(bundleId: bundleId, name: nil, terminalAgent: agent, cwd: nil, focus: focus, page: page, override: override,
                          promptAgent: promptAgent).route
    }

    private func compile(_ agent: AgentKind) -> Route { .compile(Target(agent: agent)) }

    @Test(arguments: [
        // Terminals: what runs in the focused tab decides.
        ("com.apple.Terminal", AgentKind?.some(.claudeCode), Route.compile(Target(agent: .claudeCode))),
        ("com.googlecode.iterm2", .codex, .compile(Target(agent: .codex))),
        ("com.mitchellh.ghostty", .geminiCLI, .compile(Target(agent: .geminiCLI))),
        ("dev.warp.Warp-Stable", .cursor, .compile(Target(agent: .cursor))),
        ("net.kovidgoyal.kitty", nil, .dictate),
        ("com.github.wez.wezterm", nil, .dictate),
        // Apps that are agents.
        ("com.anthropic.claudefordesktop", nil, .compile(Target(agent: .claudeCode))),
        ("com.openai.codex", nil, .compile(Target(agent: .codex))),
        ("com.openai.chat", nil, .compile(Target(agent: .codex))),
        // Cursor's main input is its agent; VS Code's isn't.
        ("com.todesktop.230313mzl4w4u92", nil, .compile(Target(agent: .cursor))),
        ("com.microsoft.VSCode", nil, .dictate),
        // Everything else dictates.
        ("com.apple.Notes", nil, .dictate),
        ("com.apple.mail", nil, .dictate),
        ("com.tinyspeck.slackmacgap", nil, .dictate),
        ("notion.id", nil, .dictate),
        ("com.apple.Safari", nil, .dictate), // a browser with no page read
    ] as [(String, AgentKind?, Route)])
    func routesByApp(bundleId: String, agent: AgentKind?, expected: Route) {
        #expect(route(bundleId, agent: agent) == expected)
    }

    @Test(arguments: [
        ("https://claude.ai/new", AgentKind?.some(.claudeCode)),
        ("https://claude.ai/chat/5b2a7f0e-0d7c-4a8e-b0f6-2c3d1e9a4b11", .claudeCode),
        ("https://chatgpt.com/", .codex),
        ("https://chatgpt.com/c/6760c4e5-1234", .codex),
        ("https://chat.openai.com/", .codex),
        ("https://gemini.google.com/app/1f2e3d", .geminiCLI),
        ("https://aistudio.google.com/prompts/new_chat", .geminiCLI),
        ("https://cursor.com/agents", .cursor),
        ("https://www.cursor.com/agents/bc-123", .cursor),
        ("https://v0.dev/chat/abc", .other),
        ("https://v0.app/chat/abc", .other),
        ("https://bolt.new/~/sb1-abc", .other),
        ("https://lovable.dev/projects/123", .other),
        ("https://replit.com/@me/game", .other),
        // Not AI chats.
        ("https://cursor.com/pricing", nil),
        ("https://www.google.com/search?q=gemini", nil),
        ("https://mail.google.com/mail/u/0/#inbox", nil),
        ("https://docs.anthropic.com/claude", nil),
        ("https://github.com/anthropics/claude-code", nil),
        ("https://notclaude.ai/", nil),
        ("https://claude.ai.evil.example/", nil),
        ("file:///Users/me/claude.ai.html", nil),
        ("about:blank", nil),
    ] as [(String, AgentKind?)])
    func matchesAIWebApps(url: String, expected: AgentKind?) {
        #expect(AIWebTargets.agent(url: url) == expected)
    }

    @Test(arguments: [
        ("Fix the shader banding - Claude", AgentKind?.some(.claudeCode)),
        ("Claude", .claudeCode),
        ("Fix the shader banding - Claude - Google Chrome", .claudeCode),
        ("Fix the shader banding - Claude - Google Chrome - Work", .claudeCode),
        ("ChatGPT", .codex),
        ("ChatGPT — Mozilla Firefox", .codex),
        ("\u{200E}Google Gemini", .geminiCLI),
        ("Gemini - Microsoft\u{200B} Edge", .geminiCLI),
        ("Untitled prompt | Google AI Studio", .geminiCLI),
        ("Shader-pass notes - Claude", .claudeCode), // a hyphen inside a word isn't a separator
        // Pages that only mention an AI.
        ("Claude - Google Docs", nil),
        ("Claude Shannon - Wikipedia", nil),
        ("Inbox (3) - me@example.com - Gmail", nil),
        ("", nil),
    ] as [(String, AgentKind?)])
    func fallsBackToTheWindowTitle(title: String, expected: AgentKind?) {
        #expect(AIWebTargets.agent(windowTitle: title) == expected)
    }

    @Test func browsersCompileOnlyForAnAIChatTab() {
        #expect(route("com.apple.Safari", page: BrowserPage(url: "https://claude.ai/new", title: "Claude")) == compile(.claudeCode))
        #expect(route("com.google.Chrome", page: BrowserPage(url: "https://chatgpt.com/", title: nil)) == compile(.codex))
        #expect(route("company.thebrowser.Browser", page: BrowserPage(url: "https://gemini.google.com/app")) == compile(.geminiCLI))
        #expect(route("company.thebrowser.dia", page: BrowserPage(url: "https://lovable.dev/projects/1")) == compile(.other))
        #expect(route("com.brave.Browser", page: BrowserPage(url: "https://github.com/x/y")) == .dictate)
        #expect(route("com.microsoft.edgemac", page: BrowserPage(title: "Claude - Microsoft\u{200B} Edge")) == compile(.claudeCode))
        // Firefox has no AXURL: the title decides.
        #expect(route("org.mozilla.firefox", page: BrowserPage(url: nil, title: "ChatGPT — Mozilla Firefox")) == compile(.codex))
        // A URL beats a misleading title.
        #expect(route("com.google.Chrome", page: BrowserPage(url: "https://docs.google.com/d/1", title: "Claude")) == .dictate)
        // The same page in a non-browser app isn't read.
        #expect(route("com.apple.Notes", page: BrowserPage(url: "https://claude.ai/new")) == .dictate)
    }

    @Test func everyListedBrowserIsABrowser() {
        for id in ["com.apple.Safari", "com.google.Chrome", "company.thebrowser.Browser", "com.brave.Browser", "com.microsoft.edgemac",
                   "org.mozilla.firefox", "company.thebrowser.dia"] {
            #expect(AppCatalog.kind(bundleId: id) == .browser, "\(id)")
        }
    }

    @Test func perAppOverridesWin() {
        // "Always dictate in Terminal": even with Claude Code running.
        #expect(route("com.apple.Terminal", agent: .claudeCode, override: .alwaysDictate) == .dictate)
        #expect(route("com.anthropic.claudefordesktop", override: .alwaysDictate) == .dictate)
        // "Always prompt in Notion": compiles for the default target.
        #expect(route("notion.id", override: .alwaysPrompt, promptAgent: .codex) == compile(.codex))
        // A detected agent still picks the target.
        #expect(route("com.apple.Terminal", agent: .geminiCLI, override: .alwaysPrompt, promptAgent: .codex) == compile(.geminiCLI))
        #expect(route("com.apple.Safari", page: BrowserPage(url: "https://claude.ai/"), override: .alwaysPrompt) == compile(.claudeCode))
    }

    @Test func overridesAreKeptInSettings() throws {
        let s = AppSettings(routeOverrides: ["notion.id": .alwaysPrompt, "com.apple.Terminal": .alwaysDictate])
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        #expect(back.routeOverrides == s.routeOverrides)
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).routeOverrides.isEmpty)
    }
}
