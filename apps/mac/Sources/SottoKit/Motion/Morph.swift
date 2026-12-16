import Foundation

/// SwiftUI's `Spring(duration:bounce:)` as a step response (unit mass, from rest), so the overlay can
/// know when a springing container has grown past a size without reading animated geometry, which
/// SwiftUI doesn't report.
public struct SpringCurve: Sendable, Equatable {
    public var duration: Double
    public var bounce: Double

    public init(duration: Double, bounce: Double) {
        self.duration = duration
        self.bounce = bounce
    }

    /// Progress from 0 to 1 at `t` seconds. Apple's mapping: ω₀ = 2π / duration, ζ = 1 − bounce.
    public func progress(at t: Double) -> Double {
        guard t > 0 else { return 0 }
        let w0 = 2 * Double.pi / duration
        let zeta = 1 - bounce
        if abs(zeta - 1) < 1e-6 { return 1 - exp(-w0 * t) * (1 + w0 * t) }
        if zeta < 1 {
            let wd = w0 * (1 - zeta * zeta).squareRoot()
            return 1 - exp(-zeta * w0 * t) * (cos(wd * t) + zeta * w0 / wd * sin(wd * t))
        }
        let s = w0 * (zeta * zeta - 1).squareRoot()
        let r1 = -zeta * w0 + s, r2 = -zeta * w0 - s
        return 1 - (r2 * exp(r1 * t) - r1 * exp(r2 * t)) / (r2 - r1)
    }

    /// The first time progress reaches `fraction`, to the millisecond. 0 for nothing to cover; a fraction the
    /// spring never reaches (1 without bounce) answers when it is within 0.1% of rest.
    public func time(toReach fraction: Double) -> Double {
        guard fraction > 0 else { return 0 }
        let goal = min(fraction, 0.999)
        var t = 0.0
        while t < duration * 4 {
            t += 0.001
            if progress(at: t) >= goal { return t }
        }
        return t
    }
}

/// When a morphing container may move and when its new content may show (DIRECTION-v3 §15): content
/// appears only once the container is larger than the content's ink in both axes, and leaves before the
/// container gets smaller than it.
public enum MorphTiming {
    public struct Plan: Sendable, Equatable {
        /// How long the container waits for the outgoing content to leave (it never shrinks under it).
        public var containerDelay: Double
        /// When the incoming content may start to appear, from the change.
        public var revealDelay: Double
    }

    /// `from` is the container now, which the outgoing content fills; `to` is the incoming content's size.
    /// `inset` is how far the incoming content's ink sits inside its edges (its padding). `exit` is how long
    /// the outgoing content takes to leave; the incoming never shows before that, so the two never overlap.
    public static func plan(from: CGSize, to: CGSize, inset: Double, exit: Double, spring: SpringCurve) -> Plan {
        let shrinks = to.width < from.width - 0.5 || to.height < from.height - 0.5
        let delay = shrinks ? exit : 0
        func needed(_ a: Double, _ b: Double) -> Double {
            guard b > a else { return 0 }
            return min(max((b - inset - a) / (b - a), 0), 1)
        }
        let fraction = max(needed(from.width, to.width), needed(from.height, to.height))
        return Plan(containerDelay: delay, revealDelay: max(exit, delay + spring.time(toReach: fraction)))
    }

    /// When a container springing from `from` to `to` (one axis) first reaches `size`, from when it starts.
    public static func time(toReach size: Double, from: Double, to: Double, spring: SpringCurve) -> Double {
        guard to > from, size > from else { return 0 }
        return spring.time(toReach: (size - from) / (to - from))
    }
}
