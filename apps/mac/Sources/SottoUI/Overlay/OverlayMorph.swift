import Observation
import SottoKit
import SwiftUI

/// The overlay container's size and corner radius, moved on one spring, and when its content may show
/// (DIRECTION-v3 §15). Clip, fill, shadow and stroke all draw from `size` and `radius`, so they can't drift
/// apart. A new kind of content waits, invisible, until the container holds its ink; on a collapse the
/// container waits for the old content to leave. SwiftUI doesn't report animated geometry, so the timing comes
/// from the spring itself (`MorphTiming`).
@MainActor @Observable
public final class OverlayMorph {
    public private(set) var size = CGSize(width: 40, height: 40)
    public private(set) var radius = SottoTokens.Radius.pill
    /// The current content may show.
    public private(set) var revealed = true
    /// Counts content swaps; the newest content draws on top, so leaving content never covers it.
    public private(set) var generation = 0
    /// The last move, for content that times its own parts (the pill's icon, meter and lock).
    public private(set) var from = CGSize(width: 40, height: 40)
    private var swapPending = false
    @ObservationIgnored private var task: Task<Void, Never>?

    public init() {}

    /// The overlay closed: the next one opens from the circle.
    func reset() {
        task?.cancel()
        size = CGSize(width: 40, height: 40)
        from = size
        radius = SottoTokens.Radius.pill
        revealed = true
        swapPending = false
    }

    /// A different kind of content is coming: hide it until the container can hold it.
    func swapContent() {
        generation += 1
        revealed = false
        swapPending = true
    }

    /// Moves the container to `target`. `inset` is how far the content's ink sits inside it. `waitOnShrink`:
    /// parts of the same content are leaving (the pill closing), so a shrink waits for them too.
    func move(to target: CGSize, radius newRadius: CGFloat, inset: Double, waitOnShrink: Bool, reduceMotion: Bool, instant: Bool) {
        guard target != size || newRadius != radius || swapPending else { return }
        let start = size
        task?.cancel()
        if instant {
            size = target
            radius = newRadius
            revealed = true
            swapPending = false
            return
        }
        let animation = Motion.morph(reduceMotion)
        let shrinks = target.width < start.width || target.height < start.height
        guard swapPending || (waitOnShrink && shrinks) else {
            // The same content changing height (the prompt landing, Show all): one spring, at once.
            from = start
            withAnimation(animation) {
                size = target
                radius = newRadius
            }
            return
        }
        swapPending = false
        let plan = MorphTiming.plan(from: start, to: target, inset: inset, exit: SottoTokens.Duration.exit,
                                    spring: Motion.curve(reduceMotion))
        task = Task { [weak self] in
            if plan.containerDelay > 0 { try? await Task.sleep(for: .seconds(plan.containerDelay)) }
            guard let self, !Task.isCancelled else { return }
            self.from = start
            withAnimation(animation) {
                self.size = target
                self.radius = newRadius
            }
            try? await Task.sleep(for: .seconds(plan.revealDelay - plan.containerDelay))
            guard !Task.isCancelled else { return }
            self.revealed = true
        }
    }
}
