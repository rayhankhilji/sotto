import SwiftUI

// MARK: - Logo

/// The Sotto mark: a bold lowercase "s" on a sun-yellow squircle, with a leaf-green dot where the
/// voice starts. `tile: false` draws just the "s" and dot (menu bar, inline).
struct SottoMark: View {
    var size: CGFloat = 28
    var tile = true
    var tint: Color = Brand.ink

    var body: some View {
        ZStack {
            if tile {
                RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                    .fill(Brand.sun)
                RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                    .strokeBorder(Brand.sunDeep.opacity(0.18), lineWidth: max(0.5, size * 0.012))
            }
            Text("s")
                .font(Typo.brand(size * (tile ? 0.84 : 1.0), 760))
                .foregroundStyle(tile ? Brand.ink : tint)
                .offset(x: -size * (tile ? 0.03 : 0.08), y: -size * (tile ? 0.075 : 0.09))
            Circle()
                .fill(Brand.leaf)
                .frame(width: size * (tile ? 0.15 : 0.2), height: size * (tile ? 0.15 : 0.2))
                .offset(x: size * (tile ? 0.235 : 0.27), y: -size * (tile ? 0.21 : 0.2))
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Sotto")
    }
}

/// Mark + "sotto".
struct Wordmark: View {
    var size: CGFloat = 20
    var color: Color = Theme.ink
    var showMark = true
    var body: some View {
        HStack(spacing: size * 0.4) {
            if showMark { SottoMark(size: size * 1.25) }
            Text("sotto")
                .font(Typo.brand(size * 1.05, 700))
                .tracking(-size * 0.02)
                .foregroundStyle(color)
                .offset(y: -size * 0.04)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sotto")
    }
}

// MARK: - Voice waveform

private struct LevelMeterKey: EnvironmentKey { static let defaultValue: LevelMeter? = nil }
extension EnvironmentValues {
    /// The live microphone meter. When set, the waveform polls it every frame instead of taking `level`.
    var levelMeter: LevelMeter? {
        get { self[LevelMeterKey.self] }
        set { self[LevelMeterKey.self] = newValue }
    }
}

/// Smooths raw levels with a fast attack and slow release, so bars feel physical rather than jittery.
final class LevelSmoother {
    private(set) var value: CGFloat = 0
    private var last: Date?
    func step(toward target: CGFloat, at date: Date) -> CGFloat {
        let dt = CGFloat(min(0.05, max(0, date.timeIntervalSince(last ?? date))))
        last = date
        let rate: CGFloat = target > value ? 28 : 8
        value += (target - value) * min(1, rate * dt)
        return value
    }
}

/// Per-bar physics: each bar chases its own target with exponential smoothing (fast up, soft down),
/// so the waveform flows like liquid instead of snapping between frames.
final class BarPhysics {
    var heights: [CGFloat] = []
    private var last: Date?

    func step(targets: [CGFloat], at date: Date, rise: CGFloat = 34, fall: CGFloat = 13) -> [CGFloat] {
        let dt = CGFloat(min(0.05, max(0, date.timeIntervalSince(last ?? date))))
        last = date
        if heights.count != targets.count { heights = targets }
        for i in heights.indices {
            let k = targets[i] > heights[i] ? rise : fall
            heights[i] += (targets[i] - heights[i]) * (1 - exp(-k * dt))
        }
        return heights
    }
}

/// The signature waveform: dots that swell into bars with your voice (centre-weighted, each bar with
/// its own organic phase and spring), a travelling breath when quiet, and a shimmer while working.
/// Drawn in a Canvas at display rate (up to 120 Hz), so it stays silky.
struct VoiceDots: View {
    enum Mode { case live, working, still }
    var level: CGFloat
    var mode: Mode = .live
    var count = 9
    var color: Color = .white
    var dot: CGFloat = 3
    var spacing: CGFloat = 3
    var maxHeight: CGFloat = 18

