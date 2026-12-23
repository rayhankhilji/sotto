import SottoKit
import SwiftUI

/// Onboarding v5 (design/app/ONBOARDING.md, MOTION.md §5): one thing per step, each ending in evidence. A fixed
/// 840 × 560 window: the painting on the left, and on the right a 376 pt column whose bands (progress, title,
/// lede, a 248 pt stage, the footer) sit at the same y on every step. Steps slide in their direction of travel;
/// the footer never moves, only its labels change. Every step can be left: its primary reads "Skip for now"
/// until the step's proof has happened.
public struct OnboardingView: View {
    @Bindable var model: AppModel
    /// Which way the last step change went, so content slides with it.
    @State private var forward = true
    @State private var picker = ModelStepState()
    @State private var openAtLogin = true
    @State private var keyPopover = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public static let size = OnboardingLayout.size

    public init(model: AppModel) { self.model = model }

    private var step: OnboardingStep { model.onboardingStep }
    private var flow: OnboardingFlow { model.onboardingFlow }
    private var reduce: Bool { reduceMotion || model.instant }

    public var body: some View {
        ZStack(alignment: .topLeading) {
            OnboardingPainting(slot: Self.slot(step), still: model.instant)
                .offset(x: OnboardingLayout.paintingInset, y: OnboardingLayout.paintingInset)
            column
                .frame(width: OnboardingLayout.column, height: Self.size.height, alignment: .topLeading)
                .offset(x: OnboardingLayout.columnX)
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .background(Theme.panel)
        .background { shortcuts }
        .onAppear { model.actions.onboardingStepChanged(step) }
        .onChange(of: model.onboardingStep) { _, now in model.actions.onboardingStepChanged(now) }
        .onChange(of: model.providerStatus) { _, status in picker.observe(status, model: model) { go(flow.next(after: .model)) } }
    }

    /// The painting for each step (ONBOARDING.md §3): Done shows Welcome's again.
    static func slot(_ step: OnboardingStep) -> ImageCatalog.Slot {
        switch step {
        case .welcome, .done: .onboardWelcome
        case .microphone: .onboardMicrophone
        case .accessibility: .onboardAccessibility
        case .speech, .model: .onboardDictation
        case .tryIt: .onboardReady
        }
    }

    /// Moves to `next`, sliding the content its way. The direction is set first and the step on the next turn of
    /// the run loop, so the leaving step leaves with the new direction too.
    private func go(_ next: OnboardingStep) {
        guard next != step else { return }
        forward = flow.isForward(from: step, to: next)
        Task { @MainActor in
            withAnimation(Motion.step(reduce)) { model.onboardingStep = next }
        }
    }

    private func back() {
        guard step != .welcome else { return }
        go(flow.previous(before: step))
    }

    // MARK: The column

    private var column: some View {
        let welcome = step == .welcome
        return VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 48)
            progressBand.frame(height: 22, alignment: .topLeading)
            Color.clear.frame(height: 32)
            band(1) {
                Text(title)
                    .textStyle(.display)
                    .foregroundStyle(Theme.text)
                    .lineLimit(welcome ? 2 : 1)
                    .minimumScaleFactor(0.85)
                    .accessibilityAddTraits(.isHeader)
            }
            .frame(height: welcome ? 64 : 32, alignment: .topLeading)
            Color.clear.frame(height: 12)
            band(2) {
                Text(lede)
                    .textStyle(.body)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(height: 60, alignment: .topLeading)
            Color.clear.frame(height: 18)
            band(3) { stage }
                .frame(height: welcome ? OnboardingLayout.welcomeStage : OnboardingLayout.stage, alignment: .topLeading)
            Color.clear.frame(height: 32)
            footer.frame(height: Theme.Layout.control)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    /// One band's content, sliding with the step; `order` staggers the bands 24 ms apart.
    private func band<Content: View>(_ order: Int, @ViewBuilder _ content: () -> Content) -> some View {
        ZStack(alignment: .topLeading) {
            content()
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .id(step)
                .transition(.step(forward: forward, reduce: reduce, order: order))
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    /// "2 of 6 · Microphone" over a 4 pt bar filled to the step's share; Welcome shows the lockup instead.
    private var progressBand: some View {
        ZStack(alignment: .topLeading) {
            if step == .welcome {
                Lockup(xHeight: 10).transition(.opacity)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    band(0) {
                        Text(flow.progressLabel(step))
                            .font(Theme.font(.caption))
                            .foregroundStyle(Theme.textTertiary)
                            .lineLimit(1)
                    }
                    .frame(height: 14, alignment: .topLeading)
                    Capsule()
                        .fill(Theme.control)
                        .frame(height: Theme.Layout.progress)
                        .overlay(alignment: .leading) {
                            GeometryReader { geo in
                                Capsule().fill(Theme.accent)
                                    .frame(width: geo.size.width * flow.progress(step))
                                    .animation(Motion.settle(reduce), value: step)
                            }
                        }
                        .accessibilityHidden(true)
                }
                .transition(.opacity)
            }
        }
    }

    private var title: String {
        switch step {
        case .welcome: "Say it loosely.\nSend it precisely."
        case .microphone: "Let Sotto hear you"
        case .speech: "Turn speech into words"
        case .accessibility: "Let Sotto type for you"
        case .model: "Pick who writes prompts"
        case .tryIt: "Try it here"
        case .done: "You're set"
        }
    }

    private var lede: String {
        let key = model.settings.hotkey.label
        return switch step {
        case .welcome: "Hold \(key) and talk. In a coding agent, Sotto writes the prompt an expert would. Anywhere else, it types what you say."
        case .microphone: "Sotto listens only while you hold the talk key. Audio stays on this Mac and is never saved."
        case .speech: "macOS turns your voice into text on this Mac. Sotto asks once."
        case .accessibility: "To put prompts where your cursor is, macOS needs Sotto switched on in Accessibility. Sotto looks only at the app you talk to."
        case .model: "Sotto writes prompts with a language model. One on this Mac is free and private; you can change it any time."
        case .tryIt: "Hold \(key) and ask for a change to any project. Let go, and the prompt appears below. It isn't sent to any agent."
        case .done: "Hold \(key) in any app. In a coding agent you get a prompt; anywhere else, Sotto types what you say."
        }
    }

    @ViewBuilder private var stage: some View {
        switch step {
        case .welcome: WelcomeExample(still: model.instant)
        case .microphone: MicrophoneStage(model: model)
        case .speech: SpeechStage(model: model)
        case .accessibility: AccessibilityStage(model: model)
        case .model: ModelStage(model: model, state: picker)
        case .tryIt: TryStage(model: model)
        case .done: DoneStage(model: model, openAtLogin: $openAtLogin) { go(.accessibility) }
        }
    }

    // MARK: The footer

    private var footer: some View {
        let spec = footerSpec
        return HStack(spacing: Theme.Space.pt8) {
            footerLeft(spec.left)
            Spacer(minLength: Theme.Space.pt8)
            if let secondary = spec.secondary {
                Button(secondary.title, action: secondary.run)
                    .buttonStyle(SottoButtonStyle(.secondary))
                    .fixedSize()
                    .transition(.blurIn(reduce))
            }
            Button(action: spec.primary.run) {
                HStack(spacing: Theme.Space.pt6) {
                    if spec.primary.busy { ProgressView().controlSize(.mini) }
                    ZStack {
                        Text(spec.primary.title).id(spec.primary.title).transition(.swap(reduce))
                    }
                }
            }
            .buttonStyle(SottoButtonStyle(.primary))
            .fixedSize()
            .disabled(!spec.primary.enabled)
            .modifier(ReturnKey(on: spec.primary.takesReturn))
        }
        .animation(Motion.settle(reduce), value: spec.primary.title)
        .animation(Motion.settle(reduce), value: spec.secondary?.title)
    }

    @ViewBuilder private func footerLeft(_ left: FooterSpec.Left) -> some View {
        switch left {
        case .note(let text):
            Text(text).textStyle(.meta).foregroundStyle(Theme.textTertiary).lineLimit(1)
        case .back:
            backButton
        case .backAndKey:
            HStack(spacing: Theme.Space.pt16) {
                backButton
                Button("Use a different key") { keyPopover = true }
                    .buttonStyle(.plain)
                    .font(Theme.font(.label, weight: .medium))
                    .foregroundStyle(Theme.text)
                    .fixedSize()
                    .popover(isPresented: $keyPopover, arrowEdge: .top) { TalkKeyPicker(model: model) }
            }
        case .menuBar:
            HStack(spacing: Theme.Space.pt8) {
                SottoMark(color: Theme.textSecondary, small: true).frame(width: 16, height: 16)
                Text("Sotto lives in the menu bar.").textStyle(.meta).foregroundStyle(Theme.textSecondary).lineLimit(1)
            }
        }
    }

    private var backButton: some View {
        Button("Back", action: back)
            .buttonStyle(.plain)
            .font(Theme.font(.label, weight: .medium))
            .foregroundStyle(Theme.text)
            .fixedSize()
            .transition(.blurIn(reduce))
    }

    /// Escape and ⌘[ go back from step 2 on (ONBOARDING.md §5).
    private var shortcuts: some View {
        ZStack {
            Button("Back", action: back).keyboardShortcut(.cancelAction)
            Button("Back", action: back).keyboardShortcut("[", modifiers: .command)
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
        .disabled(step == .welcome)
    }

    private var footerSpec: FooterSpec {
        let next = { go(flow.next(after: step)) }
        let skip = FooterSpec.Action(title: "Skip for now", run: next)
        let proceed = FooterSpec.Action(title: "Continue", run: next)
        switch step {
        case .welcome:
            return FooterSpec(left: .note("About two minutes"), primary: .init(title: "Get started", run: next))
        case .microphone:
            switch model.microphone {
            case .allowed: return FooterSpec(primary: proceed)
            case .notRequested:
                return FooterSpec(primary: .init(title: "Allow microphone", enabled: !model.microphoneAsking,
                                                 run: model.actions.requestMicrophone))
            case .waiting:
                return FooterSpec(secondary: .init(title: "Open Microphone settings") { model.actions.openPermissionSettings(.microphone) },
                                  primary: skip)
            }
        case .speech:
            switch model.speech {
            case .allowed: return FooterSpec(primary: proceed)
            case .notRequested:
                return FooterSpec(primary: .init(title: "Allow speech recognition", enabled: !model.speechAsking,
                                                 run: model.actions.requestSpeech))
            case .waiting:
                return FooterSpec(secondary: .init(title: "Open Speech settings") { model.actions.openPermissionSettings(.speech) },
                                  primary: skip)
            }
        case .accessibility:
            switch model.accessibility {
            case .allowed: return FooterSpec(primary: proceed)
            case .notRequested:
                return FooterSpec(primary: .init(title: "Open Accessibility", run: model.actions.requestAccessibility))
            case .waiting:
                if model.accessibilityStuck { return FooterSpec(primary: skip) }
                return FooterSpec(secondary: .init(title: "Open Accessibility", run: model.actions.requestAccessibility), primary: skip)
            }
        case .model:
            if picker.answered != nil { return FooterSpec(primary: proceed) }
            if picker.testing != nil {
                return FooterSpec(primary: .init(title: "Testing", enabled: false, busy: true, run: {}))
            }
            let test = FooterSpec.Action(title: picker.failure == nil ? "Test and continue" : "Test again",
                                         enabled: picker.canTest(model), run: { picker.test(model) })
            return FooterSpec(secondary: picker.failure == nil ? nil : skip, primary: test)
        case .tryIt:
            // Return belongs to the card's Insert while a prompt waits in the field.
            let waiting = model.onboardingTry != nil && !model.onboardingInserted
            return FooterSpec(left: .backAndKey,
                              primary: .init(title: model.onboardingInserted ? "Continue" : "Skip for now", takesReturn: !waiting, run: next))
        case .done:
            return FooterSpec(left: .menuBar, primary: .init(title: "Open Sotto") {
                if openAtLogin != model.openAtLogin { model.actions.setOpenAtLogin(openAtLogin) }
                model.actions.finishOnboarding()
            })
        }
    }
}

/// What the footer shows for a step: Back or a note on the left, then an optional secondary and the primary,
/// which always sits at the column's right edge.
struct FooterSpec {
    enum Left { case back, note(String), backAndKey, menuBar }

    struct Action {
        var title: String
        var enabled = true
        var busy = false
        var takesReturn = true
        var run: () -> Void
    }

    var left: Left = .back
    var secondary: Action?
    var primary: Action
}

/// Return triggers the primary, unless something in the stage needs Return (the Try it card's Insert).
struct ReturnKey: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        if on { content.keyboardShortcut(.defaultAction) } else { content }
    }
}

/// The talk key, from the Try it step's "Use a different key" (ONBOARDING.md §3.6): four rows, each a radio and
/// its keycap.
struct TalkKeyPicker: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Hotkey.allCases, id: \.self) { key in
                let selected = model.settings.hotkey == key
                Button {
                    var s = model.settings
                    s.hotkey = key
                    model.actions.updateSettings(s)
                } label: {
                    HStack(spacing: Theme.Space.pt12) {
                        Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(selected ? Theme.accent : Theme.textTertiary)
                        Text(key.title).textStyle(.body).foregroundStyle(Theme.text)
                        Spacer(minLength: Theme.Space.pt8)
                        Keycap(key.label)
                    }
                    .frame(height: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.horizontal, Theme.Space.pt16)
        .padding(.vertical, Theme.Space.pt8)
        .frame(width: 240)
    }
}
