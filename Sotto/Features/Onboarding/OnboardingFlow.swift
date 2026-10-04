import SwiftUI

enum OnboardingStep: Int, CaseIterable {
    case welcome, intro, name, resonate, model, microphone, accessibility, shortcut, download, practice, done

    /// Steps that show the segmented progress bar (Wispr shows it on the question screens).
    var showsProgress: Bool { ![.welcome, .intro, .done].contains(self) }

    var art: (name: String, caption: String, tint: Color) {
        switch self {
        case .welcome: ("illo-justspeak", "Just speak it.", Theme.canvas)
        case .intro: ("illo-sitting", "Your voice, everywhere.", Theme.canvas)
        case .name: ("illo-face", "Nice to meet you.", Brand.lilac)
        case .resonate: ("illo-coffee", "More thinking. More doing.", Theme.canvas)
        case .model: ("illo-laptop", "Runs on your Mac. Free, forever.", Brand.lilac)
        case .microphone: ("illo-phone", "Same energy. Less typing.", Brand.lavender)
        case .accessibility: ("illo-walking", "Works across your entire computer.", Theme.canvas)
        case .shortcut: ("illo-cap", "One key away.", Brand.lilac)
        case .download: ("illo-headphones", "In your flow.", Brand.lavender)
        case .practice: ("illo-lying", "Send it.", Theme.canvas)
        case .done: ("illo-thinking", "Brain to text in seconds.", Brand.lilac)
        }
    }
}

/// Full-window onboarding: content column on the left, illustration panel on the right.
struct OnboardingFlow: View {
    @Environment(AppState.self) private var app
    @State private var forward = true

    private var step: OnboardingStep {
        OnboardingStep(rawValue: app.prefs.onboardingStep) ?? .welcome
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                topBar
                    .frame(height: 44)
                    .padding(.top, 34)
                ZStack {
                    stepView(step)
                        .id(step)
                        .transition(.asymmetric(
                            insertion: .offset(x: forward ? 36 : -36).combined(with: .opacity),
                            removal: .offset(x: forward ? -36 : 36).combined(with: .opacity)))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .padding(.horizontal, 56)
            .padding(.bottom, 40)
            .frame(minWidth: 440, maxWidth: 560)

            ArtPanel(step: step)
                .padding(14)
        }
        .animation(Motion.pick(Motion.soft), value: step)
        .onAppear { app.permissions.startPolling() }
        .onDisappear { app.permissions.stopPolling() }
    }

    private var topBar: some View {
        HStack(spacing: 14) {
            if step.rawValue > 1 && step != .done {
                IconButton(symbol: "chevron.left", help: "Back", size: 30) { go(-1) }
            }
            if step.showsProgress {
                SegmentedProgress(current: step.rawValue - 2, total: OnboardingStep.allCases.count - 3)
            } else {
                Wordmark(size: 22, animated: false).opacity(step == .welcome ? 0 : 1)
            }
            Spacer()
        }
    }

    @ViewBuilder private func stepView(_ step: OnboardingStep) -> some View {
        switch step {
        case .welcome: WelcomeStep { go(1) }
        case .intro: IntroStep { go(1) }
        case .name: NameStep { go(1) }
        case .resonate: ResonateStep { go(1) }
        case .model: ModelStep { go(1) }
        case .microphone: MicrophoneStep { go(1) }
        case .accessibility: AccessibilityStep { go(1) }
        case .shortcut: ShortcutStep { go(app.isModelReady ? 2 : 1) }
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
        // Skip the download screen going backwards once the model is ready.
        if delta < 0, OnboardingStep(rawValue: next) == .download, app.isModelReady { next -= 1 }
        app.prefs.onboardingStep = max(0, min(OnboardingStep.allCases.count - 1, next))
    }
}

/// Wispr-style segmented progress (filled segments for completed steps).
struct SegmentedProgress: View {
    let current: Int
    let total: Int
    var body: some View {
        HStack(spacing: 6) {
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

/// Right-hand illustration card with a handwritten caption.
private struct ArtPanel: View {
    let step: OnboardingStep
    var body: some View {
        let art = step.art
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: Theme.radiusXL, style: .continuous)
                .fill(art.tint == Theme.canvas ? Theme.surfaceSunk : art.tint)
            Illustration(name: art.name)
                .padding(48)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .id(art.name)
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            HStack(alignment: .top, spacing: 6) {
                Text(art.caption)
                    .font(Typo.hand(34))
                    .foregroundStyle(art.tint == Theme.canvas ? Theme.ink : Brand.forest)
                    .rotationEffect(.degrees(-4))
                    .fixedSize(horizontal: false, vertical: true)
                SparkMarks(size: 20)
            }
            .padding(34)
            .id("cap-\(art.caption)")
            .transition(.opacity.combined(with: .offset(y: 8)))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(Motion.pick(Motion.soft), value: step)
    }
}

// MARK: - Shared step chrome

/// Title + subtitle + content + bottom-aligned primary button.
struct StepScaffold<Content: View, Footer: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer
    @State private var visible = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 24).frame(maxHeight: 70)
            Text(title)
                .font(Typo.display(34))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .entrance(0, visible: visible)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.inkMuted)
                    .padding(.top, 10)
                    .fixedSize(horizontal: false, vertical: true)
                    .entrance(1, visible: visible)
            }
            content
                .padding(.top, 28)
                .entrance(2, visible: visible)
            Spacer(minLength: 20)
            footer
                .entrance(3, visible: visible)
        }
        .modifier(AppearFlag(visible: $visible))
    }
}
