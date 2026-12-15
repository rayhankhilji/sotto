import SottoKit
import SwiftUI

/// Onboarding (DIRECTION-v2): four steps (the idea, permissions, the talk key, a model), then "Try one":
/// a real compile shown in the window.
public struct OnboardingView: View {
    @Bindable var model: AppModel

    public static let steps = 4
    public static let size = CGSize(width: 720, height: 600)

    public init(model: AppModel) { self.model = model }

    public var body: some View {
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
            .padding(EdgeInsets(top: 52, leading: 48, bottom: 0, trailing: 48))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            footer
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Theme.color(Theme.C.bg))
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Theme.color(Theme.C.line)).frame(height: 0.5)
            HStack(spacing: 8) {
                if model.onboardingStep < Self.steps {
                    StepDots(current: model.onboardingStep, count: Self.steps)
                }
                Spacer()
                buttons
            }
            .padding(.horizontal, 24)
            .frame(height: 64)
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
            Button("Continue") { model.onboardingStep = 2 }
                .buttonStyle(SottoButtonStyle(.primary))
                .keyboardShortcut(.defaultAction)
                .disabled(!(model.microphone == .allowed && model.accessibility == .allowed && model.speech == .allowed))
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
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { i in
                Capsule()
                    .fill(Theme.color(i == current ? Theme.C.text : i < current ? Theme.C.textTertiary : Theme.C.lineStrong))
                    .frame(width: i == current ? 18 : 6, height: 6)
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
            .font(.system(size: 22, weight: .bold))
            .tracking(-0.4)
            .foregroundStyle(Theme.color(Theme.C.text))
            .accessibilityAddTraits(.isHeader)
    }
}

private struct Lede: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 13))
            .lineSpacing(6)
            .foregroundStyle(Theme.color(Theme.C.textSecondary))
            .frame(maxWidth: 460, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 8)
    }
}

struct WelcomeStep: View {
    let demo: DesignExample?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Say it loosely.\nSend it precisely.")
                .font(Theme.display(size: 30, weight: .semibold))
                .tracking(-0.5)
                .lineSpacing(2)
                .foregroundStyle(Theme.color(Theme.C.text))
                .accessibilityAddTraits(.isHeader)
            Text("Hold a key and ramble. Sotto reads your repo, works out what you mean, and writes the prompt a specialist would, for the agent you use.")
                .font(.system(size: 13))
                .lineSpacing(6)
                .foregroundStyle(Theme.color(Theme.C.textSecondary))
                .frame(maxWidth: 480, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
            if let demo, let result = demo.compiled(for: demo.agent) {
                InstrumentDemo(utterance: demo.utterance, agent: demo.agent, repo: demo.repo?.name, context: demo.repoLine,
                               result: result, stages: demo.compileStages)
                    .scaleEffect(0.86, anchor: .bottom)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 8)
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
            VStack(spacing: 0) {
                FormRow(title: "Microphone", detail: "To hear you while you hold the key.", icon: "mic") {
                    PermissionStatus(state: model.microphone, request: model.actions.requestMicrophone)
                }
                FormRow(title: "Speech recognition", detail: "To turn what you say into words, on this Mac.", icon: "waveform") {
                    PermissionStatus(state: model.speech, request: model.actions.requestSpeech)
                }
                FormRow(title: "Accessibility", detail: "To put the prompt into Claude Code, Codex, Cursor or your terminal.",
                        icon: "accessibility", last: true) {
                    PermissionStatus(state: model.accessibility, request: model.actions.requestAccessibility)
                }
            }
            .background(Theme.color(Theme.C.surface), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .hairline(12)
            .padding(.top, 20)
            Text("Turn on Sotto in System Settings › Privacy & Security › Accessibility. This list ticks on its own.")
                .font(.system(size: 12))
                .lineSpacing(5)
                .foregroundStyle(Theme.color(Theme.C.textSecondary))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
        }
    }
}

struct PermissionStatus: View {
    let state: AppModel.Permission
    let request: () -> Void

