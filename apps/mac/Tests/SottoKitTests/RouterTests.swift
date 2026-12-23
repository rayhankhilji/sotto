import Foundation
import Testing
@testable import SottoKit

/// A catalog entry by id, for tests (catalog/targets.json).
func harness(_ id: String) -> TargetCatalog.Entry {
    guard let entry = TargetCatalog.entry(id: id) else { fatalError("no catalog entry \(id)") }
    return entry
}

/// What a compile for catalog harness `id` routes to.
func compile(_ id: String) -> Route { .compile(harness(id).target) }

/// DIRECTION-v3 §9: an AI on the other end compiles a prompt, everything else dictates.
@Suite struct RouterTests {
    /// - Parameter terminal: the catalog id of the harness running in the focused terminal tab.
    private func route(_ bundleId: String?, terminal: String? = nil, focus: EditorFocus = .unknown, page: BrowserPage? = nil,
                       override: RouteOverride? = nil, promptAgent: AgentKind = .claudeCode) -> Route {
        Situation.resolve(bundleId: bundleId, name: nil, terminal: terminal.map(harness), cwd: nil, focus: focus, page: page,
                          override: override, promptAgent: promptAgent).route
    }

    @Test(arguments: [
        // Terminals: what runs in the focused tab decides.
        ("com.apple.Terminal", String?.some("claude-code"), compile("claude-code")),
        ("com.googlecode.iterm2", "codex", compile("codex")),
        ("com.mitchellh.ghostty", "gemini-cli", compile("gemini-cli")),
        ("dev.warp.Warp-Stable", "cursor-cli", compile("cursor-cli")),
        ("com.mitchellh.ghostty", "qwen-code", compile("qwen-code")),
        ("net.kovidgoyal.kitty", nil, .dictate),
        ("com.github.wez.wezterm", nil, .dictate),
        // Apps that are harnesses (the catalog's corrections: Classic vs the Codex app, Windsurf is Devin Desktop).
        ("com.anthropic.claudefordesktop", nil, compile("claude-desktop")),
        ("com.openai.codex", nil, compile("codex-app")),
        ("com.openai.chat", nil, compile("chatgpt-classic")),
        ("com.t3tools.t3code", nil, compile("t3-code")),
        // The Grok Build app's main input is its agent; VS Code's isn't; Devin Desktop has its own agent.
        ("com.todesktop.230313mzl4w4u92", nil, compile("cursor")),
        ("com.exafunction.windsurf", nil, compile("devin-desktop")),
        ("com.microsoft.VSCode", nil, .dictate),
        // Everything else dictates.
        ("com.apple.Notes", nil, .dictate),
        ("com.apple.mail", nil, .dictate),
        ("com.tinyspeck.slackmacgap", nil, .dictate),
        ("notion.id", nil, .dictate),
        ("com.apple.Safari", nil, .dictate), // a browser with no page read
    ] as [(String, String?, Route)])
    func routesByApp(bundleId: String, terminal: String?, expected: Route) {
        #expect(route(bundleId, terminal: terminal) == expected)
    }

    @Test func catalogCorrectionsCarryTheHarness() {
        #expect(harness("chatgpt-classic").target == Target(agent: .codex, harness: "chatgpt-classic"))
        #expect(harness("codex-app").target == Target(agent: .codex, harness: "codex-app"))
        #expect(harness("devin-desktop").target == Target(agent: .other, harness: "devin-desktop"))
        #expect(harness("cursor").shortName == "Grok Build" && harness("cursor").target == Target(agent: .cursor))
        // The contract's own ids need no harness field.
        #expect(harness("claude-code").target == Target(agent: .claudeCode))
        #expect(Target(agent: .codex, harness: "chatgpt-classic").harnessId == "chatgpt-classic")
        #expect(Target(agent: .codex).harnessId == "codex")
    }

    @Test(arguments: [
        ("https://claude.ai/new", String?.some("claude-web")),
        ("https://claude.ai/chat/5b2a7f0e-0d7c-4a8e-b0f6-2c3d1e9a4b11", "claude-web"),
        ("https://claude.ai/code/session_01", "claude-web-code"),
        ("https://chatgpt.com/", "chatgpt-web"),
        ("https://chatgpt.com/c/6760c4e5-1234", "chatgpt-web"),
        ("https://chatgpt.com/codex/tasks/task_e_1", "codex-cloud"),
        ("https://chat.openai.com/", "chatgpt-web"),
        ("https://gemini.google.com/app/1f2e3d", "gemini-web"),
        ("https://aistudio.google.com/prompts/new_chat", "ai-studio"),
        ("https://chat.deepseek.com/a/chat/s/1b2c", "deepseek-web"),
        ("https://chat.qwen.ai/c/8f1e", "qwen-web"),
        ("https://www.kimi.com/chat/d1", "kimi-web"),
        ("https://chat.z.ai/c/77", "zai-web"),
        ("https://agent.minimax.io/chat?id=1", "minimax-web"),
        ("https://app.devin.ai/sessions/abc", "devin-web"),
        ("https://grok.com/chat/1", "grok-web"),
        ("https://grok.com/build/agents/2", "grok-build-web"),
        ("https://cursor.com/agents", "grok-build-web"),
        ("https://www.cursor.com/agents/bc-123", "grok-build-web"),
        ("https://t3.chat/chat/9", "t3-chat"),
        ("https://app.t3.codes/threads/1", "t3-code"),
        ("https://www.perplexity.ai/search/x", "perplexity-web"),
        ("https://chat.mistral.ai/chat/1", "mistral-web"),
        ("https://jules.google.com/session/3", "jules"),
        ("https://github.com/copilot/c/4", "copilot-web"),
        ("https://poe.com/chat/5", "multi-model-web"),
        ("https://v0.dev/chat/abc", "v0"),
        ("https://v0.app/chat/abc", "v0"),
        ("https://bolt.new/~/sb1-abc", "bolt"),
        ("https://lovable.dev/projects/123", "lovable"),
        ("https://replit.com/@me/game", "replit"),
        // Not AI chats.
        ("https://cursor.com/pricing", nil),
        ("https://www.google.com/search?q=gemini", nil),
        ("https://mail.google.com/mail/u/0/#inbox", nil),
        ("https://docs.google.com/document/d/1abc/edit", nil),
        ("https://docs.anthropic.com/claude", nil),
        ("https://github.com/anthropics/claude-code", nil),
        ("https://notclaude.ai/", nil),
        ("https://claude.ai.evil.example/", nil),
        ("file:///Users/me/claude.ai.html", nil),
        ("about:blank", nil),
    ] as [(String, String?)])
    func matchesAIWebApps(url: String, expected: String?) {
        #expect(TargetCatalog.web(url: url)?.id == expected)
    }

