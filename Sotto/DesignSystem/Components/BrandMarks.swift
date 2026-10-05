import SwiftUI

// MARK: - Logo

/// The Sotto mark: a forest squircle holding a lavender voice orb with three cream voice bars and
/// an orange spark. Pure vector, so it's crisp from 16 px menu-bar size to the 1024 px app icon.
struct SottoMark: View {
    var size: CGFloat = 28
    /// Bars breathe (used while listening / on the welcome screen).
    var animated = false
    var level: CGFloat = 0
    var tile = true

    var body: some View {
        ZStack {
            if tile {
                RoundedRectangle(cornerRadius: size * 0.235, style: .continuous)
                    .fill(LinearGradient(colors: [Color(hex: 0x123B30), Brand.forest], startPoint: .top, endPoint: .bottom))
                RoundedRectangle(cornerRadius: size * 0.235, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: max(0.5, size * 0.01))
            }
            Circle()
                .fill(RadialGradient(colors: [Color(hex: 0xEADFFF), Brand.lavender, Color(hex: 0xC6B0F7)],
                                     center: UnitPoint(x: 0.38, y: 0.32), startRadius: 0, endRadius: size * 0.36))
                .frame(width: size * 0.58, height: size * 0.58)
                .offset(x: -size * 0.03, y: size * 0.03)
            VoiceBars(count: 3, animated: animated, level: level, color: Brand.forest)
                .frame(width: size * 0.26, height: size * 0.26)
                .offset(x: -size * 0.03, y: size * 0.03)
            SparkMarks(size: size * 0.2, active: animated)
                .offset(x: size * 0.25, y: -size * 0.25)
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Sotto")
    }
}

/// Rounded vertical bars, tallest in the middle — the "voice" glyph.
struct VoiceBars: View {
    var count = 3
    var animated = false
    var level: CGFloat = 0
    var color: Color = Brand.forest
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !animated || reduceMotion)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            GeometryReader { geo in
                let w = geo.size.width / (CGFloat(count) * 1.9)
                HStack(alignment: .center, spacing: w * 0.9) {
                    ForEach(0..<count, id: \.self) { i in
                        Capsule().fill(color)
                            .frame(width: w, height: geo.size.height * height(i, t))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func height(_ i: Int, _ t: TimeInterval) -> CGFloat {
        let base: [CGFloat] = count == 3 ? [0.55, 1, 0.7] : (0..<count).map { j in
            let x = CGFloat(j) / CGFloat(max(1, count - 1)) * 2 - 1
            return 0.45 + 0.55 * (1 - x * x)
        }
        guard animated else { return base[i] }
        let wobble = 0.5 + 0.5 * sin(t * 5.2 + Double(i) * 1.7)
        let amp = 0.25 + level * 0.6
        return max(0.25, min(1, base[i] * (1 - amp) + base[i] * amp * CGFloat(wobble) * 1.3))
    }
}

/// The two orange "sound" ticks from the board. Pulses when `active`.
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
                (CGPoint(x: w * 0.16, y: h * 0.46), CGPoint(x: w * 0.30, y: h * 0.06)),
                (CGPoint(x: w * 0.50, y: h * 0.68), CGPoint(x: w * 0.90, y: h * 0.40)),
            ]
            for (a, b) in strokes {
                var p = Path(); p.move(to: a); p.addLine(to: b)
                ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: max(1.5, sz.width * 0.16), lineCap: .round))
            }
        }
        .frame(width: size, height: size)
        .scaleEffect(active && phase && !reduceMotion ? 1.14 : 1, anchor: .bottomLeading)
        .onAppear {
            guard active, !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.85).repeatForever(autoreverses: true)) { phase = true }
        }
        .accessibilityHidden(true)
    }
}

/// "sotto" wordmark in Instrument Serif with the spark.
struct Wordmark: View {
    var size: CGFloat = 40
    var color: Color = Theme.ink
    var animated = false
    var body: some View {
        HStack(alignment: .top, spacing: size * 0.04) {
            Text("sotto")
                .font(Typo.serif(size))
                .tracking(-size * 0.01)
                .foregroundStyle(color)
            SparkMarks(size: size * 0.32, active: animated)
                .offset(y: size * 0.02)
        }
        .accessibilityLabel("Sotto")
    }
}

// MARK: - Voice orb

