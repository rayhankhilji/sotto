import SottoKit
import SwiftUI

// Stand-in for the v3 tokens design's generator will emit (DIRECTION-v3 palette and motion). Same names,
// same numbers; delete this block when Tokens.generated.swift carries them. `Spring.morph` already exists
// and takes v3's 0.46/0.80 when the tokens regenerate.
extension SottoTokens {
    public enum Overlay {
        public static let surface = RGBA(0, 0, 0, 1)
        public static let stroke = RGBA(1, 1, 1, 0.14)
        public static let raised = RGBA(0.110, 0.110, 0.118, 1)
        public static let raisedHover = RGBA(0.173, 0.173, 0.180, 1)
        public static let text = RGBA(1, 1, 1, 1)
        public static let textSecondary = RGBA(0.631, 0.631, 0.651, 1)
        public static let textTertiary = RGBA(0.431, 0.431, 0.451, 1)
        public static let accent = RGBA(0.973, 0.847, 0.286, 1)
        public static let danger = RGBA(1, 0.271, 0.227, 1)
        public static let primary = RGBA(1, 1, 1, 1)
        public static let onPrimary = RGBA(0, 0, 0, 1)
        public static let primaryKey = RGBA(0.898, 0.898, 0.918, 1)
        /// The listening rim, a conic gradient: pink, lavender, cyan, cream, back to pink.
        public static let rim = [RGBA(0.961, 0.545, 0.851, 1), RGBA(0.659, 0.549, 1, 1), RGBA(0.475, 0.824, 0.949, 1),
                                 RGBA(0.957, 0.910, 0.722, 1), RGBA(0.961, 0.545, 0.851, 1)]
    }
}

extension SottoTokens.Spring {
    /// Appear: visible overshoot.
    public static var appear: Animation { .spring(response: 0.38, dampingFraction: 0.72) }
    public static var settle: Animation { .spring(response: 0.30, dampingFraction: 0.88) }
}

/// The window's colours (DIRECTION-v3 §4): black and `#1C1C1E` rows in dark mode, white and `#F2F2F7` rows
/// in light, black primary buttons in light. `Theme.C` resolves here, so every window view follows.
public enum Palette {
    public typealias P = SottoTokens.ColorPair
    public typealias V = SottoTokens.RGBA
    public static let bg = P(light: V(1, 1, 1, 1), dark: V(0, 0, 0, 1))
    public static let surface = P(light: V(0.949, 0.949, 0.969, 1), dark: V(0.110, 0.110, 0.118, 1))
    public static let surfaceSunken = P(light: V(0.898, 0.898, 0.918, 1), dark: V(0.173, 0.173, 0.180, 1))
    public static let line = P(light: V(0, 0, 0, 0.08), dark: V(1, 1, 1, 0.10))
    public static let lineStrong = P(light: V(0, 0, 0, 0.16), dark: V(1, 1, 1, 0.18))
    public static let text = P(light: V(0, 0, 0, 1), dark: V(1, 1, 1, 1))
    public static let textSecondary = P(light: V(0.431, 0.431, 0.451, 1), dark: V(0.631, 0.631, 0.651, 1))
    public static let textTertiary = P(light: V(0.486, 0.486, 0.502, 1), dark: V(0.431, 0.431, 0.451, 1))
    public static let textSpoken = textSecondary
    public static let primary = P(light: V(0, 0, 0, 1), dark: V(1, 1, 1, 1))
    public static let onPrimary = P(light: V(1, 1, 1, 1), dark: V(0, 0, 0, 1))
    public static let signal = P(light: V(0.973, 0.847, 0.286, 1), dark: V(0.973, 0.847, 0.286, 1))
    public static let signalEdge = SottoTokens.Colors.signalEdge
    public static let success = SottoTokens.Colors.success
    public static let successTint = SottoTokens.Colors.successTint
    public static let danger = P(light: V(1, 0.231, 0.188, 1), dark: V(1, 0.271, 0.227, 1))
    public static let dangerTint = P(light: V(1, 0.231, 0.188, 0.10), dark: V(1, 0.271, 0.227, 0.14))
}

