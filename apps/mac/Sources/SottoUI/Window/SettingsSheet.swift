import SottoKit
import SwiftUI

/// Settings as a sheet over the window (DIRECTION-v3 §8, v4 §4): sections on the left, grouped rows on the
/// right, on `panel` with radius `lg` and the hairline. No shadow: the scrim separates it.
struct SettingsSheet: View {
    @Bindable var model: AppModel
    @State private var provider: ProviderInfo?
    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var pane: AppModel.SettingsPane { model.settingsPane ?? .general }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: Theme.Space.pt2) {
                ForEach(AppModel.SettingsPane.allCases) { item($0) }
                Spacer()
            }
            .padding(.top, Theme.Space.pt24)
            .padding([.horizontal, .bottom], Theme.Layout.sidebarPadding)
            .frame(width: Theme.Layout.sheetNav)
            .background(Theme.base)
            ZStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(pane.title)
                            .textStyle(.headline)
                            .foregroundStyle(Theme.text)
                            .accessibilityAddTraits(.isHeader)
                            .frame(height: Theme.Layout.sectionHeader, alignment: .leading)
                            .padding(.bottom, Theme.Space.pt16)
                        content
                    }
                    .padding(.top, Theme.Layout.panelPaddingTop)
                    .padding(.horizontal, Theme.Space.pt32)
                    .padding(.bottom, Theme.Space.pt32)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .id(pane)
                .transition(.opacity)
            }
            .animation(Motion.settle(reduceMotion), value: pane)
        }
        .frame(width: Theme.Layout.sheetWidth, height: Theme.Layout.sheetHeight)
        .background(Theme.panel)
        .clipShape(Theme.shape(Theme.Radius.lg))
        .hairline(Theme.Radius.lg)
        .overlay(alignment: .topTrailing) {
            Button { model.settingsPane = nil } label: { RoundIcon(icon: .close) }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Close settings")
                .padding(Theme.Space.pt16)
        }
        .sheet(item: $provider) { p in
            ProviderSheet(model: model, provider: p) { provider = nil }
        }
        .onAppear { model.actions.refreshProviders() }
    }

    private func item(_ p: AppModel.SettingsPane) -> some View {
        NavItem(title: p.title, icon: p.icon, on: pane == p, namespace: selection) {
            withAnimation(Motion.morph(reduceMotion)) { model.settingsPane = p }
        }
    }

    @ViewBuilder private var content: some View {
        switch pane {
        case .general: general
        case .dictation: dictation
        case .models: models
        case .privacy: privacy
        case .account: account
        }
    }

    // MARK: Sections

    private var general: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardGroup {
                SettingRow(title: "Launch at login", detail: "Open Sotto when you log in, ready in the menu bar.") {
                    RowSwitch(label: "Launch at login", isOn: Binding(get: { model.openAtLogin }, set: { model.actions.setOpenAtLogin($0) }))
                }
                SettingRow(title: "Review before inserting", detail: "See the prompt before it lands.") {
                    RowSwitch(label: "Review before inserting", isOn: setting(\.reviewBeforeInserting))
                }
                SettingRow(title: "Suggest better prompts as I type",
                           detail: "In AI agent inputs only, a sharper prompt in the corner. Tab swaps it in.") {
                    RowSwitch(label: "Suggest better prompts as I type", isOn: setting(\.suggestAsYouType))
                }
                SettingRow(title: "Corner icon", detail: "Off by default. Sotto's mark in a screen corner; drag it to any corner.") {
                    RowSwitch(label: "Corner icon", isOn: setting(\.cornerIcon.shown))
                }
                SettingRow(title: "Explain added terms", detail: "Hover a term to see why it's there.",
                           last: true) {
                    configSwitch("Explain added terms", \.learn) { SottoConfigPatch(learn: $0) }
                }
            }
            SubHeader("Where Sotto prompts")
            RouteOverridesGroup(model: model)
            SubHeader("Appearance")
            CardGroup {
                SettingRow(title: "Theme", detail: "Light, dark, or the same as your Mac.", last: true) {
                    Picker("Theme", selection: setting(\.appearance)) {
                        ForEach(Appearance.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
            }
        }
    }

    private var dictation: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardGroup {
                SettingRow(title: "Speech to text", detail: speechDetail) {
                    Picker("Speech to text", selection: setting(\.speechEngine)) {
                        Text("Automatic, on this Mac").tag(SpeechEngine.automatic)
                        Text("Parakeet, on this Mac").tag(SpeechEngine.parakeet)
                        Text("Apple, on this Mac").tag(SpeechEngine.apple)
                        Text("Groq").tag(SpeechEngine.provider(.groq))
                        Text("OpenAI").tag(SpeechEngine.provider(.openai))
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                }
                if let parakeet = model.parakeet {
                    SettingRow(title: TranscriptionEngineStatus.modelName, detail: parakeet.detail) {
                        ParakeetStatus(status: parakeet, actions: model.actions)
                    }
                }
                SettingRow(title: "Language", detail: "Sotto listens in your Mac's language.") {
                    Text(Locale.current.localizedString(forIdentifier: Locale.current.identifier) ?? Locale.current.identifier)
                        .font(Theme.font(.label))
                        .foregroundStyle(Theme.textSecondary)
                }
                SettingRow(title: "Microphone", detail: "Pick the input in Sound settings.", last: true) {
                    HStack(spacing: 12) {
                        PermissionStatus(state: model.microphone, request: model.actions.requestMicrophone)
                        Button("Sound settings") { model.actions.openSoundSettings() }.buttonStyle(PillButtonStyle())
                    }
                }
            }
        }
    }

    /// One line on where the recording goes.
    private var speechDetail: String {
        if case .provider = model.settings.speechEngine { return "Your provider hears the recording." }
        return "On this Mac. Nothing is sent."
    }

    private var models: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardGroup {
                SettingRow(title: "Model", detail: "Uses the first model that answers.", last: true) {
                    Picker("Model", selection: Binding(get: { model.config?.compileModel ?? "auto" },
                                                              set: { model.actions.setConfig(SottoConfigPatch(compileModel: $0)) })) {
                        Text(model.autoResolution.map { "Auto · \($0)" } ?? "Auto").tag("auto")
                        ForEach(model.providers.filter(\.available), id: \.kind) { p in
                            ForEach(p.models, id: \.id) { m in
                                Text("\(p.label)/\(m.label ?? m.id)").tag("\(p.kind.rawValue)/\(m.id)")
                            }
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(maxWidth: 280)
                    .disabled(model.config == nil)
                }
            }
            SubHeader("Providers")
            CardGroup {
                let providers = model.orderedProviders
                ForEach(Array(providers.enumerated()), id: \.element.kind) { i, p in
                    ProviderRow(model: model, provider: p, last: i == providers.count - 1) { provider = p }
                }
            }
        }
    }

    private var privacy: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardGroup {
                SettingRow(title: "Agent sessions", detail: "Recent turns of Claude Code and Codex in this repo.") {
                    configSwitch("Agent sessions", \.readSessions) { SottoConfigPatch(readSessions: $0) }
                }
                SettingRow(title: "GitHub issues", detail: "Looks up issues and PRs you mention by number.", last: true) {
                    configSwitch("GitHub issues", \.readGitHub) { SottoConfigPatch(readGitHub: $0) }
                }
            }
            if model.claudeStatusLine != nil, model.actions.setClaudeStatusLine != nil {
                SubHeader("Claude plan limits")
                CardGroup { StatusLineConsent(model: model).padding(Theme.Layout.cardPaddingList) }
            }
            SubHeader("What is sent where")
            Text("Your repo, sessions and words stay on this Mac. With a hosted model, only the trimmed request for that prompt is sent to it. Sotto never sends telemetry and keeps keys only in your Keychain.")
                .font(Theme.font(.label))
                .lineSpacing(4)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
            SubHeader("Permissions")
            PermissionRows(model: model)
            SubHeader("Browsers")
            Text("In Chrome, Arc, Brave, Edge and Safari, Sotto asks the browser for the address of the tab you're talking in, so an AI chat gets a prompt and a document gets your words. macOS asks once per browser, the first time you hold the key there. If you don't allow it, Sotto goes by the window title.")
                .textStyle(.label)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Theme.Space.pt4)
        }
    }

    private var account: some View {
        let cloud = model.cloudSignedIn
        let used = model.usage?.kind == .cloud ? PlanSummary(model.usage, model: nil).lines.first : nil
        return VStack(alignment: .leading, spacing: 0) {
            CardGroup {
                SettingRow(title: model.userName.isEmpty ? "This Mac" : model.userName,
                           detail: cloud ? "Signed in to Sotto Cloud" : "Not signed in") {
                    EmptyView()
                }
                SettingRow(title: "Sotto Cloud",
                           detail: cloud ? (used.map { "\($0) this week" } ?? "Sotto runs the model for you.") : "Sign in and Sotto runs the model for you.",
                           last: true) {
                    if cloud {
                        Button("Sign out") { model.actions.removeKey(.sottoCloud) }.buttonStyle(PillButtonStyle())
                    } else if model.providerStatus[.sottoCloud] == .testing {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Sign in") { model.actions.signInToCloud() }.buttonStyle(PillButtonStyle(primary: true))
                    }
                }
            }
            Text("Your history, lexicon and keys stay on this Mac.")
                .textStyle(.meta)
                .foregroundStyle(Theme.textTertiary)
                .padding(.top, Theme.Space.pt8)
                .padding(.horizontal, Theme.Space.pt4)
            if case .failed(let message) = model.providerStatus[.sottoCloud] {
                Text(message)
                    .font(Theme.font(.label))
                    .foregroundStyle(Theme.danger)
                    .padding(.top, 10)
                    .padding(.horizontal, 4)
            }
        }
    }

    // MARK: Bindings

    private func setting<V>(_ key: WritableKeyPath<AppSettings, V>) -> Binding<V> {
        Binding(get: { model.settings[keyPath: key] }, set: { value in model.update { $0[keyPath: key] = value } })
    }

    private func configSwitch(_ label: String, _ key: KeyPath<SottoConfig, Bool>, patch: @escaping (Bool) -> SottoConfigPatch) -> some View {
        RowSwitch(label: label, isOn: Binding(get: { model.config?[keyPath: key] ?? false }, set: { model.actions.setConfig(patch($0)) }))
            .disabled(model.config == nil)
    }
}