/// Signature brand object: a soft lavender orb with breathing ripples. Reacts to `level` (0…1).
struct VoiceOrb: View {
    var size: CGFloat = 220
    var level: CGFloat = 0
    var showBars = true
    var tint: Color = Brand.lavender
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: reduceMotion)) { timeline in
            orb(at: timeline.date.timeIntervalSinceReferenceDate)
        }
        .accessibilityHidden(true)
    }

    private func orb(at t: Double) -> some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in ripple(progress: (t / 3.2 + Double(i) / 3).truncatingRemainder(dividingBy: 1)) }
            glow
            blob(at: t)
            if showBars {
                VoiceBars(count: 5, animated: !reduceMotion, level: level, color: Brand.forest.opacity(0.88))
                    .frame(width: size * 0.22, height: size * 0.17)
            }
        }
        .frame(width: size * 1.25, height: size * 1.25)
    }

    private func ripple(progress p: Double) -> some View {
        let d: CGFloat = size * (0.62 + 0.55 * CGFloat(p))
        return Circle()
            .stroke(tint.opacity((1 - p) * 0.45), lineWidth: 1.2)
            .frame(width: d, height: d)
    }

    private var glow: some View {
        let gradient = RadialGradient(colors: [tint.opacity(0.55), tint.opacity(0)], center: .center,
                                      startRadius: size * 0.2, endRadius: size * 0.62)
        return Circle().fill(gradient)
            .frame(width: size * 1.25, height: size * 1.25)
            .scaleEffect(1 + level * 0.12)
    }

    private func blob(at t: Double) -> some View {
        let gradient = RadialGradient(colors: [Color(hex: 0xF4EEFF), tint, Color(hex: 0xB79CF2)],
                                      center: UnitPoint(x: 0.36, y: 0.3), startRadius: 0, endRadius: size * 0.42)
        let breathe: CGFloat = reduceMotion ? 0 : 0.012 * CGFloat(sin(t * 1.6))
        let scale: CGFloat = 1 + level * 0.08 + breathe
        return BlobShape(phase: reduceMotion ? 0 : t, amplitude: 0.035 + level * 0.06)
            .fill(gradient)
            .frame(width: size * 0.62, height: size * 0.62)
            .shadow(color: Color(hex: 0x7B5CC8).opacity(0.35), radius: size * 0.08, y: size * 0.04)
            .scaleEffect(scale)
    }
}

/// A circle whose radius wobbles with a few sine harmonics — organic, alive.
struct BlobShape: Shape {
    var phase: Double
    var amplitude: CGFloat

    var animatableData: AnimatablePair<Double, CGFloat> {
        get { AnimatablePair(phase, amplitude) }
        set { phase = newValue.first; amplitude = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = min(rect.width, rect.height) / 2
        var path = Path()
        let steps = 96
        for i in 0...steps {
            let a = Double(i) / Double(steps) * .pi * 2
            let wobble = sin(a * 3 + phase * 1.3) * 0.6 + sin(a * 5 - phase * 0.9) * 0.4
            let rr = r * (1 + amplitude * CGFloat(wobble))
            let p = CGPoint(x: c.x + CGFloat(cos(a)) * rr, y: c.y + CGFloat(sin(a)) * rr)
            i == 0 ? path.move(to: p) : path.addLine(to: p)
        }
        path.closeSubpath()
        return path
    }
}

// MARK: - Waveform

/// Live audio waveform: bars driven by recent RMS levels (0…1), center-weighted.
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
            .animation(.interactiveSpring(response: 0.14, dampingFraction: 0.72), value: levels)
        }
    }

    private func level(_ i: Int) -> Float {
        guard !levels.isEmpty else { return 0 }
        let idx = levels.count - barCount + i
        return idx >= 0 && idx < levels.count ? levels[idx] : 0
    }
    private func shape(_ i: Int) -> CGFloat {
        let x = (CGFloat(i) / CGFloat(max(1, barCount - 1))) * 2 - 1
        return 0.4 + 0.6 * (1 - x * x)
    }
}

/// Decorative waveform that animates on its own (for marketing-style scenes).
struct AmbientWaveform: View {
    var barCount = 24
    var color: Color = Brand.lavender
    var intensity: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let levels = (0..<barCount).map { i -> Float in
                let v = 0.35 + 0.35 * sin(t * 4.1 + Double(i) * 0.55) + 0.25 * sin(t * 7.3 + Double(i) * 1.3)
                return Float(max(0.08, min(1, v * Double(intensity))))
            }
            Waveform(levels: levels, barCount: barCount, color: color)
        }
    }
}
