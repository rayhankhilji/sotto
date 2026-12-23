import Foundation

/// CSS-style cubic Bézier timing, for animations SwiftUI can't interpolate itself (the underline
/// draw-in, drawn by a `TextRenderer`). Control points are (x1, y1) and (x2, y2); the curve runs from (0, 0) to (1, 1).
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
