import SwiftUI

// MARK: - Logo

/// The Sotto mark: four rounded voice bars, rising and settling like a spoken phrase.
/// The same bars live in the overlay pill, so the logo *is* the product moment.
/// `tile`: on a violet squircle (app icon, chat avatar). Otherwise bare violet bars.
struct SottoMark: View {
    var size: CGFloat = 28
    var tile = true

    static let bars: [CGFloat] = [0.42, 0.78, 1.0, 0.6]

    var body: some View {
        ZStack {
            if tile {
                RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                    .fill(LinearGradient(colors: [Color(hex: 0x7767F5), Brand.violet, Color(hex: 0x4433C6)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.02)], startPoint: .top, endPoint: .bottom),
                                  lineWidth: max(0.5, size * 0.018))
            }
            HStack(spacing: size * (tile ? 0.07 : 0.1)) {
                ForEach(Array(Self.bars.enumerated()), id: \.offset) { _, h in
                    Capsule()
                        .fill(tile ? Color.white : Brand.violet)
                        .frame(width: size * (tile ? 0.085 : 0.13), height: size * (tile ? 0.46 : 0.78) * h)
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Sotto")
    }
}

/// Mark + "Sotto".
struct Wordmark: View {
    var size: CGFloat = 20
    var color: Color = Theme.ink
    var showMark = true
    var body: some View {
        HStack(spacing: size * 0.38) {
            if showMark { SottoMark(size: size * 1.1) }
            Text("Sotto")
                .font(.system(size: size, weight: .semibold))
                .tracking(-size * 0.02)
                .foregroundStyle(color)
        }
        .accessibilityElement(children: .ignore)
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
        let rate: CGFloat = target > value ? 20 : 6
        value += (target - value) * min(1, rate * dt)
        return value
    }
}

/// The signature waveform: dots that swell into bars with your voice (center-weighted, each bar with
/// its own organic phase), a travelling breath when quiet, and a shimmer while working.
/// Drawn in a Canvas at display rate, so it stays silky with many bars.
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
            let lvl = smoother.step(toward: mode == .live ? level : 0, at: tl.date)
            Canvas { ctx, size in
                let total = CGFloat(count) * dot + CGFloat(count - 1) * spacing
                var x = (size.width - total) / 2
                for i in 0..<count {
                    let h = height(i, t, lvl)
                    let rect = CGRect(x: x, y: (size.height - h) / 2, width: dot, height: h)
                    ctx.fill(Path(roundedRect: rect, cornerRadius: dot / 2), with: .color(color.opacity(opacity(i, t))))
                    x += dot + spacing
                }
            }
        }
        .frame(width: CGFloat(count) * dot + CGFloat(count - 1) * spacing, height: maxHeight)
        .accessibilityHidden(true)
    }

    /// 1 at the center, falling off toward the edges.
    private func envelope(_ i: Int) -> CGFloat {
        let x = (CGFloat(i) / CGFloat(max(1, count - 1))) * 2 - 1
        return 0.3 + 0.7 * (1 - x * x)
    }

    private func height(_ i: Int, _ t: TimeInterval, _ lvl: CGFloat) -> CGFloat {
        switch mode {
        case .still: return dot
        case .working:
            let phase = sin(t * 6.5 - Double(i) * 0.7)
            return dot + CGFloat(max(0, phase)) * dot * 0.9
        case .live:
            let seed = Double(i) * 1.913
            let organic = 0.55 + 0.45 * CGFloat(sin(t * 8.7 + seed) * 0.5 + 0.5) * CGFloat(sin(t * 3.1 + seed * 2.3) * 0.25 + 0.75)
            let breath = CGFloat(max(0, sin(t * 2.2 - Double(i) * 0.5))) * dot * 0.5
            let h = dot + (maxHeight - dot) * min(1, lvl * 1.5) * envelope(i) * organic
            return max(dot + breath * (1 - min(1, lvl * 4)), h)
        }
    }

    private func opacity(_ i: Int, _ t: TimeInterval) -> Double {
        switch mode {
        case .working: return 0.3 + 0.7 * max(0, sin(t * 6.5 - Double(i) * 0.7))
        case .still: return 0.55
        case .live: return 0.6 + 0.4 * Double(envelope(i))
        }
    }
}
