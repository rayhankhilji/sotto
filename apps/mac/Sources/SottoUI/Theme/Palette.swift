import SottoKit
import SwiftUI

/// The window's colours (SPEC §4): black and `#1C1C1E` rows in dark mode, white and `#F2F2F7` rows in light,
/// black primary buttons in light. Held here until the tokens carry the v3 window roles. `Theme.C` resolves here, so every window view follows.
public enum Palette {
    public typealias P = SottoTokens.ColorPair
    public typealias V = SottoTokens.RGBA
    public static let bg = P(light: V(1, 1, 1, 1), dark: V(0, 0, 0, 1))
    public static let surface = P(light: V(0.949, 0.949, 0.969, 1), dark: V(0.110, 0.110, 0.118, 1))
    public static let surfaceSunken = P(light: V(1, 1, 1, 1), dark: V(0.173, 0.173, 0.180, 1))
    public static let line = P(light: V(0, 0, 0, 0.08), dark: V(1, 1, 1, 0.10))
    public static let lineStrong = P(light: V(0, 0, 0, 0.16), dark: V(1, 1, 1, 0.18))
    public static let text = P(light: V(0, 0, 0, 1), dark: V(1, 1, 1, 1))
    public static let textSecondary = P(light: V(0.431, 0.431, 0.451, 1), dark: V(0.631, 0.631, 0.651, 1))
    public static let textTertiary = P(light: V(0.557, 0.557, 0.576, 1), dark: V(0.431, 0.431, 0.451, 1))
    public static let textSpoken = textSecondary
    public static let primary = P(light: V(0, 0, 0, 1), dark: V(1, 1, 1, 1))
    public static let onPrimary = P(light: V(1, 1, 1, 1), dark: V(0, 0, 0, 1))
    /// The added-term underline: deeper in light mode so it reads on white.
    public static let signal = P(light: V(0.910, 0.761, 0.118, 1), dark: V(0.973, 0.847, 0.286, 1))
    public static let signalEdge = SottoTokens.Colors.signalEdge
    public static let success = SottoTokens.Colors.success
    public static let successTint = SottoTokens.Colors.successTint
    public static let danger = P(light: V(1, 0.231, 0.188, 1), dark: V(1, 0.271, 0.227, 1))
    public static let dangerTint = P(light: V(1, 0.231, 0.188, 0.10), dark: V(1, 0.271, 0.227, 0.14))
}

/// The overlay's colours (`SottoTokens.Overlay`): always dark.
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
    static let keycap = O.keycapOnPrimary.color
    static let keycapText = O.keycapOnPrimaryText.color
    static let transcript = O.textTranscript.color
    static let meterIdle = O.meterIdle.color
    /// The conic rim, closed back onto its first colour so the turn has no seam.
    static let rim = (O.rim + O.rim.prefix(1)).map(\.color)
    static func white(_ alpha: Double) -> Color { O.text.color.opacity(alpha) }
}

/// Liquid, not snappy (SPEC §2). Everything is at rest within `Duration.settle` (500 ms). Under Reduce
/// Motion every movement becomes a 150 ms cross-fade, and shape changes use `settle` (no overshoot).
public enum Motion {
    public static let fade = Animation.easeInOut(duration: 0.15)
    public static func appear(_ reduce: Bool) -> Animation { reduce ? fade : SottoTokens.Spring.appear }
    public static func morph(_ reduce: Bool) -> Animation { reduce ? SottoTokens.Spring.settle : SottoTokens.Spring.morph }
    public static func settle(_ reduce: Bool) -> Animation { reduce ? fade : SottoTokens.Spring.settle }
    /// Exits: 160 ms ease-in.
    public static let exit = SottoTokens.Easing.exit.animation(duration: SottoTokens.Duration.exit)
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
    /// The signature: in, from `Overlay.blurIn` (blur 10, scale 0.97, transparent) on `appear` after `delay`;
    /// out, to `Overlay.blurOut` (blur 6, scale 0.96) on the 160 ms exit. Reduce Motion: a plain cross-fade.
    /// A cross-fade (the prompt on ⇥ or the pager) passes `blur: 6, scale: 1`; the insert check, `scale: 0.5`.
    static func blurIn(_ reduce: Bool, delay: Double = 0, blur: CGFloat? = nil, scale: CGFloat? = nil) -> AnyTransition {
        if reduce { return AnyTransition.opacity.animation(Motion.fade) }
        let from = SottoTokens.Overlay.blurIn, to = SottoTokens.Overlay.blurOut
        let rest = BlurFade(blur: 0, opacity: 1, scale: 1)
        return .asymmetric(
            insertion: .modifier(active: BlurFade(blur: blur ?? from.radius, opacity: from.opacity, scale: scale ?? from.scale), identity: rest)
                .animation(Motion.appear(false).delay(delay)),
            removal: .modifier(active: BlurFade(blur: to.radius, opacity: to.opacity, scale: to.scale), identity: rest)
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
            .foregroundStyle(light ? Ink.keycapText : Ink.secondary)
            .padding(.horizontal, 6)
            .frame(minWidth: 26, minHeight: 22)
            .background(light ? Ink.keycap : Ink.raisedHover, in: RoundedRectangle(cornerRadius: SottoTokens.Radius.keycap, style: .continuous))
            .overlay {
                if !light { RoundedRectangle(cornerRadius: SottoTokens.Radius.keycap, style: .continuous).strokeBorder(Ink.stroke, lineWidth: 1) }
            }
            .accessibilityHidden(true)
    }
}

/// An 18 pt line icon in a 30 pt circle: `raised` on hover, and flashed for 350 ms when its key runs it.
struct IconButton: View {
    let symbol: String
    let label: String
    var flashed = false
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(Ink.white(0.9))
                .frame(width: 30, height: 30)
                .background(hovered || flashed ? Ink.raised : .clear, in: Circle())
                .animation(Motion.settle(false), value: flashed)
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text(title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Ink.onPrimary)
                    .id(title) // ⌘ swaps the label with a blur cross-fade; the capsule's width follows on settle
                    .transition(.blurIn(reduceMotion, blur: 6, scale: 1))
                if let key { KeyChip(key: key, light: true) }
            }
            .animation(Motion.settle(reduceMotion), value: title)
            .padding(.leading, 18)
            .padding(.trailing, key == nil ? 18 : 8)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .frame(height: height)
            .background(Ink.primary, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
