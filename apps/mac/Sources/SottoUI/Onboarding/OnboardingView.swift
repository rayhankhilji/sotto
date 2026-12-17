import SottoKit
import SwiftUI

/// Onboarding (DIRECTION-v2, v4 §6): four steps (the idea, permissions, the talk key, a model), then "Try
/// one": a real compile shown in the window. Each step's photograph fills the left half, inset like the content
/// panel; its text sits beside it on flat `base`, never over the image.
public struct OnboardingView: View {
    @Bindable var model: AppModel

    public static let steps = 4
    public static let size = CGSize(width: Tokens.Layout.onboardingWidth, height: Tokens.Layout.onboardingHeight)
    /// The five photographs, one per step in order.
    static let slots: [ImageCatalog.Slot] = [.onboardWelcome, .onboardMicrophone, .onboardAccessibility, .onboardDictation, .onboardReady]

    public init(model: AppModel) { self.model = model }

    public var body: some View {
        HStack(spacing: 0) {
            // Each step's painting develops from a dither; on the talk-key step it grains up while the mic hears you.
            ImageSlot(Self.slots[min(max(model.onboardingStep, 0), Self.slots.count - 1)], radius: Theme.Radius.lg,
                      inputs: .init(listening: model.onboardingStep == 2 && model.onboardingHotkeyHeld ? model.onboardingLevel : nil),
                      micTest: model.onboardingStep == 2)
                .padding(Theme.Layout.panelInset)
                .frame(width: Self.size.width / 2)
                .id(model.onboardingStep)
                .transition(.opacity)
            VStack(spacing: 0) {
                Group {
                    switch model.onboardingStep {
                    case 0: WelcomeStep(demo: model.demo)
                    case 1: PermissionsStep(model: model)
                    case 2: HotkeyStep(model: model)
                    case 3: ModelStep(model: model)
                    default: TryStep(model: model)
                    }
                }
                .padding(.top, Theme.Space.pt48)
                .padding(.horizontal, Theme.Space.pt40)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                footer
            }
        }
        .animation(Motion.settle(false), value: model.onboardingStep)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Theme.base)
    }

    private var footer: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.Space.pt8) {
                if model.onboardingStep < Self.steps {
                    StepDots(current: model.onboardingStep, count: Self.steps)
                }
                Spacer()
                buttons
            }
            .padding(.horizontal, Theme.Space.pt24)
            .frame(height: Theme.Space.pt48 + Theme.Space.pt16)
            .divider(.top)
        }
    }

    @ViewBuilder private var buttons: some View {
        switch model.onboardingStep {
        case 0:
            Button("Get started") { model.onboardingStep = 1 }
                .buttonStyle(SottoButtonStyle(.primary))
                .keyboardShortcut(.defaultAction)
        case 1:
            Button("Open System Settings") { model.actions.openSystemSettings() }
                .buttonStyle(SottoButtonStyle(.secondary))
            // Never a dead end: without every permission it reads "Skip for now", and Home shows what's missing.
            let ready = model.microphone == .allowed && model.accessibility == .allowed && model.speech == .allowed
            Button(ready ? "Continue" : "Skip for now") { model.onboardingStep = 2 }
                .buttonStyle(SottoButtonStyle(ready ? .primary : .secondary))
                .keyboardShortcut(.defaultAction)
        case 2:
            Button("Continue") { model.onboardingStep = 3 }
                .buttonStyle(SottoButtonStyle(.primary))
                .keyboardShortcut(.defaultAction)
        case 3:
            Button("Try one") { model.onboardingStep = 4 }
                .buttonStyle(SottoButtonStyle(.primary))
                .keyboardShortcut(.defaultAction)
        default:
            if model.onboardingTry != nil {
                Button("Try another") { model.onboardingTry = nil }
                    .buttonStyle(SottoButtonStyle(.secondary))
            }
            Button("Done") { model.actions.finishOnboarding() }
                .buttonStyle(SottoButtonStyle(.primary))
                .keyboardShortcut(.defaultAction)
        }
    }
}

struct StepDots: View {
    let current: Int
    let count: Int

