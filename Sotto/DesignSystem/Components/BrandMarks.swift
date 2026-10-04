import SwiftUI

/// Brand illustration from the asset catalog, with a gentle idle float.
struct Illustration: View {
    let name: String
    var float = true
    @State private var up = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(name)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .offset(y: float && up && !reduceMotion ? -3 : 0)
            .onAppear {
                guard float, !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 3.2).repeatForever(autoreverses: true)) { up = true }
            }
            .accessibilityHidden(true)
    }
}

/// The two/three orange "sound" ticks from the logo. Pulses when `active`.
struct SparkMarks: View {
    var color: Color = Brand.orange
    var size: CGFloat = 22
    var active = true
    @State private var phase = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Canvas { ctx, sz in
            let w = sz.width, h = sz.height
            let strokes: [(CGPoint, CGPoint)] = [
                (CGPoint(x: w * 0.18, y: h * 0.42), CGPoint(x: w * 0.30, y: h * 0.06)),
                (CGPoint(x: w * 0.52, y: h * 0.62), CGPoint(x: w * 0.88, y: h * 0.38)),
            ]
            for (a, b) in strokes {
                var p = Path(); p.move(to: a); p.addLine(to: b)
                ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: max(2, sz.width * 0.13), lineCap: .round))
            }
        }
        .frame(width: size, height: size)
        .scaleEffect(active && phase && !reduceMotion ? 1.12 : 1, anchor: .bottomLeading)
        .opacity(active ? 1 : 0.85)
        .onAppear {
            guard active, !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { phase = true }
        }
        .accessibilityHidden(true)
    }
}

/// "Sotto" wordmark: rounded heavy type with the orange spark ticks.
struct Wordmark: View {
    var size: CGFloat = 40
    var color: Color = Theme.ink
    var animated = false
    var body: some View {
        HStack(alignment: .top, spacing: size * 0.02) {
            Text("Sotto")
                .font(.system(size: size, weight: .heavy, design: .rounded))
                .tracking(-size * 0.02)
                .foregroundStyle(color)
            SparkMarks(size: size * 0.42, active: animated)
                .offset(y: -size * 0.08)
        }
        .accessibilityLabel("Sotto")
    }
}

/// Live audio waveform: bars driven by recent RMS levels (0…1).
struct Waveform: View {
    var levels: [Float]
    var barCount = 18
    var color: Color = Brand.lavender
    var minHeight: CGFloat = 3

    var body: some View {
        GeometryReader { geo in
            let spacing: CGFloat = 2.5
            let barW = max(2, (geo.size.width - spacing * CGFloat(barCount - 1)) / CGFloat(barCount))
            HStack(alignment: .center, spacing: spacing) {
                ForEach(0..<barCount, id: \.self) { i in
                    Capsule()
                        .fill(color.opacity(0.55 + 0.45 * Double(shape(i))))
                        .frame(width: barW, height: max(minHeight, geo.size.height * CGFloat(level(i)) * shape(i)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.interactiveSpring(response: 0.12, dampingFraction: 0.7), value: levels)
        }
    }

    private func level(_ i: Int) -> Float {
        guard !levels.isEmpty else { return 0 }
        let idx = levels.count - barCount + i
        return idx >= 0 && idx < levels.count ? levels[idx] : 0
    }
    /// Center-weighted envelope so the bar group reads as a voice shape.
    private func shape(_ i: Int) -> CGFloat {
        let x = (CGFloat(i) / CGFloat(max(1, barCount - 1))) * 2 - 1
        return 0.45 + 0.55 * (1 - x * x)
    }
}