struct SubHeader: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(Theme.font(.title))
            .foregroundStyle(Theme.textSecondary)
            .accessibilityAddTraits(.isHeader)
            .padding(EdgeInsets(top: 28, leading: 4, bottom: 10, trailing: 4))
    }
}

/// Parakeet's model: download, progress with cancel, ready with delete.
struct ParakeetStatus: View {
    let status: TranscriptionEngineStatus
    let actions: AppModel.Actions

    var body: some View {
        HStack(spacing: 8) {
            if case .downloading(let fraction) = status.model {
                ProgressView(value: fraction).frame(width: 120)
                Text(fraction.formatted(.percent.precision(.fractionLength(0))))
                    .font(Theme.font(.label))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textSecondary)
            } else if status.model.isReady {
                StatusDot(color: Theme.success, text: status.loaded ? "Loaded" : "Ready")
            }
            ForEach(status.actions, id: \.self) { action in
                switch action {
                case .download:
                    Button(status.model == .notDownloaded ? "Download" : "Try again", action: actions.downloadParakeet)
                        .buttonStyle(PillButtonStyle())
                case .cancelDownload:
                    Button("Cancel", action: actions.cancelParakeetDownload).buttonStyle(PillButtonStyle())
                case .delete:
                    Button("Delete", action: actions.deleteParakeet).buttonStyle(PillButtonStyle())
                }
            }
        }
    }
}

