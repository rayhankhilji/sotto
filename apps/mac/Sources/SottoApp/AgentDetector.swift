import AppKit
import SottoKit
import SottoUI

/// The agents installed on this Mac, for Home's headline, one per agent: its desktop app by bundle id (whose
/// installed icon shows), else its CLI found in the usual install directories (shown with the agent's bundled
/// brand icon).
@MainActor
enum AgentDetector {
    private static let apps: [(name: String, bundleId: String, agent: AgentKind)] = [
        ("Claude", "com.anthropic.claudefordesktop", .claudeCode),
        ("ChatGPT", "com.openai.chat", .codex),
        ("Cursor", "com.todesktop.230313mzl4w4u92", .cursor),
    ]

    private static let clis: [(name: String, command: String, agent: AgentKind)] = [
        ("Claude Code", "claude", .claudeCode), ("Codex", "codex", .codex), ("Gemini CLI", "gemini", .geminiCLI),
        ("Cursor CLI", "cursor-agent", .cursor),
    ]

    /// A GUI app's PATH is minimal, so look where installers put these.
    private static var directories: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/.local/bin", "\(home)/.claude/local", "\(home)/.bun/bin",
                "\(home)/.npm-global/bin", "\(home)/.volta/bin"]
    }

    static func detect() -> [AppModel.DetectedAgent] {
        let workspace = NSWorkspace.shared
        let fm = FileManager.default
        var agents: [AppModel.DetectedAgent] = []
        for app in apps where workspace.urlForApplication(withBundleIdentifier: app.bundleId) != nil {
            agents.append(.init(name: app.name, bundleId: app.bundleId, agent: app.agent))
        }
        for cli in clis where !agents.contains(where: { $0.agent == cli.agent })
            && directories.contains(where: { fm.isExecutableFile(atPath: "\($0)/\(cli.command)") }) {
            agents.append(.init(name: cli.name, agent: cli.agent))
        }
        return agents
    }
}
