import AppKit
import SottoKit
import SwiftUI

/// The window's icons by role come from design's generated set (`SottoIcons.generated.swift`).
extension AppModel.Section {
    var icon: SottoIcon {
        switch self {
        case .home: .home
        case .agents: .agents
        case .usage: .usage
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

/// What identifies an app or agent (DIRECTION-v3 §12, design/brand-icons/SOURCE.md): the real installed app
/// icon always wins; else the agent's own app if it's installed (Claude for Claude Code, ChatGPT or Codex for
/// Codex, Cursor); else the company's own icon bundled from design as a squircle tile (`BrandTile`); else a
/// neutral tile with the app glyph. No agent tints (v4 §2): agents are told apart by their icons.
/// Sizes: 28 pt in agent cards, 20 in the Home headline's stack and in rows, 16 in chips and retarget tabs.
/// `edged` gives every kind of icon the raised hairline (the headline stack); mark tiles always have it.
struct BrandIcon: View {
    var bundleId: String?
    var agent: AgentKind?
    var size: CGFloat = Theme.Layout.icon
    var edged = false

    var body: some View {
        Group {
            if let image = Self.image(bundleId: bundleId, agent: agent) {
                Image(nsImage: image).resizable().interpolation(.high).frame(width: size, height: size)
                    .hairline(Theme.appIconRadius(size), color: edged ? Theme.lineRaised : .clear)
            } else if let brand = Self.brand(bundleId: bundleId, agent: agent), let image = BrandImages.shared.image(brand) {
                BrandTile(image: image, fit: brand.fit, size: size, edged: edged)
            } else {
                SottoIconImage(icon: .app, size: size * (1 - 2 * BrandIconCatalog.markPadding))
                    .foregroundStyle(Theme.textTertiary)
                    .frame(width: size, height: size)
                    .background(Theme.raised, in: Theme.shape(Theme.appIconRadius(size)))
                    .hairline(Theme.appIconRadius(size), color: Theme.lineRaised)
            }
        }
        .accessibilityHidden(true)
    }

    static func brand(bundleId: String?, agent: AgentKind?) -> BrandIconCatalog.Brand? {
        bundleId.flatMap(BrandIconCatalog.brand(forBundleId:)) ?? agent.flatMap(BrandIconCatalog.brand(for:))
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

/// A catalog harness's icon, by the same rule as `BrandIcon`: its installed app's icon; else, for the agents
/// Sotto bundles, the company's own icon; else a neutral tile with the provider's initial. Never a drawn logo.
struct HarnessIcon: View {
    let entry: TargetCatalog.Entry
    var size: CGFloat = Theme.Layout.icon
    var edged = false

    var body: some View {
        Group {
            if let image = Self.image(entry) {
                Image(nsImage: image).resizable().interpolation(.high).frame(width: size, height: size)
                    .hairline(Theme.appIconRadius(size), color: edged ? Theme.lineRaised : .clear)
            } else if let brand = BrandIconCatalog.brand(for: entry), let image = BrandImages.shared.image(brand) {
                BrandTile(image: image, fit: brand.fit, size: size, edged: edged)
            } else {
                Text(entry.initial)
                    .textStyle(size >= Theme.Layout.icon ? .label : .caption, weight: .semibold)
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: size, height: size)
                    .background(Theme.raised, in: Theme.shape(Theme.appIconRadius(size)))
                    .hairline(Theme.appIconRadius(size), color: Theme.lineRaised)
            }
        }
        .accessibilityHidden(true)
    }

    /// The harness's own apps, then (for a harness that is a contract agent) that agent's desktop apps.
    @MainActor static func image(_ entry: TargetCatalog.Entry) -> NSImage? {
        let own = entry.id == entry.wireAgent.rawValue ? BrandIcon.agentApps[entry.wireAgent] ?? [] : []
        return (entry.bundleIds + own).lazy.compactMap { InstalledApp.lookup($0).icon }.first
    }
}

/// A model provider's tile, for a multi-model harness that has no provider of its own: the provider's bundled
/// mark (Anthropic, OpenAI, Google), else its initial on a `raised` squircle, like `HarnessIcon`'s fallback.
struct ProviderTile: View {
    let provider: String
    var size: CGFloat = Theme.Layout.iconSmall

    var body: some View {
        Group {
            if let brand = BrandIconCatalog.brand(forProvider: provider), let image = BrandImages.shared.image(brand) {
                BrandTile(image: image, fit: brand.fit, size: size)
            } else {
                Text(String(HarnessUse.providerName(provider).prefix(1)))
                    .textStyle(size >= Theme.Layout.icon ? .label : .caption, weight: .semibold)
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: size, height: size)
                    .background(Theme.raised, in: Theme.shape(Theme.appIconRadius(size)))
                    .hairline(Theme.appIconRadius(size), color: Theme.lineRaised)
            }
        }
        .accessibilityLabel(HarnessUse.providerName(provider))
    }
}

/// A bundled brand icon as a macOS squircle (a continuous corner of 22.5%): a `full` app icon clipped to it, a
/// `mark` centred on a `raised` tile with 16% padding and the raised hairline, so every app reads as one shape.
struct BrandTile: View {
    let image: NSImage
    let fit: BrandIconCatalog.Fit
    let size: CGFloat
    var edged = false

    var body: some View {
        let radius = Theme.appIconRadius(size)
        switch fit {
        case .full:
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
                .frame(width: size, height: size)
                .clipShape(Theme.shape(radius))
                .hairline(radius, color: edged ? Theme.lineRaised : .clear)
        case .mark:
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .padding(size * BrandIconCatalog.markPadding)
                .frame(width: size, height: size)
                .background(Theme.raised, in: Theme.shape(radius))
                .hairline(radius, color: Theme.lineRaised)
        }
    }
}

/// The bundled brand icons (`Contents/Resources/BrandIcons`, copied by bundle.sh), each decoded once.
@MainActor
final class BrandImages {
    static let shared = BrandImages()
    private var cache: [BrandIconCatalog.Brand: NSImage?] = [:]
    private let folder = Bundle.main.resourceURL?.appendingPathComponent("BrandIcons")

    func image(_ brand: BrandIconCatalog.Brand) -> NSImage? {
        if let hit = cache[brand] { return hit }
        let image = folder.flatMap { NSImage(contentsOf: $0.appendingPathComponent(brand.file)) }
        cache[brand] = image
        return image
    }
}
