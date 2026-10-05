import SwiftUI

/// Animated vector illustrations. Each scene is designed on a 360×300 canvas and scales to fit,
/// so it stays crisp at any size and loops gently (frozen under Reduce Motion).
enum SceneKind: Equatable {
    case orb, polish, apps, keycap([String]), privacy, cloud, dictionary, snippets, notes, celebrate
    case mic(level: CGFloat)
    case download(progress: Double)
}

struct SceneArt: View {
    let kind: SceneKind
    var body: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / 360, geo.size.height / 300)
            content
                .frame(width: 360, height: 300)
                .scaleEffect(scale)
                .frame(width: geo.size.width, height: geo.size.height)
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private var content: some View {
        switch kind {
        case .orb: VoiceOrb(size: 220)
        case .mic(let level): VoiceOrb(size: 220, level: level)
        case .polish: PolishScene()
        case .apps: AppsScene()
        case .keycap(let keys): KeycapScene(keys: keys)
        case .privacy: PrivacyScene()
        case .cloud: CloudScene()
        case .dictionary: DictionaryScene()
        case .snippets: SnippetScene()
        case .notes: NotesScene()
        case .celebrate: CelebrateScene()
        case .download(let p): DownloadScene(progress: p)
        }
    }
}

/// Drives a looping phase counter for scenes (`phase` = 0..<count), paused under Reduce Motion.
private struct Looper: ViewModifier {
    @Binding var phase: Int
    let count: Int
    let interval: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content.task {
            guard !reduceMotion else { phase = count - 1; return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                withAnimation(Motion.soft) { phase = (phase + 1) % count }
            }
        }
    }
}

private extension View {
    func loop(_ phase: Binding<Int>, count: Int, every interval: Double) -> some View {
        modifier(Looper(phase: phase, count: count, interval: interval))
    }
}

// MARK: - Polish: messy speech becomes clean text

private struct PolishScene: View {
    @State private var phase = 0
    private let raw: [(String, Bool)] = [("um", true), ("so", true), ("let's", false), ("meet", false), ("tuesday", false),
                                          ("at", false), ("two", true), ("no", true), ("wait", true), ("three", false)]
    var body: some View {
        VStack(spacing: 14) {
            // Raw transcript card
            FlowWrap(spacing: 5) {
                ForEach(Array(raw.enumerated()), id: \.offset) { i, item in
                    Text(item.0)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(item.1 && phase >= 1 ? Brand.orange : Brand.forest.opacity(0.75))
                        .strikethrough(item.1 && phase >= 1, color: Brand.orange)
                        .opacity(item.1 && phase >= 2 ? 0.25 : 1)
                }
            }
            .padding(16)
            .frame(width: 300, alignment: .leading)
            .background(.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(alignment: .topLeading) {
                Label("Heard", systemImage: "waveform").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Brand.forest.opacity(0.5)).offset(x: 14, y: -18)
            }
            .rotationEffect(.degrees(-2))

            Image(systemName: "sparkles")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Brand.orange)
                .scaleEffect(phase >= 2 ? 1.15 : 0.9)
                .rotationEffect(.degrees(phase >= 2 ? 12 : -8))

            Text("Let's meet Tuesday at 3.")
                .font(Typo.serif(26))
                .foregroundStyle(Brand.cream)
                .padding(.horizontal, 20).padding(.vertical, 14)
                .background(Brand.forest, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .shadow(color: Brand.forest.opacity(0.25), radius: 14, y: 8)
                .rotationEffect(.degrees(1.5))
                .opacity(phase >= 2 ? 1 : 0)
                .offset(y: phase >= 2 ? 0 : 16)
                .scaleEffect(phase >= 2 ? 1 : 0.94)
        }
        .loop($phase, count: 4, every: 1.3)
    }
}

/// Simple wrapping layout for word chips.
struct FlowWrap: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? 300
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, width: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > maxW, x > 0 { y += row + spacing; x = 0; row = 0 }
            x += s.width + spacing; row = max(row, s.height); width = max(width, x)
        }
        return CGSize(width: min(maxW, width), height: y + row)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > bounds.maxX, x > bounds.minX { y += row + spacing; x = bounds.minX; row = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
            x += s.width + spacing; row = max(row, s.height)
        }
    }
}