    var body: some View {
        HStack(spacing: Theme.Space.pt6) {
            ForEach(0..<count, id: \.self) { i in
                Capsule()
                    .fill(i == current ? Theme.text : i < current ? Theme.textTertiary : Theme.selected)
                    .frame(width: i == current ? Theme.Space.pt16 : Theme.Space.pt6, height: Theme.Space.pt6)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Step \(current + 1) of \(count)")
    }
}

private struct Heading: View {
    let text: String
    var body: some View {
        Text(text)
            .textStyle(.headline)
            .foregroundStyle(Theme.text)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct Lede: View {
    let text: String
    var body: some View {
        Text(text)
            .textStyle(.body)
            .foregroundStyle(Theme.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, Theme.Space.pt8)
    }
}

struct WelcomeStep: View {
    let demo: DesignExample?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Lockup()
                .padding(.bottom, Theme.Space.pt24)
            Heading(text: "Say it loosely.\nSend it precisely.")
            Lede(text: "Hold a key and ramble. Sotto reads your repo, works out what you mean, and writes the prompt a specialist would, for the agent you use.")
            if let demo, let result = demo.compiled(for: demo.agent) {
                OverlayDemo(utterance: demo.utterance, agent: demo.agent, result: result, stages: demo.compileStages)
                    .scaleEffect(0.86, anchor: .bottom)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, Theme.Space.pt8)
            }
        }
    }
}

struct PermissionsStep: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Heading(text: "Three permissions")
            Lede(text: "Sotto hears you only while you hold the key, turns speech into words on this Mac, and types where your cursor is.")
            PermissionRows(model: model)
                .padding(.top, Theme.Space.pt20)
            Text("Turn on Sotto in System Settings › Privacy & Security › Accessibility. This list ticks on its own.")
                .textStyle(.meta)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, Theme.Space.pt12)
            if model.accessibility == .waiting {
                // A switch that is on but never ticks is an entry for an earlier build: macOS ties the grant to
                // the app's signature, and every local build has a new one.
                HStack(spacing: Theme.Space.pt8) {
                    Text("Already on and still waiting?")
                        .textStyle(.meta)
                        .foregroundStyle(Theme.textSecondary)
                    Button("Reset and ask again") { model.actions.resetAccessibility() }
                        .buttonStyle(SottoButtonStyle(.tertiary))
                }
                .padding(.top, Theme.Space.pt8)
            }
        }
    }
}

struct PermissionStatus: View {
    let state: AppModel.Permission
    let request: () -> Void

    var body: some View {
        switch state {
        case .allowed:
            StatusDot(color: Theme.success, text: "Allowed")
        case .waiting:
            HStack(spacing: Theme.Space.pt6) {
                Circle().strokeBorder(Theme.textTertiary, lineWidth: 1).frame(width: Theme.Space.pt8, height: Theme.Space.pt8)
                Text("Waiting for System Settings").font(Theme.font(.label)).foregroundStyle(Theme.textSecondary)
            }
            .accessibilityElement(children: .combine)
        case .notRequested:
            Button("Allow", action: request).buttonStyle(PillButtonStyle())
        }
    }
}

struct HotkeyStep: View {
    @Bindable var model: AppModel
    @State private var pill = OverlayModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Heading(text: "Your talk key")
            Lede(text: "Hold it and talk; let go and Sotto compiles. Press it now.")
            ZStack(alignment: .bottom) {
                Color.clear
                if model.onboardingHotkeyHeld {
                    Overlay(model: pill)
                        .environment(\.colorScheme, .dark)
                        .transition(.blurIn(reduceMotion))
                } else {
                    Keycap(model.settings.hotkey.label).scaleEffect(1.6)
                }
            }
            .frame(height: 150)
            .animation(Motion.appear(reduceMotion), value: model.onboardingHotkeyHeld)
            .accessibilityLabel(model.onboardingHotkeyHeld ? "\(model.settings.hotkey.title), held" : model.settings.hotkey.title)
            Group {
                if let held = model.onboardingLastHold {
                    Label(String(format: "Got it. Released after %.1f s.", held), systemImage: "checkmark")
                        .foregroundStyle(Theme.success)
                } else {
                    Text(" ")
                }
            }
            .font(Theme.font(.label))
            .frame(maxWidth: .infinity)
            .padding(.top, Theme.Space.pt12)
            Picker("Talk key", selection: Binding(get: { model.settings.hotkey }, set: { key in
                var s = model.settings
                s.hotkey = key
                model.onboardingLastHold = nil
                model.actions.updateSettings(s)
            })) {
                ForEach(Hotkey.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: .infinity)
            .padding(.top, Theme.Space.pt20)
        }
        .onAppear { pill.phase = .listening(.init(mode: .hold, partial: "", answering: nil)) }
        .onChange(of: model.onboardingLevel) { _, level in pill.push(level: level) }
    }
}

struct ModelStep: View {
    @Bindable var model: AppModel
    @State private var choice: Choice?
    @State private var keyProvider: ProviderKind = .openrouter
    @State private var key = ""

    enum Choice: Hashable { case local, key, cloud }

