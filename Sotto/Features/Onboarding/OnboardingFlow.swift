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
                    .transition(.opacity.combined(with: .scale(scale: 1.02)))
            } else {
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        header.frame(height: 40).padding(.top, 34)
                        ZStack(alignment: .topLeading) {
                            stepView(step)
                                .id(step)
                                .transition(.page(forward: forward))
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                    .padding(.horizontal, 48)
                    .padding(.bottom, 34)
                    .frame(width: 470)

                    Stage(step: step)
                        .padding(10)
                }
                .transition(.opacity)
            }
        }
        .background(Theme.canvas)
        .animation(Motion.pick(Motion.glide), value: step)
        .onAppear { app.permissions.startPolling() }
        .onDisappear { app.permissions.stopPolling() }
    }

    private var visibleSteps: [OnboardingStep] {
        OnboardingStep.allCases.filter { $0.showsProgress && !shouldSkip($0) }
    }

    private var header: some View {
        HStack(spacing: 14) {
            if step != .done {
                IconButton(symbol: "chevron.left", help: "Back", size: 28) { go(-1) }
            }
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
            Wallpaper().ignoresSafeArea()
            VStack(spacing: 0) {
                HStack(spacing: 9) {
                    SottoMark(size: 30)
                    Wordmark(size: 28, color: Brand.paper)
                }
                .entrance(0, visible: shown)
                Spacer()
                VStack(spacing: -16) {
                    Text("Speak.")
                    Text("It's written.").italic()
                }
                .font(Typo.serif(84))
                .foregroundStyle(Brand.paper)
                .entrance(1, visible: shown)
                Text("Hold a key, talk naturally, and Sotto types it, cleaned up and in your style, in any app on your Mac.")
                    .font(.system(size: 15.5))
                    .foregroundStyle(Brand.paper.opacity(0.68))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
                    .padding(.top, 18)
                    .entrance(2, visible: shown)
                Button("Get started", action: next)
                    .buttonStyle(.sotto(.iris, size: .large))
                    .keyboardShortcut(.defaultAction)
                    .padding(.top, 30)
                    .entrance(3, visible: shown)
                Text("No account needed")
                    .font(Typo.caption).foregroundStyle(Brand.paper.opacity(0.4))
                    .padding(.top, 12)
                    .entrance(4, visible: shown)
                Spacer()
                Spacer()
            }
            .padding(.top, 38)
            // The real bar, performing on the "desktop".
            SottoBarView(model: demo.bar)
                .frame(height: 140)
                .allowsHitTesting(false)
                .entrance(5, visible: shown)
        }
        .onAppear {
            demo.script = .dictate(heard: "", written: "")
            demo.start()
            DispatchQueue.main.async { shown = true }
        }
        .onDisappear { demo.stop() }
    }
}

// MARK: - Stage

