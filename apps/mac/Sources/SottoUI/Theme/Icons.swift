import AppKit
import SottoKit
import SwiftUI

/// The window's icons by role come from design's generated set (`SottoIcons.generated.swift`).
extension AppModel.Section {
    var icon: SottoIcon {
        switch self {
        case .home: .home
        case .agents: .agents
        case .lexicon: .lexicon
        case .shortcuts: .shortcuts
        }
    }
}

extension AppModel.SettingsPane {
    var icon: SottoIcon {
        switch self {
        case .general: .general
        case .dictation: .dictation
        case .models: .models
        case .privacy: .privacy
        case .account: .account
        }
    }
}

/// What identifies an app or agent (DIRECTION-v3 §12): the real installed app icon always wins; else the
/// agent's own app if it's installed (Claude for Claude Code, ChatGPT or Codex for Codex, Cursor); else its
/// Simple Icons mark in the agent's tint; else, for marks Simple Icons doesn't have (OpenAI), the tint alone.
struct BrandIcon: View {
    var bundleId: String?
    var agent: AgentKind?
    var size: CGFloat = 20

    var body: some View {
        if let image = Self.image(bundleId: bundleId, agent: agent) {
            Image(nsImage: image).resizable().interpolation(.high).frame(width: size, height: size).accessibilityHidden(true)
        } else if let brand = agent.flatMap({ Self.brands[$0] }) {
            SottoBrandShape(brand: brand)
                .fill(AgentTint.color(agent))
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            let tint = AgentTint.color(agent)
            Text(String(AgentPill.name(agent).prefix(1)))
                .font(.system(size: size * 0.5, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(tint.opacity(0.16), in: Circle())
                .overlay(Circle().strokeBorder(tint.opacity(0.35), lineWidth: 1))
                .accessibilityHidden(true)
        }
    }

    static let brands: [AgentKind: SottoBrand] = [.claudeCode: .claude, .cursor: .cursor, .geminiCLI: .googlegemini]

    /// The agents' own desktop apps, tried in order.
    static let agentApps: [AgentKind: [String]] = [
        .claudeCode: ["com.anthropic.claudefordesktop"],
        .codex: ["com.openai.codex", "com.openai.chat"],
        .cursor: ["com.todesktop.230313mzl4w4u92"],
    ]

    @MainActor static func image(bundleId: String?, agent: AgentKind?) -> NSImage? {
        let candidates = [bundleId].compactMap { $0 } + (agent.flatMap { agentApps[$0] } ?? [])
        return candidates.lazy.compactMap { InstalledApp.lookup($0).icon }.first
    }
}