    private static let keyProviders: [ProviderKind] = [.openrouter, .anthropic, .openai, .groq, .gemini]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Heading(text: "Pick a model")
            Lede(text: "Any model works. A model on this Mac is free and private. Change it any time in Settings.")
            VStack(spacing: 8) {
                if let local = model.onboardingLocal {
                    card(.local, title: "\(local.label) on this Mac",
                         detail: local.models.first.map { "\($0.id) is installed. Free, private, works offline." } ?? "Running on this Mac. Free, private, works offline.",
                         tag: "Found")
                }
                card(.key, title: "Paste an API key", detail: "OpenRouter, Anthropic, OpenAI, Groq or Gemini. Stored in your Keychain.") {
                    if choice == .key {
                        HStack {
                            Picker("Provider", selection: $keyProvider) {
                                ForEach(Self.keyProviders, id: \.self) { Text($0.displayName).tag($0) }
                            }
                            .labelsHidden()
                            .fixedSize()
                            SecureField("Paste the key", text: $key)
                                .textFieldStyle(.roundedBorder)
                                .accessibilityLabel("\(keyProvider.displayName) API key")
                            Button("Test") {
                                model.actions.saveKey(keyProvider, key.trimmingCharacters(in: .whitespacesAndNewlines))
                                model.actions.testProvider(keyProvider, nil)
                                prefer(keyProvider)
                            }
                            .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                        .padding(.top, Theme.Space.pt12)
                        keyStatus
                    }
                }
                card(.cloud, title: "Sotto Cloud", detail: "Sign in and we run the model for you. Free to start.")
            }
            .padding(.top, 20)
        }
        .onAppear { if choice == nil { select(model.onboardingLocal != nil ? .local : .cloud) } }
    }

    @ViewBuilder private var keyStatus: some View {
        switch model.providerStatus[keyProvider] {
        case .tested(let ms): StatusDot(color: Theme.success, text: "Answered in \(Format.latency(ms: ms))").padding(.top, 6)
        case .failed(let message): Text(message).font(Theme.font(.meta)).foregroundStyle(Theme.danger).padding(.top, 6)
        case .testing: ProgressView().controlSize(.small).padding(.top, 6)
        default: EmptyView()
        }
    }

    private func select(_ c: Choice) {
        choice = c
        switch c {
        case .local: if let kind = model.onboardingLocal?.kind { prefer(kind) }
        case .cloud: if !model.keys.contains(.sottoCloud) { model.actions.signInToCloud() }; prefer(.sottoCloud)
        case .key: break
        }
    }

    private func prefer(_ kind: ProviderKind) {
        let rest = (model.config?.providerOrder ?? []).filter { $0 != kind }
        model.actions.setConfig(SottoConfigPatch(compileModel: "auto", providerOrder: [kind] + rest))
    }

    private func card<Extra: View>(_ c: Choice, title: String, detail: String, tag: String? = nil,
                                   @ViewBuilder extra: () -> Extra = { EmptyView() }) -> some View {
        let selected = choice == c
        return VStack(alignment: .leading, spacing: Theme.Space.pt2) {
            HStack(spacing: Theme.Space.pt8) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? Theme.text : Theme.textTertiary)
                Text(title).font(Theme.font(.label, weight: .medium))
                if let tag {
                    Text(tag)
                        .font(Theme.font(.caption))
                        .foregroundStyle(Theme.success)
                        .padding(.horizontal, Theme.Space.pt6)
                        .padding(.vertical, Theme.Space.pt2)
                        .background(Theme.successTint, in: Capsule())
                }
                Spacer()
            }
            Text(detail)
                .textStyle(.meta)
                .foregroundStyle(Theme.textSecondary)
                .padding(.leading, Theme.Space.pt24)
            extra().padding(.leading, Theme.Space.pt24)
        }
        .padding(Theme.Layout.cardPaddingSmall)
        .background(selected ? Theme.selected : Theme.raised, in: Theme.shape(Theme.Radius.md))
        .hairline(Theme.Radius.md, color: selected ? Theme.lineRaised : Theme.line)
        .contentShape(Rectangle())
        .onTapGesture { select(c) }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .accessibilityLabel(title)
    }
}

struct TryStep: View {
    let model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Heading(text: "Try one")
            Lede(text: "Hold \(model.settings.hotkey.label) and describe a change to one of your projects. The prompt shows here instead of being typed.")
            if let t = model.onboardingTry {
                // The card's body as the overlay draws it: what you said, then the prompt for \(t.agent).
                VStack(alignment: .leading, spacing: 16) {
                    TranscriptBox(text: t.utterance)
                    FadingScroll(maxHeight: 260) {
                        PromptText(text: t.result.prompt, terms: t.result.terms, animate: true)
                    }
                }
                .padding(Theme.Space.pt20)
                .background(Ink.surface, in: Theme.shape(OverlayGeometry.card))
                .overlay(Theme.shape(OverlayGeometry.card).strokeBorder(Ink.stroke, lineWidth: 1))
                .environment(\.colorScheme, .dark)
                .padding(.top, 16)
                .transition(.blurIn(reduceMotion))
            }
        }
        .animation(Motion.morph(reduceMotion), value: model.onboardingTry)
    }
}
