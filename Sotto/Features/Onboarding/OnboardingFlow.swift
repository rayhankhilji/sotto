import SwiftUI

enum OnboardingStep: Int, CaseIterable {
    case welcome, name, resonate, engine, model, microphone, accessibility, shortcut, download, practice, done

    var showsProgress: Bool { self != .welcome && self != .done }

    var caption: String {
        switch self {
        case .welcome: ""
        case .name: "nice to meet you"
        case .resonate: "more thinking, more doing"
        case .engine: "your call"
        case .model: "runs on your Mac"
        case .microphone: "say hi!"
        case .accessibility: "works everywhere"
        case .shortcut: "one key away"
        case .download: "almost there"
        case .practice: "just speak it"
        case .done: "you're in your flow"
        }
    }

    var stageTint: Color {
        switch self {
        case .welcome, .engine, .done: Brand.forest
        case .name, .shortcut, .practice: Brand.lilac
        case .microphone, .download: Color(hex: 0xEDE4FF)
        default: Color(hex: 0xF1EDE1)
        }
    }
}

/// Full-window onboarding: content column + animated stage. The welcome screen is full-bleed.
struct OnboardingFlow: View {
    @Environment(AppState.self) private var app
    @State private var forward = true

    private var step: OnboardingStep { OnboardingStep(rawValue: app.prefs.onboardingStep) ?? .welcome }

    var body: some View {
        ZStack {
            if step == .welcome {
                WelcomeScreen { go(1) }
                    .transition(.opacity)
            } else {
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        topBar.frame(height: 40).padding(.top, 30)
                        ZStack(alignment: .topLeading) {
                            stepView(step)
                                .id(step)
                                .transition(.asymmetric(
                                    insertion: .offset(x: forward ? 40 : -40).combined(with: .opacity).combined(with: .softBlur),
                                    removal: .offset(x: forward ? -40 : 40).combined(with: .opacity)))
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                    .padding(.horizontal, 52)
                    .padding(.bottom, 36)
                    .frame(minWidth: 440, maxWidth: 540)

                    Stage(step: step)
                        .padding(12)
                }
                .transition(.opacity)
            }
        }
        .animation(Motion.pick(.spring(response: 0.55, dampingFraction: 0.86)), value: step)
        .onAppear { app.permissions.startPolling() }
        .onDisappear { app.permissions.stopPolling() }
    }

    private var visibleSteps: [OnboardingStep] {
        OnboardingStep.allCases.filter { s in
            guard s.showsProgress else { return false }
            if s == .model { return app.prefs.engineMode == .local }
            if s == .download { return app.prefs.engineMode == .local }
            return true
        }
    }

    private var topBar: some View {
        HStack(spacing: 14) {
            if step != .done {
                IconButton(symbol: "chevron.left", help: "Back", size: 30) { go(-1) }
            }
            if step.showsProgress {
                let steps = visibleSteps
                SegmentedProgress(current: steps.firstIndex(of: step) ?? 0, total: steps.count)
            }
            Spacer()
        }
    }

    @ViewBuilder private func stepView(_ step: OnboardingStep) -> some View {
        switch step {
        case .welcome: EmptyView()
        case .name: NameStep { go(1) }
        case .resonate: ResonateStep { go(1) }
        case .engine: EngineStep { go(1) }
        case .model: ModelStep { go(1) }
        case .microphone: MicrophoneStep { go(1) }
        case .accessibility: AccessibilityStep { go(1) }
        case .shortcut: ShortcutStep { go(1) }
        case .download: DownloadStep { go(1) }
        case .practice: PracticeStep { go(1) }
        case .done: DoneStep {
            app.prefs.onboardingComplete = true
            app.startServices()
        }
        }
    }

    private func go(_ delta: Int) {
        forward = delta > 0
        var next = step.rawValue + delta
        while let s = OnboardingStep(rawValue: next), shouldSkip(s) { next += delta > 0 ? 1 : -1 }
        app.prefs.onboardingStep = max(0, min(OnboardingStep.allCases.count - 1, next))
    }

    private func shouldSkip(_ s: OnboardingStep) -> Bool {
        switch s {
        case .model: app.prefs.engineMode != .local
        case .download: app.prefs.engineMode != .local || app.isModelReady
        default: false
        }
    }
}

// MARK: - Welcome

private struct WelcomeScreen: View {
    let next: () -> Void
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Brand.forest.ignoresSafeArea()
            RadialGradient(colors: [Color(hex: 0x1C4A3D), Brand.forest], center: .center, startRadius: 40, endRadius: 520)
                .ignoresSafeArea()
            VStack(spacing: 0) {
                Spacer()
                VoiceOrb(size: 230)
                    .scaleEffect(shown ? 1 : 0.6)
                    .opacity(shown ? 1 : 0)
                    .animation(.spring(response: 0.9, dampingFraction: 0.7), value: shown)
                Wordmark(size: 76, color: Brand.cream, animated: true)
                    .padding(.top, 6)
                    .entrance(1, visible: shown)
                Text("Think. Speak. Do.")
                    .font(Typo.serif(28, italic: true))
                    .foregroundStyle(Brand.lavender)
                    .padding(.top, 2)
                    .entrance(2, visible: shown)
                Text("Talk naturally and Sotto writes it for you in every app, cleaned up and in your style.")
                    .font(.system(size: 15))
                    .foregroundStyle(Brand.cream.opacity(0.7))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
                    .padding(.top, 18)
                    .entrance(3, visible: shown)
                Spacer()
                Button("Get started", action: next)
                    .buttonStyle(.sotto(.lavender, size: .large))
                    .keyboardShortcut(.defaultAction)
                    .entrance(4, visible: shown)
                Text("No account needed · Works offline, or in the cloud")
                    .font(Typo.caption).foregroundStyle(Brand.cream.opacity(0.45))
                    .padding(.top, 14)
                    .entrance(5, visible: shown)
            }
            .padding(.bottom, 44)
        }
        .onAppear { DispatchQueue.main.async { shown = true } }
    }
}

