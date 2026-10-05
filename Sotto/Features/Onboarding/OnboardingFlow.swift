import SwiftUI

enum OnboardingStep: Int, CaseIterable {
    case welcome, name, uses, engine, model, permissions, shortcut, download, practice, done

    var showsProgress: Bool { self != .welcome && self != .done }
}

struct OnboardingFlow: View {
    @Environment(AppState.self) private var app
    @State private var forward = true

    private var step: OnboardingStep { OnboardingStep(rawValue: app.prefs.onboardingStep) ?? .welcome }

    var body: some View {
        ZStack {
            if step == .welcome {
                WelcomeScreen { go(1) }
                    .transition(.opacity.combined(with: .scale(scale: 1.03)))
            } else {
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        header.frame(height: 32).padding(.top, 44)
                        ZStack(alignment: .topLeading) {
                            stepView(step)
                                .id(step)
                                .transition(.page(forward: forward))
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                    .padding(.horizontal, 44)
                    .padding(.bottom, 32)
                    .frame(width: 460)

                    Stage(step: step)
                        .padding([.top, .trailing, .bottom], 12)
                }
                .background(Theme.surface)
                .transition(.opacity)
            }
        }
        .animation(Motion.pick(Motion.glide), value: step)
        .onAppear { app.permissions.startWatching() }
    }

    private var visibleSteps: [OnboardingStep] {
        OnboardingStep.allCases.filter { $0.showsProgress && !shouldSkip($0) }
    }

    private var header: some View {
        HStack(spacing: 12) {
            IconButton(symbol: "chevron.left", help: "Back", size: 30, filled: true) { go(-1) }
                .opacity(step == .done ? 0 : 1)
            if step.showsProgress {
                let steps = visibleSteps
                ProgressDots(current: steps.firstIndex(of: step) ?? 0, total: steps.count)
            }
            Spacer()
        }
    }

    @ViewBuilder private func stepView(_ step: OnboardingStep) -> some View {
        switch step {
        case .welcome: EmptyView()
        case .name: NameStep { go(1) }
        case .uses: UsesStep { go(1) }
        case .engine: EngineStep { go(1) }
        case .model: ModelStep { go(1) }
        case .permissions: PermissionsStep { go(1) }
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
        withAnimation(Motion.pick(Motion.glide)) {
            app.prefs.onboardingStep = max(0, min(OnboardingStep.allCases.count - 1, next))
        }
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
    @State private var demo = DemoDriver(.dictate(heard: "", written: ""))
    @State private var shown = false

    var body: some View {
        ZStack(alignment: .bottom) {
            ArtBackdrop(plate: .dusk, drift: true).ignoresSafeArea()
            // Gentle vignette so white type always reads.
            LinearGradient(colors: [.black.opacity(0.18), .clear, .black.opacity(0.12)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea().allowsHitTesting(false)

            VStack(spacing: 0) {
                Wordmark(size: 19, color: .white)
                    .entrance(0, visible: shown)
                Spacer(minLength: 20)
                VStack(spacing: -4) {
                    Text("Speak.")
                    Text("It's written.")
                }
                    .font(.system(size: 64, weight: .semibold))
                    .tracking(-1.8)
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.12), radius: 20, y: 6)
                    .entrance(1, visible: shown)
                Text("Hold a key, talk naturally, and Sotto writes it for you, cleaned up and in your style, in any app on your Mac.")
                    .font(.system(size: 15.5))
                    .foregroundStyle(.white.opacity(0.82))
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .frame(maxWidth: 440)
                    .padding(.top, 18)
                    .entrance(2, visible: shown)
                Button(action: next) {
                    HStack(spacing: 8) {
                        Text("Get started")
                        Image(systemName: "arrow.right").font(.system(size: 12.5, weight: .semibold))
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 26).frame(height: 46)
                    .background(.white, in: Capsule())
                    .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
                }
                .buttonStyle(PressScale(scale: 0.96))
                .keyboardShortcut(.defaultAction)
                .padding(.top, 30)
                .entrance(3, visible: shown)
                HStack(spacing: 14) {
                    Label("Works in every app", systemImage: "square.grid.2x2")
                    Label("No account", systemImage: "person.crop.circle.badge.checkmark")
                    Label("Private by design", systemImage: "lock")
                }
                .labelStyle(SmallLabel())
                .foregroundStyle(.white.opacity(0.7))
                .padding(.top, 18)
                .entrance(4, visible: shown)

                GlassComposer(text: demo.composer, glow: demo.justInserted)
                    .padding(.top, 40)
                    .entrance(5, visible: shown)
                Spacer(minLength: 120)
            }
            .padding(.top, 44)
            .padding(.horizontal, 40)

            SottoBarView(model: demo.bar)
                .frame(height: 150)
                .allowsHitTesting(false)
                .padding(.bottom, 6)
                .entrance(6, visible: shown)
        }
        .onAppear {
            demo.script = .dictate(heard: "", written: "Hey Maya, the launch copy is ready. Sending it over in five minutes!")
            demo.start()
            DispatchQueue.main.async { shown = true }
        }
        .onDisappear { demo.stop() }
    }
}

private struct SmallLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.font(.system(size: 10.5, weight: .semibold))
            configuration.title.font(.system(size: 12, weight: .medium))
        }
    }
}

