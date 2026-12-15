import SottoKit
import SwiftUI

/// Onboarding (SPEC §3): welcome → permissions → hotkey → model → a real first compile.
public struct OnboardingView: View {
    @Bindable var model: AppModel

    public static let steps = 5
    public static func size(step: Int) -> CGSize { CGSize(width: 600, height: step == 4 ? 600 : 520) }

    public init(model: AppModel) { self.model = model }

    public var body: some View {
        VStack(spacing: 0) {
            Group {
                switch model.onboardingStep {
                case 0: WelcomeStep()
                case 1: PermissionsStep(model: model)
                case 2: HotkeyStep(model: model)
                case 3: ModelStep(model: model)
                default: TryStep(model: model)
                }
            }
            .padding(EdgeInsets(top: 64, leading: 48, bottom: 0, trailing: 48))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            footer
        }
        .frame(width: Self.size(step: model.onboardingStep).width, height: Self.size(step: model.onboardingStep).height)
        .background(Theme.color(Theme.C.bg))
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Theme.color(Theme.C.line)).frame(height: 0.5)
            HStack(spacing: 8) {
                StepDots(current: model.onboardingStep, count: Self.steps)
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
                .disabled(!(model.microphone == .allowed && model.accessibility == .allowed))
        case 2:
            Button("Continue") { model.onboardingStep = 3 }
                .buttonStyle(SottoButtonStyle(.primary))
                .keyboardShortcut(.defaultAction)
        case 3:
            Button("Continue") { model.onboardingStep = 4 }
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
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SottoMark().frame(width: 56, height: 56)
            Text("Say it loosely.\nSend it precisely.")
                .font(.system(size: 30, weight: .bold))
                .tracking(-0.4)
                .lineSpacing(4)
                .foregroundStyle(Theme.color(Theme.C.text))
                .padding(.top, 40)
                .accessibilityAddTraits(.isHeader)
            Text("Hold a key and say what you want, the way you'd say it to a friend. Sotto reads your repo, works out what you mean, and writes the prompt a specialist would, for the agent you're using.")
                .font(.system(size: 14))
                .lineSpacing(7)
                .foregroundStyle(Theme.color(Theme.C.textSecondary))
                .frame(maxWidth: 460, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 20)
        }
        .padding(.top, -24) // the mark sits 40 pt from the body top
    }
}

struct PermissionsStep: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Heading(text: "Two permissions")
            Lede(text: "Sotto needs to hear you and to type where your cursor is. Nothing is recorded when you're not holding the key.")
            VStack(spacing: 0) {
                FormRow(title: "Microphone", detail: "To hear you while you hold the key.", icon: "mic") {
                    PermissionStatus(state: model.microphone, request: model.actions.requestMicrophone)
                }
                FormRow(title: "Accessibility", detail: "To put the prompt into Claude Code, Codex, Cursor or your terminal.",
                        icon: "accessibility", last: true) {
                    PermissionStatus(state: model.accessibility, request: model.actions.requestAccessibility)
                }
            }
            .frame(minHeight: 120)
            .background(Theme.color(Theme.C.surface), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .hairline(12)
            .padding(.top, 20)
            Text("Turn on Sotto in System Settings › Privacy & Security › Accessibility. This page updates on its own.")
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Heading(text: "Your key")
            Lede(text: "Hold it and talk. Let go and Sotto compiles. Try it now.")
            HStack {
                Spacer()
                Text(model.settings.hotkey.label)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Theme.color(model.onboardingHotkeyHeld ? Theme.C.onPrimary : Theme.C.text))
                    .frame(width: 96, height: 72)
                    .background(Theme.color(model.onboardingHotkeyHeld ? Theme.C.primary : Theme.C.surface),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .hairline(14, color: Theme.C.lineStrong)
                    .offset(y: model.onboardingHotkeyHeld && !reduceMotion ? 2 : 0)
                    .animation(Motion.instant, value: model.onboardingHotkeyHeld)
                    .accessibilityLabel(model.onboardingHotkeyHeld ? "\(model.settings.hotkey.title), held" : model.settings.hotkey.title)
                Spacer()
            }
            .padding(.top, 28)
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
            Picker("Hotkey", selection: Binding(get: { model.settings.hotkey }, set: { key in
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
            .padding(.top, 24)
        }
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
            Lede(text: "Any model works. You can change this any time in Models.")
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
            Lede(text: "Hold \(model.settings.hotkey.label) and describe a change to one of your projects.")
            if let t = model.onboardingTry {
                Text("“\(t.utterance)”")
                    .font(.system(size: 13))
                    .lineSpacing(6)
                    .foregroundStyle(Theme.color(Theme.C.textSecondary))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 20)
                VStack(alignment: .leading, spacing: 0) {
                    TargetChips(selected: t.agent, small: true) { _ in }
                        .disabled(true)
                        .padding(10)
                    Rectangle().fill(Theme.color(Theme.C.line)).frame(height: 0.5)
                    PromptTextView(text: t.result.prompt, terms: t.result.terms, style: SottoTokens.Typography.promptSmall, maxHeight: 206)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                    Rectangle().fill(Theme.color(Theme.C.line)).frame(height: 0.5)
                    FidelityLine(result: t.result)
                        .padding(EdgeInsets(top: 8, leading: 14, bottom: 10, trailing: 14))
                }
                .background(Theme.color(Theme.C.surface), in: RoundedRectangle(cornerRadius: Theme.R.lg, style: .continuous))
                .hairline(Theme.R.lg)
                .padding(.top, 12)
            }
        }
    }
}
