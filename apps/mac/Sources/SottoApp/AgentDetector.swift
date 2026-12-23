import AppKit
import SottoKit
import SottoUI

/// The catalog harnesses installed on this Mac (catalog/targets.json): an app by bundle id, else a CLI by its
/// process name in the usual install directories.
@MainActor
enum AgentDetector {
    /// A GUI app's PATH is minimal, so look where installers put these.
    private static var directories: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/.local/bin", "\(home)/.claude/local", "\(home)/.bun/bin",
                "\(home)/.npm-global/bin", "\(home)/.volta/bin", "\(home)/.cargo/bin", "\(home)/go/bin"]
    }

    static func detect() -> [TargetCatalog.Entry] {
        let workspace = NSWorkspace.shared
        let fm = FileManager.default
        return HarnessUse.installed(appExists: { workspace.urlForApplication(withBundleIdentifier: $0) != nil },
                                    isExecutable: { fm.isExecutableFile(atPath: $0) },
                                    directories: directories)
    }
}
