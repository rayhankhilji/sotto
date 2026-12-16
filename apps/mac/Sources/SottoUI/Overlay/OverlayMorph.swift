import Observation
import SottoKit
import SwiftUI

/// The overlay container's size and corner radius, moved on one spring, and when its content may show
/// (DIRECTION-v3 §15). Clip, fill, shadow and stroke all draw from `size` and `radius`, so they can't drift
/// apart. A new kind of content waits, invisible, until the container holds it; on a collapse the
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
    @ObservationIgnored private var swapPending = false
    /// The newest target, which a held move takes when it runs.
    @ObservationIgnored private var goal = (size: CGSize(width: 40, height: 40), radius: SottoTokens.Radius.pill)
    /// A move is waiting for leaving content before the container shrinks.
    @ObservationIgnored private var holding = false
    @ObservationIgnored private var task: Task<Void, Never>?

    public init() {}

    /// The overlay closed: the next one opens from the circle.
    func reset() {
        task?.cancel()
        holding = false
        goal = (CGSize(width: 40, height: 40), SottoTokens.Radius.pill)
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
    /// parts of the same content are leaving (the pill closing), so a shrink waits for them too. `riding`: the
    /// content scales with the container's width (the cards), so it arrives at 80% of it (`MorphTiming`).
    func move(to target: CGSize, radius newRadius: CGFloat, inset: Double, waitOnShrink: Bool, riding: Bool = false,
              reduceMotion: Bool, instant: Bool) {
        goal = (target, newRadius)
        if instant {
            task?.cancel()
            holding = false
            size = target
            radius = newRadius
            revealed = true
            swapPending = false
            return
        }
        // Still waiting for leaving content: the held move will take the newest goal when it runs.
        if holding && !swapPending { return }
        let start = size
        let shrinks = target.width < start.width || target.height < start.height
        guard swapPending || (waitOnShrink && shrinks) else {
            // The same content changing height (the prompt landing, Show all): one spring, at once. A pending
            // reveal keeps its time.
            guard target != size || newRadius != radius else { return }
            from = start
            withAnimation(Motion.morph(reduceMotion)) {
                size = target
                radius = newRadius
            }
            return
        }
        task?.cancel()
        swapPending = false
        let plan = MorphTiming.plan(from: start, to: target, inset: inset, exit: SottoTokens.Duration.exit,
                                    spring: Motion.curve(reduceMotion), riding: riding)
        holding = plan.containerDelay > 0
        task = Task { [weak self] in
            if plan.containerDelay > 0 { try? await Task.sleep(for: .seconds(plan.containerDelay)) }
            guard let self, !Task.isCancelled else { return }
            self.holding = false
            self.from = start
            withAnimation(Motion.morph(reduceMotion)) {
                self.size = self.goal.size
                self.radius = self.goal.radius
            }
            try? await Task.sleep(for: .seconds(plan.revealDelay - plan.containerDelay))
            guard !Task.isCancelled else { return }
            self.revealed = true
        }
    }
}
