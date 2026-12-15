import Foundation

/// The listening meter is the mark itself (DIRECTION-v2): 13 bars under a decrescendo envelope, the newest
/// level entering at the wide end and flowing right into the point. Pure geometry, in points, with the
/// origin at the meter's top-left; the overlay draws it in a `Canvas`.
public enum Hairpin {
    public static let bars = 13
    public static let barWidth = 2.0
    /// Centre to centre. 13 bars at 6 pt fill the spec's 76 pt meter with a 1 pt margin each side.
    public static let pitch = 6.0
    public static let height = 20.0
    public static let minBar = 2.0
    public static let leading = 1.0
    /// The meter's frame; the point sits 6 pt right of the last bar.
    public static let width = 76.0
    public static let pointDiameter = 6.0
    public static var pointCenterX: Double { leading + Double(bars - 1) * pitch + barWidth + 6 + pointDiameter / 2 }

    /// Envelope at a bar position (0 = wide end, 12 = beside the point): 1 → 0.18.
    public static func envelope(_ position: Double) -> Double {
        1 - 0.82 * min(max(position, 0), Double(bars - 1)) / Double(bars - 1)
    }

    public struct Bar: Sendable, Equatable {
        /// Centre x.
        public var x: Double
        public var height: Double
        public var opacity: Double
    }

    static func centre(_ position: Double) -> Double { leading + barWidth / 2 + position * pitch }

    /// While listening. `levels` is newest first; `phase` (0..<1) is how far the stream has moved since the
    /// last tick, so bars slide continuously instead of jumping 30 times a second. The oldest bar fades
    /// into the point as the next tick approaches. Silence draws a dotted hairpin of 2 pt dots.
    public static func flowing(levels: [Double], phase: Double) -> [Bar] {
        let f = min(max(phase, 0), 1)
        return levels.prefix(bars).enumerated().map { i, level in
            let position = Double(i) + f
            let last = i == bars - 1
            return Bar(x: centre(position),
                       height: max(minBar, height * envelope(position) * min(max(level, 0), 1)),
                       opacity: last ? 1 - f : 1)
        }
    }

    /// Release: from the frame at `phase`, each bar travels to the point and shrinks to nothing on the
    /// snappy spring, bar 0 first and each next one 10 ms later.
    public static func converging(levels: [Double], phase: Double, elapsed: Double) -> [Bar] {
        flowing(levels: levels, phase: phase).enumerated().map { i, bar in
            let p = min(max(SpringCurve.snappy.value(at: elapsed - Double(i) * staggerStep), 0), 1)
            return Bar(x: bar.x + (pointCenterX - bar.x) * p, height: bar.height * (1 - p), opacity: bar.opacity * (1 - p))
        }
    }

    public static let staggerStep = 0.010
    /// How long the converge runs before every bar has reached the point.
    public static var convergeDuration: Double { Double(bars - 1) * staggerStep + SpringCurve.snappy.settleTime }

    /// Reduce Motion: a still hairpin at full envelope; only its opacity follows the voice.
    public static func still(level: Double) -> (bars: [Bar], opacity: Double) {
        let bars = (0..<bars).map { Bar(x: centre(Double($0)), height: height * envelope(Double($0)), opacity: 1) }
        return (bars, 0.35 + 0.65 * min(max(level, 0), 1))
    }
}

/// The meter's input: smoothed levels sampled at 30 Hz, newest first.
public struct LevelRing: Sendable, Equatable {
    public static let rate = 30.0
    public private(set) var levels: [Double] = Array(repeating: 0, count: Hairpin.bars)
    /// Counts pushes, so a view can tell a new tick from a redraw.
    public private(set) var ticks = 0

    public init() {}

    public mutating func push(_ level: Double) {
        levels.removeLast()
        levels.insert(min(max(level, 0), 1), at: 0)
        ticks += 1
    }

    /// The loudest of the recent samples, for Reduce Motion and the menu bar point.
    public var recentPeak: Double { levels.prefix(4).max() ?? 0 }
}
