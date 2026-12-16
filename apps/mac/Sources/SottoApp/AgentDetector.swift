import AppKit
import SottoUI

/// The agents installed on this Mac, for Home's headline: the agent apps by bundle id with their own icons,
/// and the agent CLIs found in the usual install directories, shown together under Terminal's icon.
@MainActor
enum AgentDetector {
    private static let apps: [(name: String, bundleId: String)] = [
        ("Claude", "com.anthropic.claudefordesktop"),
        ("ChatGPT", "com.openai.chat"),
        ("Cursor", "com.todesktop.230313mzl4w4u92"),
    ]

    private static let clis: [(name: String, command: String)] = [
        ("Claude Code", "claude"), ("Codex", "codex"), ("Gemini CLI", "gemini"), ("Cursor CLI", "cursor-agent"),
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
        let found = clis.filter { cli in directories.contains { fm.isExecutableFile(atPath: "\($0)/\(cli.command)") } }
        var agents: [AppModel.DetectedAgent] = []
        if !found.isEmpty, let terminal = workspace.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
            agents.append(.init(name: found.map(\.name).joined(separator: ", "), icon: workspace.icon(forFile: terminal.path)))
        }
        for app in apps {
            guard let url = workspace.urlForApplication(withBundleIdentifier: app.bundleId) else { continue }
            agents.append(.init(name: app.name, icon: workspace.icon(forFile: url.path)))
        }
        return agents
    }
}
