import Foundation

/// Where you're dictating, beyond the app's name: Sotto reads the app, the window/tab title and the text
/// near the cursor, recognises well-known destinations (Claude Code, Codex, Cursor, ChatGPT, Gmail,
/// Slack…), and formats for each one with hand-written guidance. No network lookups, no learning:
/// these are built-in, so they're instant and private.
struct AppProfile: Equatable {
    enum Kind: String {
        case codingAgent, aiChat, terminal, email, workChat, personalChat, docs, tracker, search, general
    }

    let kind: Kind
    /// What Sotto calls the destination ("Claude Code", "Gmail").
    let name: String

    static let general = AppProfile(kind: .general, name: "")

    // MARK: Detection

    static func detect(_ ctx: DictationContext) -> AppProfile {
        let id = ctx.bundleID?.lowercased() ?? ""
        let title = ctx.windowTitle?.lowercased() ?? ""
        let near = String((ctx.textBeforeCursor ?? "").suffix(600)).lowercased()
        func has(_ any: [String], in s: String) -> Bool { any.contains { s.contains($0) } }

        // Terminals: which agent (if any) is running in the focused tab?
        if ctx.isTerminal {
            if has(["claude"], in: title) || title.hasPrefix("✳") || has(["? for shortcuts", "esc to interrupt", "claude code", "accept edits", "bypass permissions"], in: near) {
                return AppProfile(kind: .codingAgent, name: "Claude Code")
            }
            if has(["codex"], in: title) || has(["codex", "⏎ send", "ctrl+j newline", "ctrl + j"], in: near) {
                return AppProfile(kind: .codingAgent, name: "Codex")
            }
            if has(["gemini"], in: title + near) { return AppProfile(kind: .codingAgent, name: "Gemini CLI") }
            if has(["aider"], in: title + near) { return AppProfile(kind: .codingAgent, name: "Aider") }
            if has(["opencode"], in: title + near) { return AppProfile(kind: .codingAgent, name: "opencode") }
            if has(["cursor-agent", "cursor agent"], in: title + near) { return AppProfile(kind: .codingAgent, name: "Cursor Agent") }
            return AppProfile(kind: .terminal, name: ctx.appName ?? "Terminal")
        }

        // Desktop apps.
        let apps: [(String, Kind, String)] = [
            ("com.todesktop.230313mzl4w4u92", .codingAgent, "Cursor"),
            ("com.exafunction.windsurf", .codingAgent, "Windsurf"),
            ("com.openai.codex", .codingAgent, "Codex"),
            ("com.microsoft.vscode", .codingAgent, "VS Code"),
            ("dev.zed.zed", .codingAgent, "Zed"),
            ("com.apple.dt.xcode", .codingAgent, "Xcode"),
            ("com.jetbrains", .codingAgent, "JetBrains"),
            ("com.anthropic.claudefordesktop", .aiChat, "Claude"),
            ("com.openai.chat", .aiChat, "ChatGPT"),
            ("ai.perplexity", .aiChat, "Perplexity"),
            ("com.google.gemini", .aiChat, "Gemini"),
            ("com.apple.mail", .email, "Mail"), ("com.microsoft.outlook", .email, "Outlook"),
            ("com.superhuman", .email, "Superhuman"), ("com.readdle.spark", .email, "Spark"),
            ("com.readdle.smartemail", .email, "Spark"), ("com.mimestream", .email, "Mimestream"),
            ("com.tinyspeck.slackmacgap", .workChat, "Slack"), ("com.microsoft.teams", .workChat, "Teams"),
            ("com.hnc.discord", .workChat, "Discord"),
            ("com.apple.mobilesms", .personalChat, "Messages"), ("net.whatsapp", .personalChat, "WhatsApp"),
            ("desktop.whatsapp", .personalChat, "WhatsApp"), ("ru.keepcoder.telegram", .personalChat, "Telegram"),
            ("org.whispersystems.signal", .personalChat, "Signal"),
            ("notion.id", .docs, "Notion"), ("com.apple.notes", .docs, "Notes"), ("md.obsidian", .docs, "Obsidian"),
            ("com.microsoft.word", .docs, "Word"), ("com.apple.iwork.pages", .docs, "Pages"),
            ("com.linear", .tracker, "Linear"),
        ]
        if !isBrowser(id), let hit = apps.first(where: { id.hasPrefix($0.0) }) {
            // In an IDE the chat panel gets agent formatting; that's where nearly all dictation goes.
            return AppProfile(kind: hit.1, name: hit.2)
        }

        // Browsers: go by the tab title.
        if isBrowser(id) {
            let tabs: [([String], Kind, String)] = [
                (["claude"], .aiChat, "Claude"), (["chatgpt"], .aiChat, "ChatGPT"), (["gemini"], .aiChat, "Gemini"),
                (["perplexity"], .aiChat, "Perplexity"), (["grok"], .aiChat, "Grok"),
                (["lovable"], .codingAgent, "Lovable"), (["bolt.new", "bolt |"], .codingAgent, "Bolt"),
                (["v0 by vercel", "v0.app", " v0 "], .codingAgent, "v0"), (["replit"], .codingAgent, "Replit"),
                (["codex"], .codingAgent, "Codex"),
                (["gmail", "inbox", "outlook", "proton mail", "superhuman"], .email, "email"),
                (["slack", "discord", "microsoft teams"], .workChat, "chat"),
                (["whatsapp", "messenger", "telegram"], .personalChat, "messages"),
                (["linear", "jira", "github", "gitlab", "issue", "pull request"], .tracker, "tracker"),
                (["google docs", "notion", "confluence", "dropbox paper"], .docs, "docs"),
                (["google search", "- google search", "bing", "duckduckgo"], .search, "search"),
            ]
            if let hit = tabs.first(where: { has($0.0, in: title) }) { return AppProfile(kind: hit.1, name: hit.2) }
        }
        return .general
    }

