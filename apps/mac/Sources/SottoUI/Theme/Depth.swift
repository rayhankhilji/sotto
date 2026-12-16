import AppKit
import SottoKit
import SwiftUI

/// The window's colours (DIRECTION-v3 §10), forwarded from design's window tokens: true black in dark mode,
/// cards `#0A0A0B` with a 1 pt white-7% edge and a white-5% top highlight. Text that has to be read uses
/// `textTertiary` (white 50%, 4.5:1 on every dark surface) or stronger; `textQuiet` (white 36%) is for
/// separators, disabled controls and decoration only.
public enum WindowInk {
    private typealias W = SottoTokens.Window
    public typealias Pair = SottoTokens.ColorPair
    public typealias RGBA = SottoTokens.RGBA

    public static let sidebar = W.sidebar
    public static let content = W.content
    public static let contentEdge = W.contentEdge
    public static let card = W.card
    public static let cardHover = W.cardHover
    /// A card's 1 pt edge.
    public static let cardEdge = W.cardEdge
    /// Light catching a card's top edge; none in light mode.
    public static let cardHighlight = W.cardHighlight
    public static let control = W.control
    public static let selection = W.selection
    public static let line = W.line
    public static let text = W.text
    public static let textSecondary = W.textSecondary
    public static let textTertiary = W.textTertiary
    public static let textQuiet = W.textQuiet
    public static let primary = W.primary
    public static let onPrimary = W.onPrimary
    public static let accent = W.accent
    public static let success = W.success
    public static let toggleOff = W.toggleOff
    public static let sheet = W.sheet
    public static let scrim = W.scrim
    /// Failures, and the mark's edge on white (the v2 palette's roles).
    public static let danger = SottoTokens.Colors.danger
    public static let dangerTint = SottoTokens.Colors.dangerTint
    public static let signalEdge = SottoTokens.Colors.signalEdge
    /// The splash behind Home and the sheet: yellow into warm amber.
    public static let bloom = [RGBA(0.973, 0.847, 0.286, 1), RGBA(0.961, 0.62, 0.184, 1)]
}

extension View {
    /// The soft glow on display text (headline, stat numbers, card titles) in dark mode: 18 px of white at 22%
    /// over 2 px at 30%. Body text never glows.
    public func glow() -> some View { modifier(DisplayGlow()) }

    /// A card on true black: its fill, a 1 px edge and the top highlight, in one shape.
    func raisedCard(radius: CGFloat = 16, hovered: Bool = false) -> some View {
        modifier(RaisedCard(radius: radius, hovered: hovered))
    }
}

struct DisplayGlow: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        // CSS blur is twice SwiftUI's radius.
        if scheme == .dark {
            content.shadow(color: .white.opacity(0.3), radius: 1).shadow(color: .white.opacity(0.22), radius: 9)
        } else {
            content
        }
    }
}

struct RaisedCard: ViewModifier {
    let radius: CGFloat
    let hovered: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(Theme.color(hovered ? WindowInk.cardHover : WindowInk.card), in: shape)
            .overlay {
                ZStack {
                    shape.strokeBorder(Theme.color(WindowInk.cardEdge), lineWidth: 1)
                    // The top inner highlight: a 1 px line that fades out down the sides.
                    shape.inset(by: 1).strokeBorder(LinearGradient(colors: [Theme.color(WindowInk.cardHighlight), .clear],
                                                                    startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.12)),
                                                     lineWidth: 1)
                }
                .allowsHitTesting(false)
            }
    }
}

/// One large soft bloom of the accent behind the top of a page (DIRECTION-v3 §11): 12% opacity, blurred
/// 120 px, drifting a few percent over 40 s and parallaxing with `scroll`. Core Animation moves the rendered
/// bloom, so drifting costs no redraws. Still under Reduce Motion.
struct AccentBloom: View {
    var scroll: CGFloat = 0
    @State private var drift = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let colors = WindowInk.bloom.map(\.color)
        GeometryReader { geo in
            let w = geo.size.width
            Ellipse()
                .fill(RadialGradient(colors: [colors[0], colors[1].opacity(0.6), .clear], center: .center,
                                     startRadius: 0, endRadius: w * 0.32))
                .frame(width: w * 0.8, height: w * 0.42)
                .blur(radius: 60)
                .opacity(scheme == .dark ? 0.13 : 0.1)
                .offset(x: drift ? w * 0.03 : -w * 0.03, y: (drift ? 12 : -12) - w * 0.12 - scroll * 0.2)
                .frame(width: w, alignment: .top)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 20).repeatForever(autoreverses: true)) { drift = true }
        }
    }
}

/// A blurred landscape behind a feature card (DIRECTION-v3 §11): a tiny JPEG scaled up under a heavy blur,
/// with a black gradient so text on it stays legible. Draws nothing when no aura is installed.
struct AuraImage: View {
    /// Picks the aura; the same seed always gets the same one.
    let seed: String
    var tint: Color?

    var body: some View {
        if let image = Auras.shared.image(for: seed) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.medium)
                .aspectRatio(contentMode: .fill)
                .blur(radius: 18, opaque: true)
                .saturation(1.15)
                .overlay {
                    if let tint { tint.opacity(0.18).blendMode(.overlay) }
                }
                .overlay(LinearGradient(colors: [.black.opacity(0.15), .black.opacity(0.72)], startPoint: .top, endPoint: .bottom))
                .clipped()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// The bundled auras (design/auras) and any the user drops in `~/Library/Application Support/Sotto/Auras/`,
/// which take precedence. Listed once per launch; each image is decoded once.
@MainActor
final class Auras {
    static let shared = Auras()
    private var cache: [URL: NSImage] = [:]
    private lazy var bundled = AuraCatalog.files(in: [Bundle.main.resourceURL?.appendingPathComponent("Auras")].compactMap { $0 })
    private lazy var user = AuraCatalog.files(in: [AuraCatalog.userFolder()].compactMap { $0 })

    func image(for seed: String) -> NSImage? {
        guard let url = AuraCatalog.pick(seed: seed, user: user, bundled: bundled) else { return nil }
        if let hit = cache[url] { return hit }
        let image = NSImage(contentsOf: url)
        cache[url] = image
        return image
    }
}

/// Each agent's tint (DIRECTION-v3 §11), at low saturation: its chip, its history rule, its aura. Yellow
/// stays "Sotto added this".
enum AgentTint {
    static func pair(_ agent: AgentKind?) -> SottoTokens.ColorPair {
        typealias RGBA = SottoTokens.RGBA
        return switch agent {
        case .claudeCode: .init(light: RGBA(0.69, 0.4, 0.31, 1), dark: RGBA(0.86, 0.56, 0.45, 1)) // terracotta
        case .codex: .init(light: RGBA(0.29, 0.55, 0.46, 1), dark: RGBA(0.78, 0.94, 0.87, 1)) // white-mint
        case .cursor: .init(light: RGBA(0.45, 0.42, 0.6, 1), dark: RGBA(0.78, 0.76, 0.9, 1)) // silver-violet
        case .geminiCLI: .init(light: RGBA(0.36, 0.4, 0.78, 1), dark: RGBA(0.64, 0.68, 0.98, 1)) // blue-violet
        case .other, nil: SottoTokens.Window.textSecondary
        }
    }

    static func color(_ agent: AgentKind?) -> Color { pair(agent).color }
}
