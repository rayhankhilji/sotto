import SottoKit
import SwiftUI

/// Settings (DIRECTION-v2): one page, grouped. Talk key · Model · Agents · Context · Privacy.
struct SettingsView: View {
    @Bindable var model: AppModel
    @State private var sheet: ProviderInfo?

    var body: some View {
        Column {
            FormGroup(title: "Talk key") {
                FormRow(title: "Key", detail: "Hold to talk, let go to compile. Double-tap for hands-free.") {
                    HStack(spacing: 8) {
                        Keycap(model.settings.hotkey.label)
                        Menu("Change") {
                            ForEach(Hotkey.allCases, id: \.self) { key in
                                Button(key.title) { update { $0.hotkey = key } }
                            }
                        }
                        .menuStyle(.button)
                        .fixedSize()
                        .accessibilityLabel("Change talk key, now \(model.settings.hotkey.spokenLabel)")
                    }
                }
                FormRow(title: "Open at login", last: true) {
                    toggle("Open at login", Binding(get: { model.openAtLogin }, set: { model.actions.setOpenAtLogin($0) }))
                }
            }
            FormGroup(title: "Model") {
                FormRow(title: "Compile with", detail: "Auto uses the first model available below.") {
                    Picker("Compile with", selection: compileModel) {
                        Text(model.autoResolution.map { "Auto · \($0)" } ?? "Auto").tag("auto")
                        ForEach(model.providers.filter(\.available), id: \.kind) { p in
                            ForEach(p.models, id: \.id) { m in
                                Text("\(p.label)/\(m.label ?? m.id)").tag("\(p.kind.rawValue)/\(m.id)")
                            }
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 260)
                    .disabled(model.config == nil)
                }
                let providers = model.orderedProviders
                ForEach(providers, id: \.kind) { p in
                    ProviderRow(model: model, provider: p, last: false) { sheet = p }
                }
                FormRow(title: "Speech to text", detail: "On this Mac keeps your voice on this Mac.", last: true) {
                    Picker("Speech to text", selection: speechEngine) {
                        Text("On this Mac").tag(SpeechEngine.apple)
                        Text("Groq").tag(SpeechEngine.provider(.groq))
                        Text("OpenAI").tag(SpeechEngine.provider(.openai))
                    }
                    .labelsHidden()
                    .frame(maxWidth: 200)
                }
            }
            FormGroup(title: "Agents") {
                FormRow(title: "Default agent", detail: "Used when Sotto can't tell which agent you're talking to.") {
                    Picker("Default agent", selection: Binding(
                        get: { model.config?.defaultTarget.agent ?? .claudeCode },
                        set: { model.actions.setConfig(SottoConfigPatch(defaultTarget: Target(agent: $0))) })) {
                        ForEach(CardKeys.targets, id: \.self) { Text($0.productName).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .disabled(model.config == nil)
                }
                FormRow(title: "Review before inserting", detail: "Show the prompt first. Off, it lands as soon as it's ready.") {
                    toggle("Review before inserting", Binding(get: { model.settings.reviewBeforeInserting },
                                                              set: { on in update { $0.reviewBeforeInserting = on } }))
                }
                FormRow(title: "Explain added terms", detail: "Hover a term, or use ← →, to see what it means and why it's there.", last: true) {
                    configToggle("Explain added terms", \.learn) { SottoConfigPatch(learn: $0) }
                }
            }
            FormGroup(title: "Context") {
                FormRow(title: "Agent sessions",
                        detail: "The last few turns of Claude Code and Codex sessions in this repo, so follow-ups make sense.") {
                    configToggle("Agent sessions", \.readSessions) { SottoConfigPatch(readSessions: $0) }
                }
                FormRow(title: "GitHub issues", detail: "Look up issues and pull requests you mention by number, with gh.", last: true) {
                    configToggle("GitHub issues", \.readGitHub) { SottoConfigPatch(readGitHub: $0) }
                }
            }
            FormGroup(title: "Privacy") {
                Text("Your repo, sessions and words stay on this Mac. With a hosted model, only the trimmed request for that prompt is sent. Sotto never sends telemetry and keeps keys only in your Keychain.")
                    .font(.system(size: 12))
                    .lineSpacing(5)
                    .foregroundStyle(Theme.color(Theme.C.textSecondary))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .sheet(item: $sheet) { p in
            ProviderSheet(model: model, provider: p) { sheet = nil }
        }
        .onAppear { model.actions.refreshProviders() }
    }

    private var compileModel: Binding<String> {
        Binding(get: { model.config?.compileModel ?? "auto" },
                set: { model.actions.setConfig(SottoConfigPatch(compileModel: $0)) })
    }

    private var speechEngine: Binding<SpeechEngine> {
        Binding(get: { model.settings.speechEngine }, set: { value in update { $0.speechEngine = value } })
    }

    private func update(_ change: (inout AppSettings) -> Void) {
        var s = model.settings
        change(&s)
        model.actions.updateSettings(s)
    }

    private func toggle(_ label: String, _ binding: Binding<Bool>) -> some View {
        Toggle(label, isOn: binding)
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(Theme.color(Theme.C.primary))
            .labelsHidden()
    }

    private func configToggle(_ label: String, _ key: KeyPath<SottoConfig, Bool>, patch: @escaping (Bool) -> SottoConfigPatch) -> some View {
        toggle(label, Binding(get: { model.config?[keyPath: key] ?? false }, set: { model.actions.setConfig(patch($0)) }))
            .disabled(model.config == nil)
    }
}

struct ProviderRow: View {
    let model: AppModel
    let provider: ProviderInfo
    let last: Bool
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            FormRow(title: provider.label, detail: detail, icon: icon, last: last) { status }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens settings for \(provider.label)")
    }

    private var icon: String {
        if provider.kind == .sottoCloud { return "cloud" }
        if provider.kind == .openaiCompatible, !provider.local { return "link" }
        return provider.local ? "laptopcomputer" : "key"
    }

    private var detail: String {
        let models = provider.models.count
        if provider.local {
            guard provider.available else { return "Not running on this Mac" }
            let host = Format.host(provider.baseUrl)
            return [models == 1 ? "1 model" : "\(models) models", host].compactMap { $0 }.joined(separator: " · ")
        }
        if provider.kind == .sottoCloud {
            return model.keys.contains(.sottoCloud) ? "Signed in on this Mac" : "Sign in and we run the model for you."
        }
        return model.keys.contains(provider.kind) ? "Key in your Keychain" : "Paste a key to use \(provider.label)."
    }

    @ViewBuilder private var status: some View {
        switch model.providerStatus[provider.kind] ?? defaultStatus {
        case .detected(let ms):
            StatusDot(color: Theme.C.success, text: ms.map { "Detected · \(Format.latency(ms: $0))" } ?? "Detected")
        case .tested(let ms):
            StatusDot(color: Theme.C.success, text: "Tested · \(Format.latency(ms: ms))")
        case .testing:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Testing").font(.system(size: 12)).foregroundStyle(Theme.color(Theme.C.textSecondary))
            }
        case .failed:
            StatusDot(color: Theme.C.danger, text: "Didn't answer")
        case .notSet:
            if provider.kind == .sottoCloud {
                Button("Sign in") { model.actions.signInToCloud() }.buttonStyle(SmallButtonStyle())
            } else if SecretNames.keyed.contains(provider.kind), !model.keys.contains(provider.kind) {
                Button("Add key", action: open).buttonStyle(SmallButtonStyle())
            } else {
                StatusDot(color: Theme.C.textTertiary, text: "Not set")
            }
        }
    }

    private var defaultStatus: AppModel.ProviderStatus {
        if provider.local, provider.available { return .detected(ms: nil) }
        if model.keys.contains(provider.kind) { return .detected(ms: nil) }
        return .notSet
    }
}

struct StatusDot: View {
    let color: SottoTokens.ColorPair
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(Theme.color(color)).frame(width: 7, height: 7)
            Text(text).font(.system(size: 12)).foregroundStyle(Theme.color(Theme.C.textSecondary))
        }
        .accessibilityElement(children: .combine)
    }
}

/// A provider's sheet: key, model, Test.
struct ProviderSheet: View {
    let model: AppModel
    let provider: ProviderInfo
    let close: () -> Void
    @State private var key = ""
    @State private var chosenModel: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(provider.label).font(.system(size: 17, weight: .semibold))
            if SecretNames.keyed.contains(provider.kind) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(provider.kind == .sottoCloud ? "Sotto Cloud key" : "API key").font(.system(size: 12, weight: .medium))
                    HStack {
                        SecureField(model.keys.contains(provider.kind) ? "Saved in your Keychain" : "Paste the key", text: $key)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel("\(provider.label) API key")
                        Button("Save") {
                            model.actions.saveKey(provider.kind, key.trimmingCharacters(in: .whitespacesAndNewlines))
                            key = ""
                        }
                        .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        if model.keys.contains(provider.kind) {
                            Button("Remove") { model.actions.removeKey(provider.kind) }
                        }
                    }
                    Text("Stored in your Keychain. Sent only to \(provider.label) when you compile with it.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.color(Theme.C.textSecondary))
                }
            }
            if !provider.models.isEmpty {
                Picker("Model", selection: Binding(get: { chosenModel ?? provider.models.first?.id ?? "" }, set: { chosenModel = $0 })) {
                    ForEach(provider.models, id: \.id) { m in Text(m.label ?? m.id).tag(m.id) }
                }
                .frame(maxWidth: 320)
            }
            HStack {
                Button("Test") { model.actions.testProvider(provider.kind, chosenModel ?? provider.models.first?.id) }
                if case .failed(let message) = model.providerStatus[provider.kind] {
                    Text(message).font(.system(size: 12)).foregroundStyle(Theme.color(Theme.C.danger)).lineLimit(2)
                } else if case .tested(let ms) = model.providerStatus[provider.kind] {
                    StatusDot(color: Theme.C.success, text: "Answered in \(Format.latency(ms: ms))")
                }
                Spacer()
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 460)
    }
}
