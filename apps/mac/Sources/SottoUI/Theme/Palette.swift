import SottoKit
import SwiftUI

/// The overlay's colours (`Tokens.Overlay`): always dark.
enum Ink {
    private typealias O = Tokens.Overlay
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
    /// Fully opaque, for masks: only its alpha counts.
    static let mask = Color.black
}

/// The overlay's geometry, which v4 keeps (§1: "The overlay stays black with the rim"). The pill and the
/// transcript box sit on v4 radii; the card's 24 and the compact row's 12 are the overlay's own until design
/// tokenises them (asked in docs/status/mac.md).
enum OverlayGeometry {
    static let pill: CGFloat = Tokens.Radius.lg
    static let card: CGFloat = Tokens.Radius.lg + Tokens.Space.pt4
    static let box: CGFloat = Tokens.Radius.md
    static let row: CGFloat = Tokens.Radius.md - Tokens.Space.pt2
    static let keycap: CGFloat = Tokens.Radius.xs
    /// The pill's drop shadow: black (never coloured), 45%, 8 down, 24 blur.
    static let shadow = (color: Tokens.RGBA(0, 0, 0, 0.451), x: CGFloat(0), y: CGFloat(8), blur: CGFloat(24))
}

/// The overlay's type (SPEC §3.5–3.8): SF Pro at the overlay's own sizes, which v4 leaves as they are.
enum OverlayType {
    /// The prompt, what you said, question options: 15/21.
    static let body = Font.system(size: 15)
    static let bodyLineHeight: CGFloat = 21
    /// The agent name, the pager count, the primary's label.
    static let name = Font.system(size: 15, weight: .medium).monospacedDigit()
    /// Show all, the hint, the question's aside.
    static let action = Font.system(size: 13, weight: .semibold)
    /// Supporting copy.
    static let support = Font.system(size: 13)
    /// The question and the error's title.
    static let heading = Font.system(size: 17, weight: .semibold)
    /// Keycap glyphs.
    static let keycap = Font.system(size: 11, weight: .medium)
    /// History's compact transcript: 13/18.
    static let compact = Font.system(size: 13)
    static let compactLineHeight: CGFloat = 18
    /// The extra leading that brings body (or compact) text to its line height.
    static func leading(compact: Bool) -> CGFloat { compact ? compactLineHeight - 13 * 1.2 : bodyLineHeight - 15 * 1.2 }
}

/// Smooth is the feature (DIRECTION-v3 §6). One spring for the pill ↔ card container (frame, corner radius
/// and every height change), a quicker one for small elements; both barely bounce, and SwiftUI springs keep
/// their velocity when retargeted, so a reversal mid-flight never snaps. Under Reduce Motion every movement
/// is a 150 ms cross-fade and shape changes don't overshoot.
public enum Motion {
    public static let fade = Animation.easeInOut(duration: 0.15)
    public static func appear(_ reduce: Bool) -> Animation { reduce ? fade : Tokens.Springs.appear.animation }
    public static func morph(_ reduce: Bool) -> Animation { reduce ? Tokens.Springs.settle.animation : Tokens.Springs.morph.animation }
    public static func settle(_ reduce: Bool) -> Animation { reduce ? fade : Tokens.Springs.settle.animation }
    /// The morph's spring as numbers, for timing what SwiftUI animates (`MorphTiming`).
    public static func curve(_ reduce: Bool) -> SpringCurve {
        let p = reduce ? Tokens.Springs.settle : Tokens.Springs.morph
        return SpringCurve(duration: p.duration, bounce: p.bounce)
    }
    /// Exits: 160 ms ease-in.
    public static let exit = exit(Tokens.Duration.exit)
    /// The exit curve (0.4, 0, 1, 1) over `duration`.
    public static func exit(_ duration: Double) -> Animation { .timingCurve(0.4, 0, 1, 1, duration: duration) }
    /// When content group `i` starts to blur in once the container holds it (`OverlayMorph.revealed`): 24 ms
    /// apart, at most five groups.
    public static func reveal(_ i: Int) -> Double { Tokens.Duration.blurStagger * Double(min(max(i, 0), 4)) }
}

/// Reveals laid-out content in place: blur, fade and a slight scale to rest on the small spring after
/// `delay`. The view's layout never changes, so the container measures its final size from the start and
/// nothing re-wraps while it grows. `blur: 0` for large text, which stays at frame rate as a fade.
struct Reveal: ViewModifier {
    let shown: Bool
    let delay: Double
    var blur: CGFloat = Tokens.Overlay.blurIn.radius
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let from = Tokens.Overlay.blurIn
        content
            .blur(radius: shown || reduceMotion ? 0 : blur)
            .opacity(shown ? 1 : from.opacity)
            .scaleEffect(shown || reduceMotion ? 1 : from.scale)
            .animation(Motion.appear(reduceMotion).delay(reduceMotion ? 0 : delay), value: shown)
    }
}