// MARK: - Stage

/// Right-hand animated panel. Its tint and scene morph between steps.
private struct Stage: View {
    let step: OnboardingStep
    @Environment(AppState.self) private var app

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(step.stageTint)
                .animation(Motion.pick(.easeInOut(duration: 0.5)), value: step)
            sceneView
                .padding(40)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .id(sceneID)
                .transition(.asymmetric(insertion: .scale(scale: 0.9).combined(with: .opacity).combined(with: .softBlur),
                                        removal: .opacity))
            if !step.caption.isEmpty {
                HStack(alignment: .top, spacing: 4) {
                    Text(step.caption)
                        .font(Typo.hand(30))
                        .foregroundStyle(step.stageTint == Brand.forest ? Brand.cream : Brand.forest)
                        .fixedSize()
                        .padding(.horizontal, 6)
                        .rotationEffect(.degrees(-3))
                    SparkMarks(size: 18)
                }
                .padding(30)
                .id("cap-\(step)")
                .transition(.opacity.combined(with: .offset(y: 10)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private var sceneID: String {
        switch step {
        case .microphone: "mic"
        case .download: "download"
        default: "\(step)-\(app.prefs.engineMode.rawValue)"
        }
    }

    @ViewBuilder private var sceneView: some View {
        switch step {
        case .welcome: SceneArt(kind: .orb)
        case .name: NameStage(name: app.prefs.firstName)
        case .resonate: SceneArt(kind: .polish)
        case .engine: SceneArt(kind: app.prefs.engineMode == .local ? .privacy : .cloud)
        case .model: SceneArt(kind: .privacy)
        case .microphone: MicStage()
        case .accessibility: SceneArt(kind: .apps)
        case .shortcut: SceneArt(kind: .keycap(app.prefs.hotkey.keycaps))
        case .download: SceneArt(kind: .download(progress: app.isModelReady ? 1 : app.downloader.progress))
        case .practice: SceneArt(kind: .polish)
        case .done: SceneArt(kind: .celebrate)
        }
    }
}

private struct NameStage: View {
    let name: String
    var body: some View {
        VStack(spacing: 18) {
            VoiceOrb(size: 120)
            Text(name.isEmpty ? "Hello." : "Hi, \(name).")
                .font(Typo.serif(64))
                .foregroundStyle(Brand.forest)
                .contentTransition(.interpolate)
                .animation(Motion.snappy, value: name)
                .lineLimit(1)
                .minimumScaleFactor(0.4)
        }
    }
}

/// The orb listens live once the microphone is allowed.
private struct MicStage: View {
    @Environment(AppState.self) private var app
    var body: some View {
        let level = CGFloat(app.recorder.levels.suffix(4).reduce(0, +) / 4)
        SceneArt(kind: .mic(level: app.recorder.isRecording ? level : 0))
    }
}

// MARK: - Shared chrome

/// Wispr-style segmented progress.
struct SegmentedProgress: View {
    let current: Int
    let total: Int
    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<total, id: \.self) { i in
                Capsule()
                    .fill(i <= current ? Theme.ink : Theme.hairline)
                    .frame(height: 4)
                    .animation(Motion.soft.delay(Double(i) * 0.02), value: current)
            }
        }
        .frame(maxWidth: 300)
    }
}

/// Serif title that reveals word by word.
struct RevealTitle: View {
    let text: String
    var size: CGFloat = 40
    @State private var shown = false

    var body: some View {
        let words = text.split(separator: " ").map(String.init)
        FlowWrap(spacing: size * 0.22) {
            ForEach(Array(words.enumerated()), id: \.offset) { i, w in
                Text(w)
                    .font(Typo.serif(size))
                    .foregroundStyle(Theme.ink)
                    .opacity(shown || Motion.snapshotting ? 1 : 0)
                    .offset(y: shown || Motion.snapshotting ? 0 : size * 0.35)
                    .blur(radius: shown || Motion.snapshotting ? 0 : 6)
                    .animation(Motion.pick(.spring(response: 0.55, dampingFraction: 0.85)).delay(0.04 * Double(i)), value: shown)
            }
        }
        .onAppear { DispatchQueue.main.async { shown = true } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Title + subtitle + content + bottom-aligned primary action.
struct StepScaffold<Content: View, Footer: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer
    @State private var visible = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 20).frame(maxHeight: 56)
            RevealTitle(text: title, size: 42)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.inkMuted)
                    .lineSpacing(2)
                    .padding(.top, 10)
                    .fixedSize(horizontal: false, vertical: true)
                    .entrance(2, visible: visible)
            }
            content
                .padding(.top, 26)
                .entrance(3, visible: visible)
            Spacer(minLength: 20)
            footer
                .entrance(4, visible: visible)
        }
        .modifier(AppearFlag(visible: $visible))
    }
}