    @Test(arguments: [
        ("Fix the shader banding - Claude", String?.some("claude-web")),
        ("Claude", "claude-web"),
        ("Fix the shader banding - Claude - Google Chrome", "claude-web"),
        ("Fix the shader banding - Claude - Google Chrome - Work", "claude-web"),
        ("ChatGPT", "chatgpt-web"),
        ("ChatGPT — Mozilla Firefox", "chatgpt-web"),
        ("\u{200E}Google Gemini", "gemini-web"),
        ("Gemini - Microsoft\u{200B} Edge", "gemini-web"),
        ("Untitled prompt | Google AI Studio", "ai-studio"),
        ("Shader-pass notes - Claude", "claude-web"), // a hyphen inside a word isn't a separator
        ("New session - Devin", "devin-web"),
        ("Physics bug - Grok", "grok-web"),
        ("Shader ideas - T3 Chat", "t3-chat"),
        ("Landing page | Lovable", "lovable"),
        ("v0 by Vercel", "v0"),
        // Pages that only mention an AI.
        ("Claude - Google Docs", nil),
        ("Claude Shannon - Wikipedia", nil),
        ("Inbox (3) - me@example.com - Gmail", nil),
        ("", nil),
    ] as [(String, String?)])
    func fallsBackToTheWindowTitle(title: String, expected: String?) {
        #expect(TargetCatalog.web(windowTitle: title)?.id == expected)
    }

    @Test func browsersCompileOnlyForAnAIChatTab() {
        #expect(route("com.apple.Safari", page: BrowserPage(url: "https://claude.ai/new", title: "Claude")) == compile("claude-web"))
        #expect(route("com.google.Chrome", page: BrowserPage(url: "https://chatgpt.com/", title: nil)) == compile("chatgpt-web"))
        #expect(route("com.google.Chrome", page: BrowserPage(url: "https://chat.deepseek.com/", title: "DeepSeek")) == compile("deepseek-web"))
        #expect(route("com.apple.Safari", page: BrowserPage(url: "https://chat.qwen.ai/", title: "Qwen Chat")) == compile("qwen-web"))
        #expect(route("com.google.Chrome", page: BrowserPage(url: "https://app.devin.ai/", title: "Devin")) == compile("devin-web"))
        #expect(route("com.apple.Safari", page: BrowserPage(url: "https://grok.com/", title: "Grok")) == compile("grok-web"))
        #expect(route("com.google.Chrome", page: BrowserPage(url: "https://t3.chat/", title: "T3 Chat")) == compile("t3-chat"))
        #expect(route("company.thebrowser.Browser", page: BrowserPage(url: "https://gemini.google.com/app")) == compile("gemini-web"))
        #expect(route("company.thebrowser.dia", page: BrowserPage(url: "https://lovable.dev/projects/1")) == compile("lovable"))
        #expect(route("com.brave.Browser", page: BrowserPage(url: "https://github.com/x/y")) == .dictate)
        #expect(route("com.microsoft.edgemac", page: BrowserPage(title: "Claude - Microsoft\u{200B} Edge")) == compile("claude-web"))
        // Firefox has no AXURL: the title decides.
        #expect(route("org.mozilla.firefox", page: BrowserPage(url: nil, title: "ChatGPT — Mozilla Firefox")) == compile("chatgpt-web"))
        // A Google Doc in the same browser dictates, even one titled after an AI.
        #expect(route("com.google.Chrome", page: BrowserPage(url: "https://docs.google.com/document/d/1/edit", title: "Claude - Google Docs")) == .dictate)
        #expect(route("com.apple.Safari", page: BrowserPage(url: nil, title: "Prompt ideas - Google Docs")) == .dictate)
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
        #expect(route("com.apple.Terminal", terminal: "claude-code", override: .alwaysDictate) == .dictate)
        #expect(route("com.anthropic.claudefordesktop", override: .alwaysDictate) == .dictate)
        // "Always prompt in Notion": compiles for the default target.
        #expect(route("notion.id", override: .alwaysPrompt, promptAgent: .codex) == .compile(Target(agent: .codex)))
        // A detected agent still picks the target.
        #expect(route("com.apple.Terminal", terminal: "gemini-cli", override: .alwaysPrompt, promptAgent: .codex) == compile("gemini-cli"))
        #expect(route("com.apple.Safari", page: BrowserPage(url: "https://claude.ai/"), override: .alwaysPrompt) == compile("claude-web"))
    }

    @Test func overridesAreKeptInSettings() throws {
        let s = AppSettings(routeOverrides: ["notion.id": .alwaysPrompt, "com.apple.Terminal": .alwaysDictate])
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        #expect(back.routeOverrides == s.routeOverrides)
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).routeOverrides.isEmpty)
    }
}