struct ProviderRow: View {
    let model: AppModel
    let provider: ProviderInfo
    let last: Bool
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            SettingRow(title: provider.label, detail: detail, last: last) { status }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens settings for \(provider.label)")
    }

    private var detail: String {
        let models = provider.models.count
        if provider.local {
            guard provider.available else { return "Not running on this Mac" }
            let host = Format.host(provider.baseUrl)
            return [models == 1 ? "1 model" : "\(models) models", host].compactMap { $0 }.joined(separator: " · ")
        }
        if provider.kind == .sottoCloud {
            return model.cloudSignedIn ? "Signed in on this Mac" : "Sign in and we run the model for you."
        }
        return model.keys.contains(provider.kind) ? "Key in your Keychain" : "Paste a key to use \(provider.label)."
    }

    @ViewBuilder private var status: some View {
        switch model.providerStatus[provider.kind] ?? defaultStatus {
        case .detected(let ms):
            StatusDot(color: Theme.success, text: ms.map { "Detected · \(Format.latency(ms: $0))" } ?? "Detected")
        case .tested(let ms):
            StatusDot(color: Theme.success, text: "Tested · \(Format.latency(ms: ms))")
        case .testing:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Testing").font(Theme.font(.label)).foregroundStyle(Theme.textSecondary)
            }
        case .failed:
            StatusDot(color: Theme.danger, text: "Didn't answer")
        case .notSet:
            if provider.kind == .sottoCloud {
                Button("Sign in") { model.actions.signInToCloud() }.buttonStyle(PillButtonStyle())
            } else if SecretNames.keyed.contains(provider.kind), !model.keys.contains(provider.kind) {
                Button("Add key", action: open).buttonStyle(PillButtonStyle())
            } else {
                StatusDot(color: Theme.textTertiary, text: "Not set")
            }
        }
    }

    private var defaultStatus: AppModel.ProviderStatus {
        if provider.local, provider.available { return .detected(ms: nil) }
        if model.keys.contains(provider.kind) { return .detected(ms: nil) }
        return .notSet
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
            Text(provider.label).font(Theme.font(.title))
            if SecretNames.keyed.contains(provider.kind) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(provider.kind == .sottoCloud ? "Sotto Cloud key" : "API key").font(Theme.font(.label, weight: .medium))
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
                        .font(Theme.font(.meta))
                        .foregroundStyle(Theme.textSecondary)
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
                    Text(message).font(Theme.font(.meta)).foregroundStyle(Theme.danger).lineLimit(2)
                } else if case .tested(let ms) = model.providerStatus[provider.kind] {
                    StatusDot(color: Theme.success, text: "Answered in \(Format.latency(ms: ms))")
                }
                Spacer()
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 460)
    }
}
