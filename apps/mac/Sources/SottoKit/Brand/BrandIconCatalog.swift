import Foundation

/// Each company's own icon, bundled from design/brand-icons (provenance in its SOURCE.md) as the fallback when
/// the app isn't installed or is a CLI. The installed app's icon always wins. A `full` file is a whole app icon,
/// clipped to the squircle; a `mark` ships without a tile and sits centred on a neutral tile with 16% padding.
public enum BrandIconCatalog {
    public enum Fit: Sendable { case full, mark }

    public enum Brand: String, CaseIterable, Sendable {
        case claude, codex, cursor, gemini, github, ghostty, iterm2, linear, vscode, warp, zed

        /// The file name in `Contents/Resources/BrandIcons`, as design ships it.
        public var file: String {
            switch self {
            case .ghostty: "ghostty.svg"
            case .iterm2: "iterm2.jpg"
            default: "\(rawValue).png"
            }
        }

        public var fit: Fit {
            switch self {
            case .claude, .cursor, .github, .iterm2, .linear, .warp: .full
            case .codex, .gemini, .ghostty, .vscode, .zed: .mark
            }
        }
    }

    /// Padding around a `mark` on its tile, as a fraction of the tile's side.
    public static let markPadding = 0.16

    /// The agent's brand. Codex uses OpenAI's icon; "other" has none.
    public static func brand(for agent: AgentKind) -> Brand? {
        switch agent {
        case .claudeCode: .claude
        case .codex: .codex
        case .cursor: .cursor
        case .geminiCLI: .gemini
        default: nil
        }
    }

    /// A catalog harness's bundled icon: its app's brand by bundle id, else the contract agent's when the harness
    /// is that agent itself. Everything else gets a neutral tile; Sotto never draws a third-party logo.
    public static func brand(for entry: TargetCatalog.Entry) -> Brand? {
        if let brand = entry.bundleIds.lazy.compactMap(brand(forBundleId:)).first { return brand }
        return entry.id == entry.wireAgent.rawValue ? brand(for: entry.wireAgent) : nil
    }

    /// The brand of an app by bundle id, for apps that aren't installed here (a history entry from another Mac).
    /// A model provider's mark, for the providers whose brand is bundled; the rest show their initial.
    public static func brand(forProvider id: String) -> Brand? {
        switch id {
        case "anthropic": .claude
        case "openai": .codex
        case "google": .gemini
        default: nil
        }
    }

    public static func brand(forBundleId id: String) -> Brand? {
        switch id {
        case "com.anthropic.claudefordesktop": .claude
        case "com.openai.codex", "com.openai.chat": .codex
        case "com.todesktop.230313mzl4w4u92": .cursor
        case "com.github.GitHubClient": .github
        case "com.mitchellh.ghostty": .ghostty
        case "com.googlecode.iterm2": .iterm2
        case "com.linear": .linear
        case "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders": .vscode
        case "dev.warp.Warp-Stable", "dev.warp.Warp-Preview": .warp
        case "dev.zed.Zed", "dev.zed.Zed-Preview": .zed
        default: nil
        }
    }
}
