import Foundation

/// CSS-style cubic Bézier timing, for animations SwiftUI can't interpolate itself (the highlighter pass
/// drawn by AppKit). Control points are (x1, y1) and (x2, y2); the curve runs from (0, 0) to (1, 1).
public enum CubicBezier {
    public static func value(x1: Double, y1: Double, x2: Double, y2: Double, at x: Double) -> Double {
        let x = min(max(x, 0), 1)
        if x == 0 || x == 1 { return x }
        func coord(_ t: Double, _ p1: Double, _ p2: Double) -> Double {
            let u = 1 - t
            return 3 * u * u * t * p1 + 3 * u * t * t * p2 + t * t * t
        }
        // x(t) is monotonic for 0 <= x1, x2 <= 1, so bisection always converges.
        var lo = 0.0, hi = 1.0, t = x
        for _ in 0..<40 {
            let cx = coord(t, x1, x2)
            if abs(cx - x) < 1e-6 { break }
            if cx < x { lo = t } else { hi = t }
            t = (lo + hi) / 2
        }
        return coord(t, y1, y2)
    }
}

/// A SwiftUI-style spring (`response`, `dampingFraction`) as a function of time, for motion drawn by hand in a
/// `Canvas` or `TextRenderer` (the hairpin's converge, the prompt's line landing). Matches
/// `Animation.spring(response:dampingFraction:)`: response is the period of the undamped oscillation.
public struct SpringCurve: Sendable, Equatable {
    public var response: Double
    public var damping: Double

    public init(response: Double, damping: Double) {
        self.response = response
        self.damping = damping
    }

    /// DIRECTION-v2 springs; `SottoTokens.Spring` carries the same numbers as SwiftUI animations.
    public static let pop = SpringCurve(response: 0.30, damping: 0.68)
    public static let snappy = SpringCurve(response: 0.26, damping: 0.80)
    public static let morph = SpringCurve(response: 0.42, damping: 0.84)

    /// Progress from 0 toward 1 at `t` seconds; overshoots slightly when underdamped. 0 before the start.
    public func value(at t: Double) -> Double {
        guard t > 0 else { return 0 }
        let w0 = 2 * Double.pi / response
        let z = min(damping, 0.999)
        let wd = w0 * (1 - z * z).squareRoot()
        return 1 - exp(-z * w0 * t) * (cos(wd * t) + z * w0 / wd * sin(wd * t))
    }

    /// When the motion is within 1% of rest: settled to the eye.
    public var settleTime: Double { log(100) / (min(damping, 0.999) * 2 * Double.pi / response) }
}