    static func isBrowser(_ id: String) -> Bool {
        ["com.apple.safari", "com.google.chrome", "company.thebrowser", "com.brave.browser", "org.mozilla.firefox",
         "com.microsoft.edgemac", "com.operasoftware", "com.vivaldi", "com.openai.atlas", "ai.perplexity.comet",
         "app.zen-browser"].contains { id.hasPrefix($0) }
    }

    // MARK: Behaviour

    /// Rewrite even short phrases: agent prompts and AI chats benefit from structure.
    var rewritesShortText: Bool { kind == .codingAgent || kind == .aiChat }
    /// Personal tone styles (casual lowercase etc.) only make sense for human messages and prose.
    var appliesTone: Bool { [.email, .workChat, .personalChat, .docs, .general].contains(kind) }
    /// One-liners go in without a final period (commands, search queries, short agent asks).
    var dropsPeriodOnShortText: Bool { [.codingAgent, .terminal, .search, .aiChat].contains(kind) }

    // MARK: Guidance (the prompt engineering)

    var guidance: String? {
        switch kind {
        case .codingAgent:
            return """
            Destination: a prompt to \(name), an AI coding agent. Format it the way strong engineers prompt coding agents:
            - If they describe a problem or situation, keep it as the opening sentence ("The pill animation is laggy."), then the request.
            - State requests directly as instructions. Keep their intent and their own wording ("don't touch" stays "don't touch"); never invent requirements, files, steps or context.
            - Keep every technical detail exact: file paths, function/class/variable names, error messages, commands, flags, versions, URLs.
            - Wrap file paths, commands, code identifiers and literal error text in backticks. "at app dot tsx" → @app.tsx (a file mention).
            - Spoken code: "camel case user id" → `userId`, "snake case user id" → `user_id`, "dash dash force" → `--force`.
            - Three or more distinct asks or constraints MUST become a numbered list (one per line) after the opening sentence. One or two stay as prose.
            - Keep constraints explicit ("don't change the public API", "ask before deleting anything") and keep the reasons they give ("because CI is flaky").
            - Drop thinking-out-loud ("so basically", "I guess", "okay so").
            - Never answer, plan, or write code yourself. No greetings or sign-offs.
            """
        case .aiChat:
            return """
            Destination: a message to \(name), an AI assistant. It is the user's own question or request: never answer it, never respond to it.
            Keep questions as questions. Several asks become a short numbered list. Code terms and commands go in backticks.
            """
        case .terminal:
            return """
            Destination: a shell prompt. Output the literal command line: spoken symbols become characters ("dash dash force" → --force, \
            "pipe" → |, "tilde slash" → ~/), no capitalisation changes, no trailing period, no backticks.
            """
        case .email:
            return "Destination: an email body. Proper sentences and paragraphs. A greeting or sign-off they dictated goes on its own line; never add one."
        case .workChat:
            return "Destination: a work chat message (\(name)). Concise and natural. Keep @mentions and #channels. Never add greetings or sign-offs."
        case .personalChat:
            return "Destination: a text message to a friend. Keep it natural and casual; don't make it formal."
        case .docs:
            return "Destination: a document. Well-formed paragraphs. Use lists or headings only when they dictated structure."
        case .tracker:
            return "Destination: an issue or ticket. Crisp and specific; steps to reproduce become a numbered list; code terms in backticks."
        case .search:
            return "Destination: a search box. Return the query only, no trailing period."
        case .general:
            return nil
        }
    }

    /// Extra few-shot turns for destinations where the format differs a lot from plain prose.
    var examples: [(user: String, assistant: String)] {
        switch kind {
        case .codingAgent:
            return [
                ("Transcript:\nokay so um can you rename the user service to account service and uh update all the imports and then run the tests and tell me if anything breaks",
                 "Rename `UserService` to `AccountService`:\n\n1. Update all the imports.\n2. Run the tests.\n3. Tell me if anything breaks."),
                ("Transcript:\nso the token refresh in the auth middleware is failing when the session expires can you fix that and add a test and don't change the public API",
                 "The token refresh in the auth middleware fails when the session expires. Fix it and add a test. Don't change the public API."),
                ("Transcript:\nrun npm run build and if it fails look at the error in app dot tsx",
                 "Run `npm run build`, and if it fails, look at the error in @app.tsx"),
            ]
        case .aiChat:
            return [
                ("Transcript:\nhey so what's the difference between a mutex and a semaphore and when would I use each",
                 "What's the difference between a mutex and a semaphore, and when would I use each?"),
            ]
        default:
            return []
        }
    }
}
