import AppKit
import SottoKit
import SwiftUI

/// Onboarding's layout (ONBOARDING.md §2): a fixed 840 × 560 window, the painting at 8 on the left, the column
/// 376 wide at x 416, and bands at fixed y so every step lines up.
enum OnboardingLayout {
    static let size = CGSize(width: Tokens.Layout.onboardingWidth, height: Tokens.Layout.onboardingHeight)
    static let paintingInset: CGFloat = 8
    static let painting = CGSize(width: Tokens.Layout.onboardingPainting, height: Tokens.Layout.onboardingHeight - 16)
    static let paintingRadius = Theme.Radius.lg
    static let columnX: CGFloat = 416
    static let column = Tokens.Layout.onboardingColumn
    static let stage = Tokens.Layout.onboardingStage
    /// Welcome's two-line title pushes its stage down 32.
    static let welcomeStage = Tokens.Layout.onboardingStage - 32
    static let cardPadding = Theme.Space.pt20
    static let cardRadius = Theme.Radius.md
}

/// One status chip style everywhere (ONBOARDING.md §2): 24 tall, a 12 pt icon and a label, always one line.
/// Turning to Allowed is the granted moment (MOTION.md §5.3): the capsule's width settles, the tint crossfades,
/// the label swaps with a blur and the check draws in.
struct StatusChip: View {
    enum Kind: Equatable {
        case waiting, allowed, needsYou, skipped
        /// A chip with no icon or tint (a model row with nothing found).
        case plain

        var label: String {
            switch self {
            case .waiting: "Waiting"
            case .allowed: "Allowed"
            case .needsYou: "Needs you"
            case .skipped: "Skipped"
            case .plain: ""
            }
        }
    }

    let kind: Kind
    /// Overrides the kind's own label ("Found", "Answered in 640 ms").
    var label: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var text: String { label ?? kind.label }

    var body: some View {
        HStack(spacing: Theme.Space.pt6) {
            ZStack {
                switch kind {
                case .waiting: WaitingDots().transition(.scale(scale: 0).combined(with: .opacity))
                case .allowed:
                    CheckMark(color: Theme.success, lineWidth: 1.75)
                        .frame(width: 10, height: 8)
                        .transition(Motion.popIn(reduceMotion))
                case .needsYou:
                    SottoIconImage(icon: .chevronRight, size: 12).transition(.opacity)
                case .skipped:
                    Capsule().frame(width: 8, height: 1.5).transition(.opacity)
                case .plain: EmptyView()
                }
            }
            .frame(width: kind == .plain ? 0 : 12, height: 12)
            ZStack {
                Text(text)
                    .font(Theme.font(.label))
                    .lineLimit(1)
                    .fixedSize()
                    .id(text)
                    .transition(.swap(reduceMotion))
            }
        }
        .foregroundStyle(foreground)
        .padding(.leading, kind == .plain ? 10 : 8)
        .padding(.trailing, 10)
        .frame(height: Tokens.Layout.statusChip)
        .background(kind == .allowed ? Theme.successTint : Theme.control, in: Capsule())
        .fixedSize()
        .animation(Motion.grant(reduceMotion), value: kind)
        .animation(Motion.settle(reduceMotion), value: text)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }

    private var foreground: Color {
        switch kind {
        case .allowed: Theme.success
        case .needsYou: Theme.text
        case .skipped: Theme.textTertiary
        case .waiting, .plain: Theme.textSecondary
        }
    }
}

/// Three 4 pt dots in a wave, 1.2 s a cycle, 0.2 s apart (MOTION.md §5.4). Reduce Motion: still, at 60 %.
struct WaitingDots: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2) {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .frame(width: 3, height: 3)
                        .opacity(reduceMotion ? 0.6 : Self.opacity(t - 0.2 * Double(i)))
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// 0.3 → 1 → 0.3 over 1.2 s.
    static func opacity(_ t: Double) -> Double {
        let phase = (t / 1.2).truncatingRemainder(dividingBy: 1)
        let wave = 0.5 - 0.5 * cos(2 * .pi * phase)
        return 0.3 + 0.7 * wave
    }
}

/// A stage card (ONBOARDING.md §2): `raised`, radius 14, a raised hairline, padding 20, filling the stage.
struct StageCard<Content: View>: View {
    var height: CGFloat = OnboardingLayout.stage
    var padding: CGFloat = OnboardingLayout.cardPadding
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .padding(padding)
            .frame(width: OnboardingLayout.column, height: height, alignment: .topLeading)
            .surface(Theme.raised, radius: OnboardingLayout.cardRadius, edge: Theme.lineRaised)
    }
}