/// The overlay's colours: always dark.
enum Ink {
    private typealias O = SottoTokens.Overlay
    static let surface = O.surface.color
    static let stroke = O.stroke.color
    static let raised = O.raised.color
    static let raisedHover = O.raisedHover.color
    static let text = O.text.color
    static let secondary = O.textSecondary.color
    static let tertiary = O.textTertiary.color
    static let accent = O.accent.color
    static let danger = O.danger.color
    static let primary = O.primary.color
    static let onPrimary = O.onPrimary.color
    static let primaryKey = O.primaryKey.color
    static let rim = O.rim.map(\.color)
    static func white(_ alpha: Double) -> Color { O.text.color.opacity(alpha) }
}

/// Liquid, not snappy (DIRECTION-v3 §3). Under Reduce Motion every movement becomes a 150 ms cross-fade.
public enum Motion {
    public static let fade = Animation.easeInOut(duration: 0.15)
    public static func appear(_ reduce: Bool) -> Animation { reduce ? fade : SottoTokens.Spring.appear }
    public static func morph(_ reduce: Bool) -> Animation { reduce ? fade : SottoTokens.Spring.morph }
    public static func settle(_ reduce: Bool) -> Animation { reduce ? fade : SottoTokens.Spring.settle }
    /// Exits: 160 ms ease-in.
    public static let exit = Animation.easeIn(duration: 0.16)
}

/// Blur, fade and scale in one modifier, so transitions can interpolate all three.
struct BlurFade: ViewModifier {
    var blur: CGFloat
    var opacity: Double
    var scale: CGFloat

    func body(content: Content) -> some View {
        content.blur(radius: blur).opacity(opacity).scaleEffect(scale)
    }
}

extension AnyTransition {
    /// The signature: in, blur 10 → 0, opacity and scale 0.97 → 1 on `appear` after `delay`; out, blur 0 → 6
    /// with a 160 ms fade and scale 0.96. Reduce Motion: a plain cross-fade.
    static func blurIn(_ reduce: Bool, delay: Double = 0, blur: CGFloat = 10) -> AnyTransition {
        if reduce { return AnyTransition.opacity.animation(Motion.fade) }
        return .asymmetric(
            insertion: .modifier(active: BlurFade(blur: blur, opacity: 0, scale: 0.97), identity: BlurFade(blur: 0, opacity: 1, scale: 1))
                .animation(Motion.appear(false).delay(delay)),
            removal: .modifier(active: BlurFade(blur: 6, opacity: 0, scale: 0.96), identity: BlurFade(blur: 0, opacity: 1, scale: 1))
                .animation(Motion.exit))
    }
}

/// A keycap chip: `⇥` on the agent pill (dark) or `↵` on the white Insert capsule (light).
struct KeyChip: View {
    let key: String
    var light = false

    var body: some View {
        Text(key)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(light ? Ink.tertiary : Ink.secondary)
            .frame(minWidth: 22, minHeight: 20)
            .padding(.horizontal, 2)
            .background(light ? Ink.primaryKey : Ink.raisedHover, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay {
                if !light { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Ink.stroke, lineWidth: 1) }
            }
            .accessibilityHidden(true)
    }
}

/// An 18 pt line icon with a `#1C1C1E` circle on hover.
struct IconButton: View {
    let symbol: String
    let label: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(Ink.white(0.9))
                .frame(width: 30, height: 30)
                .background(hovered ? Ink.raised : .clear, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

/// The card's close button: a 28 pt `#1C1C1E` circle with `xmark`.
struct CloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Ink.text)
                .frame(width: 28, height: 28)
                .background(Ink.raised, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
    }
}

/// The white primary capsule: a label and, when given, a light `↵` chip.
struct PrimaryCapsule: View {
    let title: String
    var key: String?
    var height: CGFloat = 36
    var fullWidth = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Ink.onPrimary)
                    .contentTransition(.opacity)
                if let key { KeyChip(key: key, light: true) }
            }
            .padding(.leading, key == nil ? 18 : 18)
            .padding(.trailing, key == nil ? 18 : 8)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .frame(height: height)
            .background(Ink.primary, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
