import AppKit
import SottoKit
import SwiftUI

/// The window's colours (DIRECTION-v3 §10): design's window tokens, with dark mode taken to true black. The
/// window is `#000000`, cards `#0A0A0B` with a 1 px white-7% edge and a white-5% top highlight, hover
/// `#111113`; secondary text is white 56%, tertiary 36%. Light mode keeps design's values. The roles §10 adds
/// live here until design's tokens carry them.
public enum WindowInk {
    private typealias W = SottoTokens.Window
    public typealias Pair = SottoTokens.ColorPair
    public typealias RGBA = SottoTokens.RGBA

    private static func dark(_ pair: Pair, _ dark: RGBA) -> Pair { Pair(light: pair.light, dark: dark) }

    public static let sidebar = dark(W.sidebar, RGBA(0, 0, 0, 1))
    public static let content = dark(W.content, RGBA(0, 0, 0, 1))
    public static let contentEdge = W.contentEdge
    public static let card = Pair(light: RGBA(0.961, 0.961, 0.969, 1), dark: RGBA(0.039, 0.039, 0.043, 1))
    public static let cardHover = dark(W.cardHover, RGBA(0.067, 0.067, 0.075, 1))
    /// A card's 1 px edge.
    public static let cardEdge = Pair(light: RGBA(0, 0, 0, 0.05), dark: RGBA(1, 1, 1, 0.07))
    /// Light catching a card's top edge; none in light mode.
    public static let cardHighlight = Pair(light: RGBA(1, 1, 1, 0), dark: RGBA(1, 1, 1, 0.05))
    public static let control = W.control
    public static let selection = W.selection
    public static let line = W.line
    public static let text = W.text
    public static let textSecondary = dark(W.textSecondary, RGBA(1, 1, 1, 0.56))
    public static let textTertiary = dark(W.textTertiary, RGBA(1, 1, 1, 0.36))
    public static let primary = W.primary
    public static let onPrimary = W.onPrimary
    public static let accent = W.accent
    public static let success = W.success
    public static let toggleOff = W.toggleOff
    public static let sheet = dark(W.sheet, RGBA(0.039, 0.039, 0.043, 1))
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
