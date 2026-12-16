import SottoKit
import SwiftUI

extension SottoTokens.Window {
    /// The window's roles the v3.1 tokens leave to the v2 palette: failures, and the mark's edge on white.
    public static let danger = SottoTokens.Colors.danger
    public static let dangerTint = SottoTokens.Colors.dangerTint
    public static let signalEdge = SottoTokens.Colors.signalEdge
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

/// Smooth is the feature (DIRECTION-v3 §6). One spring for the pill ↔ card container (frame, corner radius
/// and every height change), a quicker one for small elements; both barely bounce, and SwiftUI springs keep
/// their velocity when retargeted, so a reversal mid-flight never snaps. Under Reduce Motion every movement
/// is a 150 ms cross-fade and shape changes don't overshoot.
public enum Motion {
    public static let fade = Animation.easeInOut(duration: 0.15)
    public static func appear(_ reduce: Bool) -> Animation { reduce ? fade : SottoTokens.Spring.appear }
    public static func morph(_ reduce: Bool) -> Animation { reduce ? SottoTokens.Spring.settle : SottoTokens.Spring.morph }
    public static func settle(_ reduce: Bool) -> Animation { reduce ? fade : SottoTokens.Spring.settle }
    /// The morph's spring as numbers, for timing what SwiftUI animates (`MorphTiming`).
    public static func curve(_ reduce: Bool) -> SpringCurve {
        let p = reduce ? SottoTokens.Spring.Params.settle : SottoTokens.Spring.Params.morph
        return SpringCurve(duration: p.duration, bounce: p.bounce)
    }
    /// Exits: 160 ms ease-in.
    public static let exit = SottoTokens.Easing.exit.animation(duration: SottoTokens.Duration.exit)
    /// When content group `i` starts to blur in once the container holds it (`OverlayMorph.revealed`): 24 ms
    /// apart, at most five groups.
    public static func reveal(_ i: Int) -> Double { SottoTokens.Duration.blurStagger * Double(min(max(i, 0), 4)) }
}

/// Reveals laid-out content in place: blur, fade and a slight scale to rest on the small spring after
/// `delay`. The view's layout never changes, so the container measures its final size from the start and
/// nothing re-wraps while it grows. `blur: 0` for large text, which stays at frame rate as a fade.
struct Reveal: ViewModifier {
    let shown: Bool
    let delay: Double
    var blur: CGFloat = SottoTokens.Overlay.blurIn.radius
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let from = SottoTokens.Overlay.blurIn
        content
            .blur(radius: shown || reduceMotion ? 0 : blur)
            .opacity(shown ? 1 : from.opacity)
            .scaleEffect(shown || reduceMotion ? 1 : from.scale)
            .animation(Motion.appear(reduceMotion).delay(reduceMotion ? 0 : delay), value: shown)
    }
}

extension View {
    /// Content group `group` of a card, revealed once `shown`.
    func reveal(_ shown: Bool, group: Int, blur: CGFloat = SottoTokens.Overlay.blurIn.radius) -> some View {
        modifier(Reveal(shown: shown, delay: Motion.reveal(group), blur: blur))
    }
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

extension AnyTransition {
    /// Content that arrives already laid out (it reveals itself) and leaves to `Overlay.blurOut` on the exit.
    static func leave(_ reduce: Bool) -> AnyTransition {
        if reduce { return AnyTransition.opacity.animation(Motion.fade) }
        let to = SottoTokens.Overlay.blurOut
        return .asymmetric(insertion: .identity,
                           removal: .modifier(active: BlurFade(blur: to.radius, opacity: to.opacity, scale: to.scale),
                                              identity: BlurFade(blur: 0, opacity: 1, scale: 1)).animation(Motion.exit))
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