// MARK: - Apps: works everywhere

private struct AppsScene: View {
    @State private var phase = 0
    private let apps: [(String, String)] = [("envelope.fill", "Mail"), ("number", "Team chat"), ("message.fill", "Messages"),
                                            ("doc.text.fill", "Docs"), ("chevron.left.forwardslash.chevron.right", "Code"), ("globe", "Browser")]
    var body: some View {
        ZStack {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(78), spacing: 18), count: 3), spacing: 18) {
                ForEach(Array(apps.enumerated()), id: \.offset) { i, app in
                    let active = phase == i
                    VStack(spacing: 6) {
                        Image(systemName: app.0)
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(active ? Brand.forest : Brand.forest.opacity(0.55))
                            .frame(width: 58, height: 58)
                            .background(active ? Brand.lavender : .white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(active ? Brand.forest.opacity(0.7) : Color(hex: 0xE6E1D3), lineWidth: active ? 1.5 : 1))
                            .scaleEffect(active ? 1.08 : 1)
                            .shadow(color: active ? Color(hex: 0x7B5CC8).opacity(0.3) : .clear, radius: 10, y: 4)
                        Text(app.1).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Brand.forest.opacity(0.6))
                    }
                }
            }
            .offset(y: -22)
            MiniBar(listening: true)
                .offset(y: 118)
        }
        .loop($phase, count: apps.count, every: 1.0)
    }
}

/// Miniature Sotto bar used inside scenes.
struct MiniBar: View {
    var listening: Bool
    var body: some View {
        HStack(spacing: 8) {
            SottoMark(size: 20, animated: listening, tile: false)
            AmbientWaveform(barCount: 14, color: Brand.lavender, intensity: listening ? 1 : 0.2)
                .frame(width: 70, height: 16)
            Text("esc").font(.system(size: 9.5, weight: .semibold, design: .rounded)).foregroundStyle(Brand.cream.opacity(0.8))
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
        }
        .padding(.horizontal, 12).frame(height: 34)
        .background(Brand.forest, in: Capsule())
        .shadow(color: .black.opacity(0.2), radius: 10, y: 5)
    }
}

// MARK: - Keycap: hold to talk

private struct KeycapScene: View {
    let keys: [String]
    @State private var phase = 0
    var body: some View {
        let pressed = phase == 1 || phase == 2
        VStack(spacing: 30) {
            HStack(spacing: 12) {
                ForEach(keys, id: \.self) { k in
                    Text(k)
                        .font(.system(size: k.count > 2 ? 26 : 34, weight: .medium, design: .rounded))
                        .foregroundStyle(Brand.forest)
                        .frame(width: 96, height: 92)
                        .background(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .fill(LinearGradient(colors: [.white, Color(hex: 0xF3F0E6)], startPoint: .top, endPoint: .bottom))
                                .shadow(color: Brand.forest.opacity(pressed ? 0.1 : 0.22), radius: pressed ? 2 : 0, y: pressed ? 2 : 7)
                        )
                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color(hex: 0xE2DCCB)))
                        .offset(y: pressed ? 5 : 0)
                        .overlay {
                            if pressed {
                                RoundedRectangle(cornerRadius: 22, style: .continuous)
                                    .stroke(Brand.lavender, lineWidth: 3)
                                    .padding(-6)
                                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                            }
                        }
                }
            }
            ZStack {
                if pressed {
                    MiniBar(listening: true).transition(.scale(scale: 0.4, anchor: .center).combined(with: .opacity))
                } else if phase == 3 {
                    Text("Sent ✓").font(.system(size: 13, weight: .semibold)).foregroundStyle(Brand.cream)
                        .padding(.horizontal, 14).frame(height: 34)
                        .background(Brand.forest, in: Capsule())
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                } else {
                    Capsule().fill(Brand.forest.opacity(0.85)).frame(width: 40, height: 8)
                        .transition(.opacity)
                }
            }
            .frame(height: 40)
            Text(phase == 0 ? "hold" : (pressed ? "speak" : "let go"))
                .font(Typo.hand(26)).foregroundStyle(Brand.forest.opacity(0.7))
                .fixedSize().padding(.horizontal, 6)
                .contentTransition(.opacity)
        }
        .loop($phase, count: 4, every: 1.1)
    }
}

