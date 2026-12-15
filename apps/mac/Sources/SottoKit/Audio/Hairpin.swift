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
        /// 0 draws no bar: silence shows only the arms.
        public var height: Double
        public var opacity: Double
        /// Distance from the centre line to this bar's two arm dots; 0 when the bar reaches the envelope.
        public var arm: Double
        public var armOpacity: Double
    }

    static func centre(_ position: Double) -> Double { leading + barWidth / 2 + position * pitch }

    /// One bar at a level, `converge` (0...1) of the way into the point. Below 1.6 pt a bar isn't drawn;
    /// wherever a bar falls short of the envelope the outline shows as two 2 pt dots on the arms, so
    /// silence reads as the dotted mark. Matches `design/app/prototype/instrument.js` `drawMeter`.
    static func bar(_ i: Int, level: Double, converge: Double) -> Bar {
        let c = min(max(converge, 0), 1)
        let arm = height / 2 * envelope(Double(i))
        let raw = 2 * arm * min(max(level, 0), 1)
        let h = (raw < 1.6 ? 0 : max(minBar, raw)) * (1 - c)
        let x0 = centre(Double(i))
        let showsArms = h / 2 < arm - 1.5 && c < 0.98
        return Bar(x: x0 + (pointCenterX - x0) * c, height: h, opacity: 1 - c * 0.6,
                   arm: showsArms ? (arm - 1) * (1 - c) : 0, armOpacity: showsArms ? 0.3 * (1 - c) : 0)
    }

    /// While listening. `levels` is newest first (`bars + 1` of them); `phase` (0..<1) is how far time has
    /// moved since the last tick. Each bar eases from its sample toward the next older one, so the voice
    /// flows from the wide end into the point without jumping 30 times a second.
    public static func flowing(levels: [Double], phase: Double) -> [Bar] {
        (0..<bars).map { bar($0, level: level(levels, $0, phase), converge: 0) }
    }

    static func level(_ levels: [Double], _ i: Int, _ phase: Double) -> Double {
        let f = min(max(phase, 0), 1)
        let newer = i < levels.count ? levels[i] : 0
        let older = i + 1 < levels.count ? levels[i + 1] : 0
        return newer + (older - newer) * f
    }

    /// Release: from the frame at `phase`, each bar travels to the point and shrinks to nothing on the
    /// snappy spring, bar 0 first and each next one 10 ms later.
    public static func converging(levels: [Double], phase: Double, elapsed: Double) -> [Bar] {
        (0..<bars).map { i in
            bar(i, level: level(levels, i, phase), converge: SpringCurve.snappy.value(at: elapsed - Double(i) * staggerStep))
        }
    }

    public static let staggerStep = 0.010
    /// How long the converge runs before every bar has reached the point.
    public static var convergeDuration: Double { Double(bars - 1) * staggerStep + SpringCurve.snappy.settleTime }

    /// Reduce Motion: a still hairpin at full envelope; only its opacity follows the voice.
    public static func still(levels: [Double]) -> (bars: [Bar], opacity: Double) {
        let average = levels.prefix(bars).reduce(0, +) / Double(bars)
        return ((0..<bars).map { bar($0, level: 1, converge: 0) }, 0.35 + 0.65 * min(1, average * 1.6))
    }
}

/// The meter's input: smoothed levels sampled at 30 Hz, newest first.
public struct LevelRing: Sendable, Equatable {
    public static let rate = 30.0
    /// One more than the bars, so the oldest bar has a sample to ease toward.
    public private(set) var levels: [Double] = Array(repeating: 0, count: Hairpin.bars + 1)
    /// Counts pushes, so a view can tell a new tick from a redraw.
    public private(set) var ticks = 0

    public init() {}

    public mutating func push(_ level: Double) {
        levels.removeLast()
        levels.insert(min(max(level, 0), 1), at: 0)
        ticks += 1
    }

}
