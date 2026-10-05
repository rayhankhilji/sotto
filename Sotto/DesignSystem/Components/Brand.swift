import SwiftUI

// MARK: - Logo

/// The Sotto mark: forest tile, iris voice orb with three bars, ember spark. Pure vector.
struct SottoMark: View {
    var size: CGFloat = 28
    var tile = true

    var body: some View {
        ZStack {
            if tile {
                RoundedRectangle(cornerRadius: size * 0.235, style: .continuous)
                    .fill(LinearGradient(colors: [Color(hex: 0x16392E), Brand.forest], startPoint: .top, endPoint: .bottom))
                RoundedRectangle(cornerRadius: size * 0.235, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [.white.opacity(0.14), .white.opacity(0.03)], startPoint: .top, endPoint: .bottom),
                                  lineWidth: max(0.5, size * 0.012))
            }
            Circle()
                .fill(RadialGradient(colors: [Color(hex: 0xEEE7FF), Brand.iris, Color(hex: 0x9F86F0)],
                                     center: UnitPoint(x: 0.36, y: 0.3), startRadius: 0, endRadius: size * 0.36))
                .frame(width: size * 0.56, height: size * 0.56)
                .offset(x: -size * 0.03, y: size * 0.035)
            HStack(spacing: size * 0.045) {
                ForEach([0.5, 1.0, 0.68], id: \.self) { h in
                    Capsule().fill(Brand.forest).frame(width: size * 0.058, height: size * 0.24 * h)
                }
            }
            .offset(x: -size * 0.03, y: size * 0.035)
            SparkMarks(size: size * 0.19)
                .offset(x: size * 0.25, y: -size * 0.25)
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Sotto")
    }
}

/// The two ember ticks — "sound coming out".
struct SparkMarks: View {
    var color: Color = Brand.ember
    var size: CGFloat = 20
    var body: some View {
        Canvas { ctx, sz in
            let w = sz.width, h = sz.height
            for (a, b) in [(CGPoint(x: w * 0.16, y: h * 0.46), CGPoint(x: w * 0.30, y: h * 0.06)),
                           (CGPoint(x: w * 0.50, y: h * 0.68), CGPoint(x: w * 0.90, y: h * 0.40))] {
                var p = Path(); p.move(to: a); p.addLine(to: b)
                ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: max(1.4, sz.width * 0.16), lineCap: .round))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// "sotto" in Instrument Serif with the spark.
struct Wordmark: View {
    var size: CGFloat = 28
    var color: Color = Theme.ink
    var body: some View {
        HStack(alignment: .top, spacing: size * 0.03) {
            Text("sotto").font(Typo.serif(size)).foregroundStyle(color)
            SparkMarks(size: size * 0.3).offset(y: size * 0.04)
        }
        .accessibilityLabel("Sotto")
    }
}

// MARK: - Voice waveform

/// Smooths raw levels with a fast attack and slow release, so bars feel physical rather than jittery.
final class LevelSmoother {
    private(set) var value: CGFloat = 0
    private var last: Date?
    func step(toward target: CGFloat, at date: Date) -> CGFloat {
        let dt = CGFloat(min(0.05, max(0, date.timeIntervalSince(last ?? date))))
        last = date
        let rate: CGFloat = target > value ? 22 : 7
        value += (target - value) * min(1, rate * dt)
        return value
    }
}

/// The signature waveform: a row of dots that swell into bars with your voice (center-weighted, with
/// a gentle travelling breath when quiet), and collapse into a shimmering row while working.
struct VoiceDots: View {
    enum Mode { case live, working, still }
    var level: CGFloat
    var mode: Mode = .live
    var count = 11
    var color: Color = .white
    var dot: CGFloat = 3.2
    var spacing: CGFloat = 3
    var maxHeight: CGFloat = 20

    @State private var smoother = LevelSmoother()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: mode == .still || reduceMotion)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let lvl = smoothed(at: tl.date)
            HStack(spacing: spacing) {
                ForEach(0..<count, id: \.self) { i in
                    Capsule()
                        .fill(color.opacity(opacity(i, t)))
                        .frame(width: dot, height: height(i, t, lvl))
                }
            }
            .frame(height: maxHeight)
        }
        .accessibilityHidden(true)
    }

    private func smoothed(at date: Date) -> CGFloat {
        smoother.step(toward: mode == .live ? level : 0, at: date)
    }

    /// 1 at the center, falling off toward the edges.
    private func envelope(_ i: Int) -> CGFloat {
        let x = (CGFloat(i) / CGFloat(max(1, count - 1))) * 2 - 1
        return 0.35 + 0.65 * (1 - x * x)
    }

    private func height(_ i: Int, _ t: TimeInterval, _ lvl: CGFloat) -> CGFloat {
        switch mode {
        case .still: return dot
        case .working:
            let phase = sin(t * 7 - Double(i) * 0.65)
            return dot + CGFloat(max(0, phase)) * 2.2
        case .live:
            let organic = 0.62 + 0.38 * CGFloat(sin(t * 9.5 + Double(i) * 1.9) * 0.5 + 0.5)
            let breath = CGFloat(max(0, sin(t * 2.4 - Double(i) * 0.55))) * 1.6
            let h = dot + (maxHeight - dot) * min(1, lvl * 1.35) * envelope(i) * organic
            return max(dot + breath * (1 - min(1, lvl * 4)), h)
        }
    }

    private func opacity(_ i: Int, _ t: TimeInterval) -> Double {
        switch mode {
        case .working: return 0.35 + 0.65 * max(0, sin(t * 7 - Double(i) * 0.65))
        case .still: return 0.5
        case .live: return 0.55 + 0.45 * Double(envelope(i))
        }
    }
}