extension View {
    /// Content group `group` of a card, revealed once `shown`.
    func reveal(_ shown: Bool, group: Int, blur: CGFloat = Tokens.Overlay.blurIn.radius) -> some View {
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
        let from = Tokens.Overlay.blurIn, to = Tokens.Overlay.blurOut
        let rest = BlurFade(blur: 0, opacity: 1, scale: 1)
        return .asymmetric(
            insertion: .modifier(active: BlurFade(blur: blur ?? from.radius, opacity: from.opacity, scale: scale ?? from.scale), identity: rest)
                .animation(Motion.appear(false).delay(delay)),
            removal: .modifier(active: BlurFade(blur: to.radius, opacity: to.opacity, scale: to.scale), identity: rest)
                .animation(Motion.exit))
    }
}

extension AnyTransition {
    /// One label or text replacing another in the same place (the prompt and what you said on ⇥ or the pager,
    /// the agent name, the primary's label): the old leaves first, fading to blur 6 over `Duration.instant`;
    /// the new arrives only after it, from blur 6 on `appear`, with no scale. Host the swapped view in a
    /// `ZStack` so the two overlap instead of stacking. `after` adds to the wait (a stagger, or a chip that
    /// must grow first). Reduce Motion: the same order as a plain cross-fade.
    static func swap(_ reduce: Bool, after extra: Double = 0, blur: CGFloat = Tokens.Overlay.blurOut.radius) -> AnyTransition {
        let out = Tokens.Duration.instant
        if reduce {
            return .asymmetric(insertion: AnyTransition.opacity.animation(Motion.fade.delay(out + extra)),
                               removal: AnyTransition.opacity.animation(.easeIn(duration: out)))
        }
        let rest = BlurFade(blur: 0, opacity: 1, scale: 1)
        return .asymmetric(
            insertion: .modifier(active: BlurFade(blur: blur, opacity: 0, scale: 1), identity: rest)
                .animation(Motion.appear(false).delay(out + extra)),
            removal: .modifier(active: BlurFade(blur: blur, opacity: 0, scale: 1), identity: rest)
                .animation(Motion.exit(out)))
    }
}

extension AnyTransition {
    /// Content that arrives already laid out (it reveals itself) and leaves to `Overlay.blurOut` on the exit.
    static func leave(_ reduce: Bool) -> AnyTransition {
        if reduce { return AnyTransition.opacity.animation(Motion.fade) }
        let to = Tokens.Overlay.blurOut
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
            .font(OverlayType.keycap)
            .foregroundStyle(light ? Ink.keycapText : Ink.secondary)
            .padding(.horizontal, 6)
            .frame(minWidth: 26, minHeight: 22)
            .background(light ? Ink.keycap : Ink.raisedHover, in: RoundedRectangle(cornerRadius: OverlayGeometry.keycap, style: .continuous))
            .overlay {
                if !light { RoundedRectangle(cornerRadius: OverlayGeometry.keycap, style: .continuous).strokeBorder(Ink.stroke, lineWidth: 1) }
            }
            .accessibilityHidden(true)
    }
}

/// A 20 pt line icon in a 30 pt circle: `raised` on hover, and flashed for 350 ms when its key runs it.
struct IconButton: View {
    let icon: SottoIcon
    let label: String
    var flashed = false
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            SottoIconImage(icon: icon, size: 20)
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
            SottoIconImage(icon: .close, size: 15)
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
                // ⌘ swaps the label; the capsule grows first or shrinks after (`SwapLabel`).
                SwapLabel(text: title, font: OverlayType.name, color: Ink.onPrimary)
                if let key { KeyChip(key: key, light: true) }
            }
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

/// A chip's label that changes (SPEC §3.5, §15): a wider label grows its chip first and arrives once it
/// fits; a narrower one waits for the old label to leave, then the chip shrinks, on `settle`. The label is
/// never outside its chip, and the same text never swaps.
struct SwapLabel: View {
    let text: String
    let font: Font
    let color: Color
    @State private var width: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .leading) {
            Text(text)
                .font(font)
                .foregroundStyle(color)
                .fixedSize()
                .id(text)
                .transition(.swap(reduceMotion, after: 0.05))
        }
        .frame(width: width, alignment: .leading)
        .background(alignment: .leading) {
            Text(text).font(font).fixedSize().hidden()
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { resize(to: $0) }
        }
    }

    private func resize(to new: CGFloat) {
        guard let old = width else { width = new; return }
        guard abs(new - old) > 0.5 else { return }
        let settle = Motion.settle(reduceMotion)
        withAnimation(new > old ? settle : settle.delay(Tokens.Duration.instant * 0.8)) { width = new }
    }
}