/// Frosted composer floating over the sky, where the welcome demo's words land.
private struct GlassComposer: View {
    let text: String
    let glow: Bool
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            AppIconView(app: KnownApp.pick([.slack, .messages], count: 1).first ?? .messages, size: 24)
            Group {
                if text.isEmpty {
                    Text("Message Maya").foregroundStyle(Theme.ink3)
                } else {
                    Text(text).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 2)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Brand.violetSoft.opacity(glow ? 0.8 : 0)))
                }
            }
            .font(.system(size: 14.5))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 3)
        }
        .padding(14)
        .frame(width: 420, height: 76, alignment: .topLeading)
        .background(Color.white.opacity(0.9), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white, lineWidth: 1))
        .shadow(color: Color(hex: 0x2A1E6A).opacity(0.22), radius: 30, y: 14)
        .animation(Motion.pick(Motion.glide), value: text)
    }
}

// MARK: - Stage

/// Right-hand panel: a live product demo tuned to the current step.
private struct Stage: View {
    let step: OnboardingStep
    @Environment(AppState.self) private var app
    @State private var demo = DemoDriver(.dictate(heard: "", written: ""))

    var body: some View {
        ProductDemo(driver: demo, app: demoApp, plate: plate,
                    showKey: step == .shortcut || step == .practice || step == .permissions,
                    userName: app.prefs.firstName.isEmpty ? "Alex" : app.prefs.firstName)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.black.opacity(0.06)))
            .onAppear(perform: configure)
            .onChange(of: step) { configure() }
            .onChange(of: app.prefs.shortcuts) { configure() }
    }

    private var demoApp: DemoApp {
        switch step {
        case .uses, .done: .mail
        case .permissions: .notes
        default: .chat
        }
    }

    private var plate: ArtPlate {
        switch step {
        case .engine, .model, .download: .morning
        default: .dusk
        }
    }

    private func configure() {
        demo.setKeys(talk: app.prefs.shortcuts.glyphs(.pushToTalk), command: app.prefs.shortcuts.glyphs(.commandMode))
        let script: DemoDriver.Script
        switch step {
        case .uses, .done:
            script = .command(before: "hey maya heres the copy lmk if its ok, can we ship tmrw",
                              after: "Hi Maya,\n\nHere's the final launch copy. Let me know if it looks good. Could we ship it tomorrow?\n\nThanks!")
        case .permissions:
            script = .handsFree(written: "Podcast idea: interview founders about the first thing they ever built. Short episodes, 20 minutes, weekly.")
        case .download:
            script = .hoverTools
        default:
            script = .dictate(heard: "", written: "Just finished it! Sending the final launch copy over in five minutes.")
        }
        if demo.script != script { demo.script = script; demo.start() }
        demo.bar.micNotice = nil
    }
}

// MARK: - Shared chrome

/// Progress as a row of segments that fill with a spring.
struct ProgressDots: View {
    let current: Int
    let total: Int
    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<total, id: \.self) { i in
                Capsule()
                    .fill(i <= current ? Brand.violet : Theme.lineStrong)
                    .frame(width: i == current ? 24 : 10, height: 4)
            }
        }
        .animation(Motion.pick(Motion.morph), value: current)
    }
}

/// Title that reveals word by word with a soft focus-pull.
struct RevealTitle: View {
    let text: String
    var size: CGFloat = 30
    var color: Color = Theme.ink
    @State private var shown = false

    var body: some View {
        let words = text.split(separator: " ").map(String.init)
        FlowWrap(spacing: size * 0.24, lineSpacing: size * 0.05) {
            ForEach(Array(words.enumerated()), id: \.offset) { i, w in
                Text(w)
                    .font(.system(size: size, weight: .semibold))
                    .tracking(-size * 0.02)
                    .foregroundStyle(color)
                    .opacity(shown || Motion.snapshotting ? 1 : 0)
                    .offset(y: shown || Motion.snapshotting ? 0 : size * 0.3)
                    .blur(radius: shown || Motion.snapshotting ? 0 : 5)
                    .animation(Motion.pick(Motion.glide).delay(0.03 * Double(i)), value: shown)
            }
        }
        .onAppear { DispatchQueue.main.async { shown = true } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Wrapping layout for words / chips.
struct FlowWrap: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? 360
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, width: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > maxW, x > 0 { y += row + lineSpacing; x = 0; row = 0 }
            x += s.width + spacing; row = max(row, s.height); width = max(width, x - spacing)
        }
        return CGSize(width: min(maxW, width), height: y + row)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > bounds.maxX, x > bounds.minX { y += row + lineSpacing; x = bounds.minX; row = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
            x += s.width + spacing; row = max(row, s.height)
        }
    }
}

/// Title + subtitle + content + bottom action.
struct StepScaffold<Content: View, Footer: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer
    @State private var visible = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 16).frame(maxHeight: 48)
            RevealTitle(text: title, size: 30)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 14.5))
                    .foregroundStyle(Theme.ink2)
                    .lineSpacing(3)
                    .padding(.top, 10)
                    .fixedSize(horizontal: false, vertical: true)
                    .entrance(2, visible: visible)
            }
            content
                .padding(.top, 28)
                .entrance(3, visible: visible)
            Spacer(minLength: 18)
            footer
                .entrance(4, visible: visible)
        }
        .modifier(AppearFlag(visible: $visible))
    }
}