    @State private var smoother = LevelSmoother()
    @State private var physics = BarPhysics()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.levelMeter) private var meter

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 120, paused: mode == .still || reduceMotion)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let input = meter.map { CGFloat($0.value) } ?? level
            let lvl = smoother.step(toward: mode == .live ? input : 0, at: tl.date)
            let hs = physics.step(targets: (0..<count).map { target($0, t, lvl) }, at: tl.date)
            Canvas { ctx, size in
                let total = CGFloat(count) * dot + CGFloat(count - 1) * spacing
                var x = (size.width - total) / 2
                for i in 0..<count {
                    let h = max(dot, hs[i])
                    let rect = CGRect(x: x, y: (size.height - h) / 2, width: dot, height: h)
                    ctx.fill(Path(roundedRect: rect, cornerRadius: dot / 2), with: .color(color.opacity(opacity(i, t))))
                    x += dot + spacing
                }
            }
        }
        .frame(width: CGFloat(count) * dot + CGFloat(count - 1) * spacing, height: maxHeight)
        .accessibilityHidden(true)
    }

    /// 1 at the centre, falling off toward the edges.
    private func envelope(_ i: Int) -> CGFloat {
        let x = (CGFloat(i) / CGFloat(max(1, count - 1))) * 2 - 1
        return 0.32 + 0.68 * (1 - x * x)
    }

    private func target(_ i: Int, _ t: TimeInterval, _ lvl: CGFloat) -> CGFloat {
        switch mode {
        case .still: return dot
        case .working:
            // A soft highlight sweeping across the row.
            let phase = sin(t * 6 - Double(i) * 0.75)
            return dot + CGFloat(max(0, phase)) * dot * 1.1
        case .live:
            let seed = Double(i) * 1.913
            let organic = 0.5 + 0.5 * CGFloat(sin(t * 7.9 + seed) * 0.5 + 0.5) * CGFloat(sin(t * 2.9 + seed * 2.3) * 0.3 + 0.7)
            let breath = CGFloat(max(0, sin(t * 2.0 - Double(i) * 0.55))) * dot * 0.6
            let h = dot + (maxHeight - dot) * min(1, lvl * 1.6) * envelope(i) * organic
            return max(dot + breath * (1 - min(1, lvl * 4)), h)
        }
    }

    private func opacity(_ i: Int, _ t: TimeInterval) -> Double {
        switch mode {
        case .working: return 0.32 + 0.68 * max(0, sin(t * 6 - Double(i) * 0.75))
        case .still: return 0.55
        case .live: return 0.62 + 0.38 * Double(envelope(i))
        }
    }
}

// MARK: - Avatar

/// The user's photo, or their initial on a sunny gradient. `editable` adds a hover camera and click-to-change.
struct AvatarView: View {
    @Environment(AppState.self) private var app
    var size: CGFloat = 34
    var editable = false
    @State private var hovering = false

    var body: some View {
        ZStack {
            if let img = app.avatar.image {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
            } else {
                LinearGradient(colors: [Brand.sun, Brand.blossom], startPoint: .topLeading, endPoint: .bottomTrailing)
                Text(initial).font(Typo.brand(size * 0.44, 680)).foregroundStyle(Brand.ink)
            }
            if editable && hovering {
                Color.black.opacity(0.38)
                Image(systemName: "camera.fill").font(.system(size: size * 0.32, weight: .semibold)).foregroundStyle(.white)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Color.black.opacity(0.06)))
        .contentShape(Circle())
        .onHover { h in if editable { withAnimation(Motion.pick(Motion.pop)) { hovering = h } } }
        .onTapGesture { if editable { app.avatar.choose() } }
        .contextMenu {
            if editable {
                Button("Choose photo…") { app.avatar.choose() }
                if app.avatar.image != nil { Button("Remove photo", role: .destructive) { app.avatar.remove() } }
            }
        }
        .help(editable ? "Change your photo" : "")
    }

    private var initial: String {
        String(app.prefs.firstName.prefix(1)).uppercased().isEmpty ? "S" : String(app.prefs.firstName.prefix(1)).uppercased()
    }
}
