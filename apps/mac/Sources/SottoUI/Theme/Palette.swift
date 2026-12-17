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
    /// The pill's and the card's glass (WILLOW-STUDY §1): near-black at the top fading to a translucent grey at the
    /// bottom. No stroke, no glow.
    static let glassTop = O.surface.color.opacity(0.94)
    static let glassBottom = Color(white: 0.27).opacity(0.78)
    static let glass = LinearGradient(colors: [glassTop, glassBottom], startPoint: .top, endPoint: .bottom)
    /// Fully opaque, for masks: only its alpha counts.
    static let mask = Color.black
}

extension TimingCurve {
    var animation: Animation { .timingCurve(x1, y1, x2, y2, duration: duration) }
}

/// The overlay's geometry (`Tokens.Overlay`; v4 §1 keeps the overlay black with the rim).
enum OverlayGeometry {
    static let pill: CGFloat = Tokens.Radius.lg
    static let card: CGFloat = Tokens.Overlay.cardRadius
    static let box: CGFloat = Tokens.Radius.md
    static let row: CGFloat = Tokens.Overlay.rowRadius
    static let keycap: CGFloat = Tokens.Radius.xs
    /// The pill's drop shadow: black (never coloured).
    static let shadow = (color: Tokens.Overlay.shadow, x: CGFloat(0), y: CGFloat(Tokens.Overlay.shadowY),
                         blur: CGFloat(Tokens.Overlay.shadowBlur))
}

/// The overlay's type (`Tokens.Typography.overlay*`): SF Pro, tabular figures.
enum OverlayType {
    private typealias T = Tokens.Typography
    /// The prompt, what you said, question options.
    static let body = T.overlayPrompt.font()
    static let bodyLineHeight = CGFloat(T.overlayPrompt.lineHeight)
    /// The agent name, the pager count, the primary's label.
    static let name = T.overlayPrompt.font(weight: .medium)
    /// Show all, the hint, the question's aside.
    static let action = T.overlayLabel.font(weight: .semibold)
    /// Supporting copy.
    static let support = T.overlayLabel.font()
    /// The question and the error's title.
    static let heading = T.overlayQuestion.font()
    static let headingLeading = CGFloat(max(0, T.overlayQuestion.lineSpacing))
    /// Keycap glyphs.
    static let keycap = T.overlayKey.font()
    /// History's compact transcript.
    static let compact = T.overlayLabel.font()
    static let compactLineHeight = CGFloat(T.overlayLabel.lineHeight)
    /// The extra leading that brings body (or compact) text to its line height.
    static func leading(compact: Bool) -> CGFloat {
        CGFloat(max(0, compact ? T.overlayLabel.lineSpacing : T.overlayPrompt.lineSpacing))
    }
}