// MARK: - Privacy: on this Mac

private struct PrivacyScene: View {
    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Brand.forest)
                    .frame(width: 250, height: 160)
                VoiceOrb(size: 110)
                Image(systemName: "lock.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Brand.forest)
                    .frame(width: 34, height: 34)
                    .background(Brand.cream, in: Circle())
                    .overlay(Circle().strokeBorder(Brand.forest, lineWidth: 2))
                    .offset(x: 112, y: -68)
            }
            Path { p in
                p.move(to: CGPoint(x: 0, y: 0)); p.addLine(to: CGPoint(x: 300, y: 0))
                p.addLine(to: CGPoint(x: 284, y: 14)); p.addLine(to: CGPoint(x: 16, y: 14)); p.closeSubpath()
            }
            .fill(Color(hex: 0xD9D3C2))
            .frame(width: 300, height: 14)
        }
    }
}

// MARK: - Cloud: instant, smart

private struct CloudScene: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            ZStack {
                ForEach(0..<5, id: \.self) { i in
                    let p = CGFloat((t * 0.6 + Double(i) / 5).truncatingRemainder(dividingBy: 1))
                    Capsule().fill(Brand.lavender.opacity(Double(1 - p)))
                        .frame(width: 34 * (1 - p) + 8, height: 4)
                        .offset(x: -150 + 300 * p, y: CGFloat(i * 26 - 52))
                }
                Image(systemName: "cloud.fill")
                    .font(.system(size: 150))
                    .foregroundStyle(LinearGradient(colors: [.white, Color(hex: 0xEDE6FB)], startPoint: .top, endPoint: .bottom))
                    .shadow(color: Color(hex: 0x7B5CC8).opacity(0.25), radius: 20, y: 10)
                VoiceBars(count: 5, animated: !reduceMotion, level: 0.5, color: Brand.forest)
                    .frame(width: 60, height: 36)
                    .offset(y: 10)
                SparkMarks(size: 26).offset(x: 86, y: -64)
            }
        }
    }
}

// MARK: - Dictionary chips

private struct DictionaryScene: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let words: [(String, CGPoint, Color)] = [
        ("Siobhan", CGPoint(x: -90, y: -80), .white), ("Kubernetes", CGPoint(x: 70, y: -95), Brand.lavender),
        ("Sotto", CGPoint(x: -20, y: -10), Brand.forest), ("gpt‑oss", CGPoint(x: 100, y: 10), .white),
        ("Nguyễn", CGPoint(x: -110, y: 70), Brand.lilac), ("btw → by the way", CGPoint(x: 50, y: 90), .white),
    ]
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            ZStack {
                ForEach(Array(words.enumerated()), id: \.offset) { i, w in
                    Text(w.0)
                        .font(i == 2 ? Typo.serif(30) : .system(size: 15, weight: .semibold))
                        .foregroundStyle(w.2 == Brand.forest ? Brand.cream : Brand.forest)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(w.2, in: Capsule())
                        .overlay(Capsule().strokeBorder(Brand.forest.opacity(w.2 == .white ? 0.12 : 0)))
                        .shadow(color: Brand.forest.opacity(0.12), radius: 8, y: 4)
                        .rotationEffect(.degrees(Double(i % 3) * 3 - 3))
                        .offset(x: w.1.x, y: w.1.y + CGFloat(sin(t * 0.9 + Double(i) * 1.4)) * 5)
                }
            }
        }
    }
}

// MARK: - Snippets

