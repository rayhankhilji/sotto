import AppKit
import SottoKit
import SwiftUI

/// The window's UI icons (DIRECTION-v3 §12) by role. Design's 20 pt line set (1.6 stroke, rounded, on the
/// Settle curve) replaces these SF Symbols role by role as it lands; views name roles, never symbols.
enum UIIcon {
    case home, agents, lexicon, shortcuts
    case general, dictation, models, privacy, account
    case microphone, github
    case more

    var symbol: String {
        switch self {
        case .home: "house"
        case .agents: "terminal"
        case .lexicon: "book.closed"
        case .shortcuts: "command"
        case .general: "gearshape"
        case .dictation: "waveform"
        case .models: "cpu"
        case .privacy: "lock"
        case .account: "person.crop.circle"
        case .microphone: "mic"
        case .github: "arrow.triangle.branch"
        case .more: "ellipsis"
        }
    }
}

extension AppModel.Section {
    var icon: UIIcon {
        switch self {
        case .home: .home
        case .agents: .agents
        case .lexicon: .lexicon
        case .shortcuts: .shortcuts
        }
    }
}

extension AppModel.SettingsPane {
    var icon: UIIcon {
        switch self {
        case .general: .general
        case .dictation: .dictation
        case .models: .models
        case .privacy: .privacy
        case .account: .account
        }
    }
}

struct Icon: View {
    let icon: UIIcon
    var size: CGFloat = 18
    var weight: Font.Weight = .regular

    var body: some View {
        Image(systemName: icon.symbol).font(.system(size: size, weight: weight)).accessibilityHidden(true)
    }
}

/// What identifies an app or agent (DIRECTION-v3 §12): the real installed app icon always wins; else the
/// agent's own app if it's installed (Claude for Claude Code, ChatGPT or Codex for Codex, Cursor); else a
/// mark in the agent's tint. Design's brand marks take the last place as they land.
struct BrandIcon: View {
    var bundleId: String?
    var agent: AgentKind?
    var size: CGFloat = 20

    var body: some View {
        if let image = Self.image(bundleId: bundleId, agent: agent) {
            Image(nsImage: image).resizable().interpolation(.high).frame(width: size, height: size).accessibilityHidden(true)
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
