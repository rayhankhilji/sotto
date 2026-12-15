import SwiftUI

/// The instrument's colours (`SottoTokens.Instrument`): always graphite, in light and dark mode alike.
enum Ink {
    private typealias T = SottoTokens.Instrument
    static let surface = T.surface.color
    static let surfaceSolid = T.surfaceSolid.color
    static let raised = T.surfaceRaised.color
    static let highlight = T.highlight.color
    static let stroke = T.stroke.color
    static let primary = T.ink.color
    static let strong = T.inkStrong.color
    static let body = T.inkBody.color
    static let secondary = T.inkSecondary.color
    static let tertiary = T.inkTertiary.color
    static let hairline = T.inkHairline.color
    static let onInk = T.onInk.color
    static let signal = T.signal.color
    static let glow = T.signalGlow.color
    static let danger = T.danger.color
    /// White at an alpha the tokens don't name: hover and focus states, the meter's per-bar fade.
    static func white(_ alpha: Double) -> Color { T.inkStrong.color.opacity(alpha) }
}

/// Springs from the tokens; under Reduce Motion every movement becomes a 120 ms cross-fade.
public enum Motion {
    public static let fade = Animation.linear(duration: SottoTokens.Duration.fast)
    public static func pop(_ reduce: Bool) -> Animation { reduce ? fade : SottoTokens.Spring.pop }
    public static func snappy(_ reduce: Bool) -> Animation { reduce ? fade : SottoTokens.Spring.snappy }
    public static func morph(_ reduce: Bool) -> Animation { reduce ? fade : SottoTokens.Spring.morph }
    /// `ease.exit`, 140 ms: cancel and drop.
    public static let exit = SottoTokens.Easing.exit.animation(duration: SottoTokens.Duration.exit)
    /// `ease.out`.
    public static func easeOut(_ duration: Double) -> Animation { SottoTokens.Easing.out.animation(duration: duration) }
}

/// The instrument's ground: solid graphite, a 0.5 pt top highlight, a 0.5 pt dark outer stroke, one shadow.
/// No glass: long text needs a solid ground, and it's cheaper.
struct InstrumentSurface: View {
    let radius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let shadow = SottoTokens.Shadows.instrument[0]
        shape.fill(reduceTransparency ? Ink.surfaceSolid : Ink.surface)
            .overlay(shape.strokeBorder(LinearGradient(colors: [Ink.highlight, .clear], startPoint: .top, endPoint: .center), lineWidth: 0.5))
            .overlay(shape.inset(by: -0.5).strokeBorder(Ink.stroke, lineWidth: 0.5))
            // CSS blur is twice SwiftUI's radius.
            .shadow(color: shadow.color.color, radius: shadow.blur / 2, x: shadow.x, y: shadow.y)
    }
}

/// The error shake: ±4 pt, two cycles per step of `travel`.
struct Shake: GeometryEffect {
    var travel: CGFloat
    var animatableData: CGFloat {
        get { travel }
        set { travel = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 4 * sin(travel * .pi * 4), y: 0))
    }
}

/// A hint on the instrument: the solid keycap for the primary action, plain mono for the rest.
struct InkHint: View {
    let text: String
    var primary = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            if primary {
                Text(text)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Ink.onInk)
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(Ink.primary, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else {
                Text(text)
                    .font(Theme.mono(size: 11))
                    .foregroundStyle(Ink.tertiary)
                    .frame(height: 22)
            }
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
    }
}
