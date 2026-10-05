import SwiftUI

/// Sotto's motion language. Four springs, used consistently:
/// - `morph`: shape changes of persistent objects (the bar growing, cards resizing). Confident, tiny overshoot.
/// - `pop`: small reactive things (hover, press, toggles). Quick with a hint of bounce.
/// - `glide`: content moving in or out of place (pages, lists). Smooth, no overshoot.
/// - `fade`: opacity-only changes and the Reduce Motion fallback.
enum Motion {
    static let morph = Animation.spring(response: 0.44, dampingFraction: 0.76)
    static let pop = Animation.spring(response: 0.28, dampingFraction: 0.68)
    static let glide = Animation.spring(response: 0.46, dampingFraction: 0.9)
    static let fade = Animation.easeOut(duration: 0.18)
    /// The overlay pill: quick and liquid, a touch of overshoot on grow (~250 ms to land).
    static let liquid = Animation.spring(response: 0.3, dampingFraction: 0.74)
    /// The pill collapsing back to rest: no overshoot.
    static let settle = Animation.spring(response: 0.26, dampingFraction: 0.95)
    /// Content appearing inside the pill.
    static let contentIn = Animation.spring(response: 0.26, dampingFraction: 0.82)

    // Legacy names.
    static var snappy: Animation { pop }
    static var soft: Animation { glide }
    static var bouncy: Animation { morph }

    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Set while rendering debug snapshots so entrance animations show their final state.
    nonisolated(unsafe) static var snapshotting = false

    /// `animation`, or a short cross-fade when the user prefers reduced motion.
    static func pick(_ animation: Animation) -> Animation { reduced ? fade : animation }
}

extension View {
    /// Staggered entrance: rises 8pt, un-blurs and fades in, delayed by `index`.
    func entrance(_ index: Int = 0, visible: Bool) -> some View {
        modifier(EntranceModifier(index: index, visible: visible))
    }

    /// Runs `entrance` automatically on appear.
    func appears(_ index: Int = 0) -> some View { modifier(AutoEntrance(index: index)) }

    /// Press-and-hover physicality for custom buttons.
    func pressable(_ pressed: Bool, hovering: Bool, lift: CGFloat = 1) -> some View {
        self
            .scaleEffect(pressed ? 0.97 : 1)
            .offset(y: hovering && !pressed ? -lift : 0)
            .animation(Motion.pick(Motion.pop), value: pressed)
            .animation(Motion.pick(Motion.pop), value: hovering)
    }
}

private struct EntranceModifier: ViewModifier {
    let index: Int
    let visible: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let shown = visible || Motion.snapshotting
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 8)
            .blur(radius: shown || reduceMotion ? 0 : 4)
            .animation(Motion.pick(Motion.glide).delay(Double(index) * 0.045), value: visible)
    }
}

private struct AutoEntrance: ViewModifier {
    let index: Int
    @State private var visible = false
    func body(content: Content) -> some View {
        content.entrance(index, visible: visible)
            .onAppear { DispatchQueue.main.async { visible = true } }
    }
}

/// Animates `visible` to true right after appearing, for use with `.entrance`.
struct AppearFlag: ViewModifier {
    @Binding var visible: Bool
    func body(content: Content) -> some View {
        content.onAppear { DispatchQueue.main.async { visible = true } }
    }
}

private struct BlurAmount: ViewModifier {
    let radius: CGFloat
    func body(content: Content) -> some View { content.blur(radius: radius) }
}

extension AnyTransition {
    /// Focus-pull: blur + fade. Combine with scale/offset for swaps.
    static var softBlur: AnyTransition {
        .modifier(active: BlurAmount(radius: 8), identity: BlurAmount(radius: 0))
    }

    /// Content swap inside a morphing container (the bar, pills, toasts).
    static var swap: AnyTransition {
        .asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.88)).combined(with: .softBlur),
                    removal: .opacity.combined(with: .scale(scale: 1.06)).combined(with: .softBlur))
    }

    /// Page change in a direction.
    static func page(forward: Bool) -> AnyTransition {
        .asymmetric(insertion: .offset(x: forward ? 28 : -28).combined(with: .opacity).combined(with: .softBlur),
                    removal: .offset(x: forward ? -28 : 28).combined(with: .opacity).combined(with: .softBlur))
    }
}