/// Right-hand panel: a live product demo tuned to the current step.
private struct Stage: View {
    let step: OnboardingStep
    @Environment(AppState.self) private var app
    @State private var demo = DemoDriver(.dictate(heard: "", written: ""))

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            ProductDemo(driver: demo, showKey: step == .shortcut || step == .practice)
            chip
                .padding(18)
                .id("chip-\(step)-\(app.prefs.engineMode.rawValue)")
                .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .bottomLeading)).combined(with: .softBlur))
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onAppear(perform: configure)
        .onChange(of: step) { configure() }
        .onChange(of: app.prefs.userName) { configure() }
        .onChange(of: app.prefs.shortcuts) { configure() }
        .animation(Motion.pick(Motion.morph), value: app.prefs.engineMode)
    }

    private func configure() {
        demo.setKeys(talk: app.prefs.shortcuts.glyphs(.pushToTalk), command: app.prefs.shortcuts.glyphs(.commandMode))
        let name = app.prefs.firstName.isEmpty ? "Alex" : app.prefs.firstName
        let script: DemoDriver.Script
        switch step {
        case .uses, .done:
            script = .command(before: "hey can u send me the copy by friday thx",
                              after: "Hi! Could you send me the final copy by Friday? Thank you!")
        case .permissions:
            script = .handsFree(written: "On it. Sending the launch copy in five minutes.")
        case .download:
            script = .hoverTools
        default:
            script = .dictate(heard: "", written: "Got it, I'm \(name). Sending the final launch copy in five minutes.")
        }
        if demo.script != script { demo.script = script; demo.start() }
        demo.bar.micNotice = step == .permissions && app.permissions.microphone == .authorized ? "Using your microphone" : nil
    }

    @ViewBuilder private var chip: some View {
        switch step {
        case .engine, .model:
            StageChip(symbol: app.prefs.engineMode == .local ? "laptopcomputer" : (app.prefs.engineMode == .byok ? "key.fill" : "cloud.fill"),
                      title: app.prefs.engineMode.title,
                      detail: app.prefs.engineMode == .local ? "Private · offline" : "Groq · Whisper v3 Turbo")
        case .uses:
            StageChip(symbol: "wand.and.sparkles", title: "Command mode", detail: "Select, hold, say what to change")
        case .shortcut:
            StageChip(symbol: "keyboard", title: "Hold \(app.prefs.talkKeyName)", detail: "Double-tap for hands-free")
        case .download:
            StageChip(symbol: "arrow.down.circle.fill", title: "\(Int((app.isModelReady ? 1 : app.downloader.progress) * 100))%",
                      detail: app.activeTier?.name ?? "Model")
        default:
            EmptyView()
        }
    }
}

private struct StageChip: View {
    let symbol: String
    let title: String
    let detail: String
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Brand.ink)
                .frame(width: 30, height: 30)
                .background(Brand.iris, in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Brand.paper)
                    .contentTransition(.numericText())
                Text(detail).font(.system(size: 11)).foregroundStyle(Brand.paper.opacity(0.6))
            }
        }
        .padding(.leading, 6).padding(.trailing, 14).frame(height: 44)
        .background(.ultraThinMaterial.opacity(0.5), in: Capsule())
        .background(Brand.ink.opacity(0.55), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.14)))
        .environment(\.colorScheme, .dark)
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
                    .fill(i <= current ? Theme.ink : Theme.lineStrong)
                    .frame(width: i == current ? 26 : 12, height: 4)
            }
        }
        .animation(Motion.pick(Motion.morph), value: current)
    }
}

/// Serif title that reveals word by word with a soft focus-pull.
struct RevealTitle: View {
    let text: String
    var size: CGFloat = 40
    @State private var shown = false

    var body: some View {
        let words = text.split(separator: " ").map(String.init)
        FlowWrap(spacing: size * 0.2, lineSpacing: -size * 0.12) {
            ForEach(Array(words.enumerated()), id: \.offset) { i, w in
                Text(w)
                    .font(Typo.serif(size))
                    .foregroundStyle(Theme.ink)
                    .opacity(shown || Motion.snapshotting ? 1 : 0)
                    .offset(y: shown || Motion.snapshotting ? 0 : size * 0.3)
                    .blur(radius: shown || Motion.snapshotting ? 0 : 5)
                    .animation(Motion.pick(Motion.glide).delay(0.035 * Double(i)), value: shown)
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
            Spacer(minLength: 16).frame(maxHeight: 44)
            RevealTitle(text: title, size: 42)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 14.5))
                    .foregroundStyle(Theme.ink2)
                    .lineSpacing(2.5)
                    .padding(.top, 12)
                    .fixedSize(horizontal: false, vertical: true)
                    .entrance(2, visible: visible)
            }
            content
                .padding(.top, 26)
                .entrance(3, visible: visible)
            Spacer(minLength: 18)
            footer
                .entrance(4, visible: visible)
        }
        .modifier(AppearFlag(visible: $visible))
    }
}