/// Smooth is the feature (DIRECTION-v3 §6). One spring for the pill ↔ card container (frame, corner radius
/// and every height change), a quicker one for small elements; both barely bounce, and SwiftUI springs keep
/// their velocity when retargeted, so a reversal mid-flight never snaps. Under Reduce Motion every movement
/// is a 150 ms cross-fade and shape changes don't overshoot.
/// Every animation in the app by name, from the token springs (`Tokens.Springs`): views use these, never their own
/// curves or durations. Each takes Reduce Motion and falls back to a short fade (or the critically damped `settle`)
/// so nothing moves across the screen while it's on.
public enum Motion {
    public static let fade = Animation.easeInOut(duration: 0.15)
    /// A status or a check landing: `pop`, the small overshoot.
    public static func pop(_ reduce: Bool) -> Animation { reduce ? fade : Tokens.Springs.pop.animation }
    /// Onboarding step content sliding in: `step`, critically damped. Reduce Motion: a 160 ms cross-fade.
    public static func step(_ reduce: Bool) -> Animation { reduce ? .easeInOut(duration: Tokens.Duration.base) : Tokens.Springs.step.animation }
    /// A permission turning on: the chip's check and the icon tile's one small give.
    public static func grant(_ reduce: Bool) -> Animation { reduce ? .easeInOut(duration: Tokens.Duration.base) : Tokens.Springs.grant.animation }
    /// Press to 0.97 and release.
    public static func press(_ reduce: Bool) -> Animation { reduce ? .easeOut(duration: Tokens.Duration.instant) : Tokens.Springs.press.animation }
    /// A window page's content rising into place.
    public static func page(_ reduce: Bool) -> Animation { reduce ? .easeInOut(duration: Tokens.Duration.fast) : Tokens.Springs.page.animation }
    /// Colour and opacity state changes (a chip's tint, disabled to enabled).
    public static let tint = Animation.timingCurve(0.2, 0, 0, 1, duration: Tokens.Duration.base)
    /// A selection or highlight moving within a list: `Duration.fast`, ease-out.
    public static func select(_ reduce: Bool) -> Animation { reduce ? fade : .easeOut(duration: Tokens.Duration.fast) }
    /// How far a step's content slides as it enters (MOTION.md §5.1); it leaves by `stepExit`.
    public static let stepTravel: CGFloat = 24
    public static let stepExit: CGFloat = 16
    /// The incoming step starts this long after the outgoing one begins to leave.
    public static let stepLead = 0.06
    /// A small mark appearing in place (a permission's check): scale from 0.5 and fade, on `pop`.
    static func popIn(_ reduce: Bool) -> AnyTransition { reduce ? .opacity : .scale(scale: 0.5).combined(with: .opacity) }
    public static func appear(_ reduce: Bool) -> Animation { reduce ? fade : Tokens.Springs.appear.animation }
    public static func morph(_ reduce: Bool) -> Animation { reduce ? Tokens.Springs.settle.animation : Tokens.Springs.morph.animation }
    public static func settle(_ reduce: Bool) -> Animation { reduce ? fade : Tokens.Springs.settle.animation }
    /// The morph's spring as numbers, for timing what SwiftUI animates (`MorphTiming`).
    public static func curve(_ reduce: Bool) -> SpringCurve {
        let p = reduce ? Tokens.Springs.settle : Tokens.Springs.morph
        return SpringCurve(duration: p.duration, bounce: p.bounce)
    }
    /// The overlay's timing curves (`OverlayMotion`) as animations. Reduce Motion makes every one a 120 ms fade.
    static func overlay(_ curve: TimingCurve, _ reduce: Bool) -> Animation {
        reduce ? .easeInOut(duration: Tokens.Duration.fast) : curve.animation
    }
    /// Exits: 160 ms ease-in.
    public static let exit = exit(Tokens.Duration.exit)
    /// The exit curve (0.4, 0, 1, 1) over `duration`.
    public static func exit(_ duration: Double) -> Animation { .timingCurve(0.4, 0, 1, 1, duration: duration) }
    /// When content group `i` starts to blur in once its container holds it: 24 ms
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
    /// A step's content arriving and leaving in the direction of travel (MOTION.md §5.1): forward, the old column
    /// leaves to x −16 with the blur-out over 160 ms, and 60 ms later the new one slides in from x +24 on `step`,
    /// blurring in, item `order` (progress label, title, lede, stage) 24 ms after the one before. Back mirrors
    /// x. Reduce Motion: a 160 ms cross-fade, no slide, no blur.
    static func step(forward: Bool, reduce: Bool, order: Int = 0) -> AnyTransition {
        guard !reduce else { return AnyTransition.opacity.animation(.easeInOut(duration: Tokens.Duration.base)) }
        let travel = forward ? Motion.stepTravel : -Motion.stepTravel
        let exit = forward ? -Motion.stepExit : Motion.stepExit
        let from = Tokens.Overlay.blurIn, to = Tokens.Overlay.blurOut
        let rest = BlurFade(blur: 0, opacity: 1, scale: 1)
        let delay = Motion.stepLead + Tokens.Duration.blurStagger * Double(min(max(order, 0), 5))
        return .asymmetric(
            insertion: AnyTransition.offset(x: travel)
                .combined(with: .modifier(active: BlurFade(blur: from.radius, opacity: 0, scale: 1), identity: rest))
                .animation(Tokens.Springs.step.animation.delay(delay)),
            removal: AnyTransition.offset(x: exit)
                .combined(with: .modifier(active: BlurFade(blur: to.radius, opacity: 0, scale: 1), identity: rest))
                .animation(Motion.exit))
    }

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
