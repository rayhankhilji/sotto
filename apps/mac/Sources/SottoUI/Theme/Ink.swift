import SwiftUI

// Stand-in for the v2 tokens design's generator will emit (DIRECTION-v2 "Tokens to add"). Same names, same
// numbers; delete this block when Tokens.generated.swift carries them.
extension SottoTokens {
    public enum Spring {
        public static let pop = Animation.spring(response: 0.30, dampingFraction: 0.68)
        public static let snappy = Animation.spring(response: 0.26, dampingFraction: 0.80)
        public static let morph = Animation.spring(response: 0.42, dampingFraction: 0.84)
    }

    public enum Instrument {
        /// graphite-950; drawn at 97% (100% under Reduce Transparency).
        public static let surface = RGBA(0.059, 0.063, 0.075, 1)
        public static let ink = RGBA(1, 1, 1, 0.92)
        public static let inkSecondary = RGBA(1, 1, 1, 0.55)
        public static let inkTertiary = RGBA(1, 1, 1, 0.40)
        public static let inkHairline = RGBA(1, 1, 1, 0.08)
    }
}

/// The instrument's colours: always graphite, in light and dark mode alike.
enum Ink {
    static let surface = Color(nsColor: SottoTokens.Instrument.surface.nsColor)
    static let primary = Color(nsColor: SottoTokens.Instrument.ink.nsColor)
    static let secondary = Color(nsColor: SottoTokens.Instrument.inkSecondary.nsColor)
    static let tertiary = Color(nsColor: SottoTokens.Instrument.inkTertiary.nsColor)
    static let hairline = Color(nsColor: SottoTokens.Instrument.inkHairline.nsColor)
    static let signal = Theme.color(Theme.C.signal)
    /// The spec's other white alphas (body text 88%, labels 50%...).
    static func white(_ alpha: Double) -> Color { Color.white.opacity(alpha) }
}

/// Springs from the tokens; under Reduce Motion every movement becomes a 120 ms cross-fade.
public enum Motion {
    public static let fade = Animation.linear(duration: 0.12)
    public static func pop(_ reduce: Bool) -> Animation { reduce ? fade : SottoTokens.Spring.pop }
    public static func snappy(_ reduce: Bool) -> Animation { reduce ? fade : SottoTokens.Spring.snappy }
    public static func morph(_ reduce: Bool) -> Animation { reduce ? fade : SottoTokens.Spring.morph }
    /// `ease.exit`, 140 ms: cancel and drop.
    public static let exit = Animation.timingCurve(0.4, 0, 1, 1, duration: 0.14)
    /// `ease.out`.
    public static func easeOut(_ duration: Double) -> Animation { .timingCurve(0.22, 1, 0.36, 1, duration: duration) }
}

/// The instrument's ground: solid graphite, a 0.5 pt top highlight, a 0.5 pt dark outer stroke, one shadow.
/// No glass: long text needs a solid ground, and it's cheaper.
struct InstrumentSurface: View {
    let radius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape.fill(Ink.surface.opacity(reduceTransparency ? 1 : 0.97))
            .overlay(shape.strokeBorder(LinearGradient(colors: [Ink.hairline, .clear], startPoint: .top, endPoint: .center), lineWidth: 0.5))
            .overlay(shape.inset(by: -0.5).strokeBorder(Color.black.opacity(0.4), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.35), radius: 16, x: 0, y: 12)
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
                    .foregroundStyle(Ink.surface)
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