/// A permission card's header (56 tall): a 40 pt icon tile, the title over its one-line reason, the chip. The
/// tile gives once (1 → 1.04 → 1) when the permission turns on.
struct PermissionHeader: View {
    let icon: SottoIcon
    let title: String
    let reason: String
    let chip: StatusChip.Kind
    @State private var give = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Theme.Space.pt12) {
            SottoIconImage(icon: icon, size: 20)
                .foregroundStyle(chip == .allowed ? Theme.success : Theme.text)
                .frame(width: 40, height: 40)
                .background(chip == .allowed ? Theme.successTint : Theme.control, in: Theme.shape(Theme.Radius.sm))
                .animation(Motion.tint, value: chip)
                .scaleEffect(give ? 1.04 : 1)
            VStack(alignment: .leading, spacing: Theme.Space.pt2) {
                Text(title).textStyle(.title).foregroundStyle(Theme.text).lineLimit(1)
                Text(reason).textStyle(.meta).foregroundStyle(Theme.textSecondary).lineLimit(1)
            }
            Spacer(minLength: Theme.Space.pt8)
            StatusChip(kind: chip)
        }
        .frame(height: 56)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(chip.label.lowercased())")
        .onChange(of: chip) { _, now in
            guard now == .allowed, !reduceMotion else { return }
            withAnimation(Motion.grant(false).delay(0.04)) { give = true }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(200))
                withAnimation(Motion.grant(false)) { give = false }
            }
        }
    }
}

/// The level meter (ONBOARDING.md §3.2): 42 bars, 4 wide with 4 gaps, following the live level on
/// `Springs.meter`. At rest they're 2 pt dots in `textTertiary`; while hearing you, `accent`.
struct LevelMeter: View {
    let level: Double
    @State private var history = [Double](repeating: 0, count: LevelMeter.bars)
    static let bars = 42
    static let height: CGFloat = 48

    var body: some View {
        let hearing = level > 0.06
        HStack(alignment: .center, spacing: 4) {
            ForEach(0..<Self.bars, id: \.self) { i in
                Capsule()
                    .fill(history[i] > 0.04 ? Theme.accent : Theme.textTertiary)
                    .frame(width: 4, height: max(2, min(1, history[i] * 1.6) * Self.height))
            }
        }
        .frame(maxWidth: .infinity, minHeight: Self.height, maxHeight: Self.height)
        .animation(Tokens.Springs.meter.animation, value: history)
        .onChange(of: level) { _, value in
            history.removeFirst()
            history.append(value)
        }
        .accessibilityElement()
        .accessibilityLabel(hearing ? "Hearing you" : "Quiet")
    }
}

/// The Accessibility list as a diagram (ONBOARDING.md §3.4), drawn with tokens: two generic rows and Sotto's,
/// whose switch turns on every 2.4 s while waiting, and stays on once the real one is.
struct AccessibilityDiagram: View {
    /// Waiting for the user: the switch loops.
    let looping: Bool
    /// Sotto is trusted: the switch is on and still.
    let on: Bool
    @State private var flipped = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            row(icon: nil, name: nil, on: false).divider(.bottom)
            row(icon: NSApp?.applicationIconImage, name: "Sotto", on: on || flipped || (looping && reduceMotion))
        }
        .padding(.horizontal, Theme.Space.pt12)
        .frame(width: 304, height: 64)
        .background(Theme.control, in: Theme.shape(Theme.Radius.sm))
        .accessibilityElement()
        .accessibilityLabel("Sotto in the Accessibility list, switched on")
        .task(id: looping && !on && !reduceMotion) {
            guard looping, !on, !reduceMotion else {
                flipped = false
                return
            }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Tokens.Duration.waitingLoop - 1.2))
                guard !Task.isCancelled else { return }
                withAnimation(Motion.settle(false)) { flipped = true }
                try? await Task.sleep(for: .seconds(1.2))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: Tokens.Duration.base)) { flipped = false }
            }
        }
    }

    private func row(icon: NSImage?, name: String?, on: Bool) -> some View {
        HStack(spacing: Theme.Space.pt8) {
            if let icon {
                Image(nsImage: icon).resizable().interpolation(.high).frame(width: 16, height: 16)
            } else {
                Theme.shape(Theme.Radius.xs).fill(Theme.textTertiary.opacity(0.5)).frame(width: 16, height: 16)
            }
            if let name {
                Text(name).font(Theme.font(.meta)).foregroundStyle(Theme.text).lineLimit(1)
            } else {
                Capsule().fill(Theme.textTertiary.opacity(0.4)).frame(width: 96, height: 6)
            }
            Spacer(minLength: 0)
            MiniSwitch(on: on)
        }
        .frame(height: 32)
    }
}

/// A 26 × 15 switch for the diagram: the knob slides on `settle`, the track tints over 160 ms.
struct MiniSwitch: View {
    let on: Bool

    var body: some View {
        Capsule()
            .fill(on ? Theme.accent : Theme.textTertiary.opacity(0.45))
            .frame(width: 26, height: 15)
            .overlay(alignment: on ? .trailing : .leading) {
                Circle().fill(Theme.onAccent).frame(width: 13, height: 13).padding(1)
            }
            .animation(Motion.settle(false), value: on)
    }
}

/// A numbered how-to line: a 20 pt disc and one line of body.
struct HowToRow: View {
    let number: Int
    let text: String
    /// Done already: the disc shows a check.
    var done = false

    var body: some View {
        HStack(spacing: Theme.Space.pt12) {
            ZStack {
                if done {
                    CheckMark(color: Theme.textSecondary, lineWidth: 1.5).frame(width: 9, height: 7)
                } else {
                    Text("\(number)").font(Theme.font(.caption)).foregroundStyle(Theme.textSecondary)
                }
            }
            .frame(width: 20, height: 20)
            .background(Theme.control, in: Circle())
            Text(text).textStyle(.body).foregroundStyle(Theme.text).lineLimit(1)
        }
        .frame(height: 40, alignment: .leading)
    }
}