private struct SnippetScene: View {
    @State private var phase = 0
    var body: some View {
        VStack(spacing: 18) {
            HStack(spacing: 8) {
                Image(systemName: "waveform").foregroundStyle(Brand.forest.opacity(0.6))
                Text("“my calendar link”").font(.system(size: 16, weight: .semibold)).foregroundStyle(Brand.forest)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(.white, in: Capsule())
            .overlay(Capsule().strokeBorder(Color(hex: 0xE6E1D3)))
            Image(systemName: "arrow.down").font(.system(size: 16, weight: .bold)).foregroundStyle(Brand.orange)
                .offset(y: phase == 1 ? 4 : 0)
            VStack(alignment: .leading, spacing: 6) {
                Text("Grab any time that works for you:").font(.system(size: 14)).foregroundStyle(Brand.cream.opacity(0.85))
                Text("cal.com/alex/30min").font(.system(size: 15, weight: .semibold)).foregroundStyle(Brand.lavender).underline()
            }
            .padding(18)
            .frame(width: 280, alignment: .leading)
            .background(Brand.forest, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .scaleEffect(phase >= 1 ? 1 : 0.92)
            .opacity(phase >= 1 ? 1 : 0.35)
        }
        .loop($phase, count: 3, every: 1.2)
    }
}

// MARK: - Notes

private struct NotesScene: View {
    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(0..<4, id: \.self) { j in
                        Capsule().fill(Brand.forest.opacity(0.18)).frame(width: CGFloat([150, 120, 160, 90][j]), height: 6)
                    }
                }
                .padding(22)
                .frame(width: 210, height: 150, alignment: .topLeading)
                .background(i == 2 ? Color(hex: 0xFBF8E4) : (i == 1 ? Brand.lilac : .white), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .shadow(color: Brand.forest.opacity(0.1), radius: 10, y: 5)
                .rotationEffect(.degrees(Double(i - 1) * 6))
                .offset(x: CGFloat(i - 1) * 26, y: CGFloat(i - 1) * -8)
            }
            Text("idea!").font(Typo.hand(30)).foregroundStyle(Brand.orange).rotationEffect(.degrees(-10)).offset(x: 70, y: -70)
            VoiceOrb(size: 70, showBars: true).offset(x: -110, y: 80)
        }
    }
}

// MARK: - Celebrate

private struct CelebrateScene: View {
    @State private var burst = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ZStack {
            ForEach(0..<14, id: \.self) { i in
                let angle = Double(i) / 14 * .pi * 2
                SparkMarks(color: i % 3 == 0 ? Brand.lavender : Brand.orange, size: 18, active: false)
                    .rotationEffect(.radians(angle + .pi / 2))
                    .offset(x: CGFloat(cos(angle)) * (burst ? 135 : 40), y: CGFloat(sin(angle)) * (burst ? 120 : 36))
                    .opacity(burst ? 1 : 0)
            }
            VoiceOrb(size: 170, showBars: false)
            Image(systemName: "checkmark")
                .font(.system(size: 34, weight: .bold))
                .foregroundStyle(Brand.forest)
                .scaleEffect(burst ? 1 : 0.2)
        }
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.7, dampingFraction: 0.6).delay(0.15)) { burst = true }
        }
    }
}

// MARK: - Download

private struct DownloadScene: View {
    let progress: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            ZStack {
                Circle().fill(.white).frame(width: 200, height: 200)
                    .shadow(color: Color(hex: 0x7B5CC8).opacity(0.18), radius: 20, y: 8)
                WaveFill(progress: progress, phase: t * 2.2)
                    .fill(LinearGradient(colors: [Brand.lavender, Color(hex: 0xB79CF2)], startPoint: .top, endPoint: .bottom))
                    .frame(width: 200, height: 200)
                    .clipShape(Circle())
                    .animation(Motion.soft, value: progress)
                Circle().strokeBorder(Brand.forest.opacity(0.1), lineWidth: 1).frame(width: 200, height: 200)
                Text("\(Int(progress * 100))%")
                    .font(Typo.serif(48))
                    .foregroundStyle(Brand.forest)
                    .contentTransition(.numericText())
            }
        }
    }
}

private struct WaveFill: Shape {
    var progress: Double
    var phase: Double
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }
    func path(in rect: CGRect) -> Path {
        let level = rect.maxY - rect.height * CGFloat(min(1, max(0.04, progress)))
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        for x in stride(from: rect.minX, through: rect.maxX, by: 4) {
            let y = level + CGFloat(sin(Double(x) / 26 + phase)) * 6
            p.addLine(to: CGPoint(x: x, y: y))
        }
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}
