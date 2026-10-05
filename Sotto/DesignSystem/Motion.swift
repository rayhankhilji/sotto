import SwiftUI

/// Shared motion vocabulary. Everything routes through here so Reduce Motion is honored in one place.
enum Motion {
    static let snappy = Animation.spring(response: 0.3, dampingFraction: 0.82)
    static let soft = Animation.spring(response: 0.5, dampingFraction: 0.86)
    static let bouncy = Animation.spring(response: 0.42, dampingFraction: 0.68)
    static let fade = Animation.easeOut(duration: 0.18)

    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Set while rendering debug snapshots so entrance animations show their final state.
    nonisolated(unsafe) static var snapshotting = false

    /// Returns `animation`, or a short cross-fade when the user prefers reduced motion.
    static func pick(_ animation: Animation) -> Animation { reduced ? fade : animation }
}

extension View {
    /// Staggered entrance: rises a few points and fades in, delayed by `index`.
    func entrance(_ index: Int = 0, visible: Bool) -> some View {
        modifier(EntranceModifier(index: index, visible: visible))
    }
}

private struct EntranceModifier: ViewModifier {
    let index: Int
    let visible: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(visible || Motion.snapshotting ? 1 : 0)
            .offset(y: visible || reduceMotion || Motion.snapshotting ? 0 : 10)
            .animation(Motion.soft.delay(Double(index) * 0.05), value: visible)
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
    /// Soft focus-pull used for page and scene changes.
    static var softBlur: AnyTransition {
        .modifier(active: BlurAmount(radius: 10), identity: BlurAmount(radius: 0))
    }
}