    var body: some View {
        switch state {
        case .allowed:
            StatusDot(color: Theme.C.success, text: "Allowed")
        case .waiting:
            HStack(spacing: 6) {
                Circle().strokeBorder(Theme.color(Theme.C.textTertiary), lineWidth: 1).frame(width: 8, height: 8)
                Text("Waiting for System Settings").font(.system(size: 12)).foregroundStyle(Theme.color(Theme.C.textSecondary))
            }
            .accessibilityElement(children: .combine)
        case .notRequested:
            Button("Allow", action: request).buttonStyle(SmallButtonStyle())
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
                    Instrument(model: pill)
                        .environment(\.colorScheme, .dark)
                        .transition(.asymmetric(insertion: .scale(scale: 0.72, anchor: .bottom).combined(with: .offset(y: 14)).combined(with: .opacity),
                                                removal: .scale(scale: 0.9, anchor: .bottom).combined(with: .opacity).animation(Motion.exit)))
                } else {
                    Keycap(model.settings.hotkey.label).scaleEffect(1.6)
                }
            }
            .frame(height: 120)
            .animation(Motion.pop(reduceMotion), value: model.onboardingHotkeyHeld)
            .accessibilityLabel(model.onboardingHotkeyHeld ? "\(model.settings.hotkey.title), held" : model.settings.hotkey.title)
            Group {
                if let held = model.onboardingLastHold {
                    Label(String(format: "Got it. Released after %.1f s.", held), systemImage: "checkmark")
                        .foregroundStyle(Theme.color(Theme.C.success))
                } else {
                    Text(" ")
                }
            }
            .font(.system(size: 13))
            .frame(maxWidth: .infinity)
            .padding(.top, 14)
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
            .frame(maxWidth: 420)
            .frame(maxWidth: .infinity)
            .padding(.top, 20)
        }
        .onAppear { pill.phase = .listening(.init(mode: .hold, partial: "", answering: nil)) }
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
                        .padding(.top, 10)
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
        case .tested(let ms): StatusDot(color: Theme.C.success, text: "Answered in \(Format.latency(ms: ms))").padding(.top, 6)
        case .failed(let message): Text(message).font(.system(size: 12)).foregroundStyle(Theme.color(Theme.C.danger)).padding(.top, 6)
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
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(Theme.color(selected ? Theme.C.text : Theme.C.textTertiary))
                Text(title).font(.system(size: 13, weight: .medium))
                if let tag {
                    Text(tag)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.color(Theme.C.success))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Theme.color(Theme.C.successTint), in: Capsule())
                }
                Spacer()
            }
            Text(detail)
                .font(.system(size: 12))
                .foregroundStyle(Theme.color(Theme.C.textSecondary))
                .padding(.leading, 24)
            extra().padding(.leading, 24)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Theme.color(Theme.C.surface), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Theme.color(selected ? Theme.C.text : Theme.C.line), lineWidth: selected ? 1.5 : 0.5)
        }
        .contentShape(Rectangle())
        .onTapGesture { select(c) }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .accessibilityLabel(title)
    }
}

struct TryStep: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Heading(text: "Try one")
            Lede(text: "Hold \(model.settings.hotkey.label) and describe a change to one of your projects. The prompt shows here instead of being typed.")
            if let t = model.onboardingTry {
                Text(t.utterance)
                    .font(Theme.display(size: 15))
                    .foregroundStyle(Theme.color(Theme.C.textSpoken))
                    .lineLimit(2)
                    .padding(.top, 16)
                PromptSheet(text: t.result.prompt, terms: t.result.terms, target: t.agent, context: nil, landing: true, onRetarget: nil) {
                    HStack {
                        FidelityMark(terms: t.result.terms.count, specifics: t.result.intent.specifics.count, clean: t.result.fidelity.isClean)
                        Spacer()
                    }
                }
                .background { InstrumentSurface(radius: 20) }
                .environment(\.colorScheme, .dark)
                .scaleEffect(0.98, anchor: .top)
                .padding(.top, 12)
                .transition(.scale(scale: 0.9, anchor: .top).combined(with: .opacity))
            }
        }
        .animation(SottoTokens.Spring.morph, value: model.onboardingTry)
    }
}
