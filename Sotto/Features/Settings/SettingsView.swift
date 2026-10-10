import SwiftUI
import SwiftData

struct SettingsView: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Namespace private var ns

    var body: some View {
        @Bindable var app = app
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Settings").font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.ink3)
                    .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 8)
                ForEach(SettingsTab.allCases) { tab in
                    let selected = app.settingsTab == tab
                    Button { withAnimation(Motion.pick(Motion.morph)) { app.settingsTab = tab } } label: {
                        HStack(spacing: 10) {
                            Image(systemName: tab.symbol).font(.system(size: 13.5)).frame(width: 18)
                            Text(tab.title).font(.system(size: 13.5, weight: selected ? .medium : .regular))
                            Spacer()
                        }
                        .foregroundStyle(selected ? Theme.ink : Theme.ink2)
                        .padding(.horizontal, 10).frame(height: 34)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.selection)
                                    .matchedGeometryEffect(id: "settab", in: ns)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                HStack(spacing: 6) {
                    SottoMark(size: 16)
                    Text("Sotto \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                        .font(.system(size: 10.5)).foregroundStyle(Theme.ink3)
                }
                .padding(.horizontal, 10)
            }
            .padding(14)
            .frame(width: 200)
            .background(Theme.canvas)

            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(app.settingsTab.title).font(.system(size: 22, weight: .semibold)).tracking(-0.4).foregroundStyle(Theme.ink)
                        .contentTransition(.opacity)
                    Spacer()
                    IconButton(symbol: "xmark", help: "Close") { dismiss() }.keyboardShortcut(.cancelAction)
                }
                .padding(.horizontal, 28).padding(.top, 22).padding(.bottom, 14)
                ScrollView {
                    Group {
                        switch app.settingsTab {
                        case .general: GeneralSettings()
                        case .shortcuts: ShortcutsEditor()
                        case .engine: EngineSettings()
                        case .microphone: MicrophoneSettings()
                        case .models: ModelSettings()
                        case .privacy: PrivacySettings()
                        }
                    }
                    .padding(.horizontal, 28).padding(.bottom, 28)
                    .id(app.settingsTab)
                    .transition(.opacity.combined(with: .offset(y: 6)).combined(with: .softBlur))
                }
                .scrollIndicators(.never)
            }
            .background(Theme.surface)
        }
        .frame(width: 800, height: 580)
        .animation(Motion.pick(Motion.glide), value: app.settingsTab)
    }
}

// MARK: General

private struct GeneralSettings: View {
    @Environment(AppState.self) private var app
    @State private var launchAtLogin = false

    var body: some View {
        @Bindable var prefs = app.prefs
        VStack(alignment: .leading, spacing: 16) {
            RowGroup {
                SettingRow(title: "Your name", detail: "For greetings, and spelled right when you say it.") {
                    TextField("", text: $prefs.userName).sottoField(focused: false, height: 30).frame(width: 190)
                }
                RowDivider()
                SettingRow(title: "Language", detail: "Pick one for best accuracy, or let Sotto detect it.") {
                    Picker("", selection: $prefs.language) {
                        ForEach(Preferences.languages, id: \.code) { Text($0.name).tag($0.code) }
                    }.labelsHidden().frame(width: 200)
                }
                RowDivider()
                SettingRow(title: "Shortcuts", detail: "Hold \(app.prefs.talkKeyName) and speak.") {
                    Button("Change") { app.settingsTab = .shortcuts }.buttonStyle(.sotto(.secondary, size: .small))
                }
            }
            RowGroup {
                SettingRow(title: "Smart rewriting", detail: "Fix fillers and false starts, apply corrections, format lists.") {
                    SottoSwitch(isOn: $prefs.aiPolish)
                }
                RowDivider()
                SettingRow(title: "Context awareness", detail: "Reads the text near your cursor to spell names and continue sentences. Never reads password fields.") {
                    SottoSwitch(isOn: $prefs.contextAware)
                }
                RowDivider()
                SettingRow(title: "Learn from my edits", detail: "Words you correct are added to your dictionary.") {
                    SottoSwitch(isOn: $prefs.autoLearn)
                }
            }
            RowGroup {
                SettingRow(title: "Show the Sotto bar", detail: "A small pill at the bottom of your screen. Hover it for quick actions.") {
                    SottoSwitch(isOn: $prefs.showBarWhenIdle)
                }
                RowDivider()
                SettingRow(title: "Launch at login") {
                    SottoSwitch(isOn: $launchAtLogin).onChange(of: launchAtLogin) { app.prefs.launchAtLogin = launchAtLogin }
                }
            }
        }
        .onAppear { launchAtLogin = app.prefs.launchAtLogin }
    }
}

// MARK: Engine & plan

private struct EngineSettings: View {
    @Environment(AppState.self) private var app
    @State private var key = Keychain.get("groq-key") ?? ""
    @State private var openAIKey = Keychain.get("openai-key") ?? ""
    @State private var openAIStatus: String?
    @State private var checkingKey = false
    @State private var license = ""

    var body: some View {
        @Bindable var prefs = app.prefs
        VStack(alignment: .leading, spacing: 16) {
            RowGroup {
                ForEach(EngineMode.allCases) { mode in
                    Button { select(mode) } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Circle().strokeBorder(app.prefs.engineMode == mode ? Theme.ink : Theme.lineStrong,
                                                  lineWidth: app.prefs.engineMode == mode ? 5.5 : 1.5)
                                .frame(width: 18, height: 18).padding(.top, 1)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(mode.title).font(Typo.bodyMedium).foregroundStyle(Theme.ink)
                                Text(mode.detail).font(Typo.caption).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                        }
                        .padding(.vertical, 12).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if mode != EngineMode.allCases.last { RowDivider() }
                }
            }
            .animation(Motion.pick(Motion.pop), value: app.prefs.engineMode)

            switch app.prefs.engineMode {
            case .cloud: plan; speechQuality
            case .byok:
                speechQuality
                RowGroup {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Groq API key").font(Typo.bodyMedium).foregroundStyle(Theme.ink)
                        Text("Kept in your Keychain. Audio streams straight from this Mac to Groq while you talk. Get a key at console.groq.com/keys.")
                            .font(Typo.caption).foregroundStyle(Theme.ink2)
                        HStack {
                            SecureField("gsk_…", text: $key).font(.system(size: 12.5, design: .monospaced)).sottoField(focused: false)
                            Button("Save") { Keychain.set(key.trimmingCharacters(in: .whitespaces), for: "groq-key") }
                                .buttonStyle(.sotto(.primary, size: .small)).disabled(!key.hasPrefix("gsk_"))
                        }
                    }
                    .padding(.vertical, 14)
                }
            case .openai:
                RowGroup {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("OpenAI API key").font(Typo.bodyMedium).foregroundStyle(Theme.ink)
                        Text("Kept in your Keychain. Audio streams straight from this Mac to OpenAI while you talk. Get a key at platform.openai.com/api-keys.")
                            .font(Typo.caption).foregroundStyle(Theme.ink2)
                        HStack {
                            SecureField("sk-…", text: $openAIKey).font(.system(size: 12.5, design: .monospaced)).sottoField(focused: false)
                            Button {
                                let k = openAIKey.trimmingCharacters(in: .whitespacesAndNewlines)
                                checkingKey = true
                                Task {
                                    openAIStatus = await OpenAIModels.discover(key: k)
                                    if openAIStatus == nil {
                                        Keychain.set(k, for: "openai-key")
                                        openAIStatus = "Connected · \(OpenAIModels.speech) + \(OpenAIModels.text)"
                                    }
                                    checkingKey = false
                                }
                            } label: {
                                HStack(spacing: 6) { if checkingKey { ProgressView().controlSize(.mini) }; Text("Save") }
                            }
                            .buttonStyle(.sotto(.primary, size: .small)).disabled(!openAIKey.hasPrefix("sk-") || checkingKey)
                        }
                        if let openAIStatus {
                            Text(openAIStatus).font(Typo.caption)
                                .foregroundStyle(openAIStatus.hasPrefix("Connected") ? Theme.success : Theme.danger)
                        }
                    }
                    .padding(.vertical, 14)
                }
            case .local:
                RowGroup {
                    SettingRow(title: "Rewrite on device",
                               detail: app.activeTier?.language == nil ? "Light is speech-only. Choose Balanced or Studio for on-device rewriting."
                                    : (app.hardware.isAppleSilicon ? "Polishes text locally." : "Adds a few seconds per dictation on Intel Macs.")) {
                        SottoSwitch(isOn: $prefs.localPolish)
                    }
                    RowDivider()
                    SettingRow(title: "Model", detail: app.activeTier.map { "\($0.name): \($0.modelsLabel)" } ?? "None yet") {
                        Button("Manage") { app.settingsTab = .models }.buttonStyle(.sotto(.secondary, size: .small))
                    }
                }
            }
        }
        .onAppear { if app.prefs.engineMode == .cloud { Task { await app.cloud.refresh() } } }
    }

    private var speechQuality: some View {
        @Bindable var prefs = app.prefs
        return RowGroup {
            SettingRow(title: "Most accurate transcription",
                       detail: prefs.accurateSpeech ? "Whisper Large v3: fewest errors, best with accents. Text in about 0.4 s."
                                                    : "Off: Whisper Turbo, text in about 0.2 s, but more mistakes.") {
                SottoSwitch(isOn: $prefs.accurateSpeech)
            }
        }
    }

    private func select(_ mode: EngineMode) {
        app.prefs.engineMode = mode
        if mode == .cloud { Task { await app.cloud.refresh() } }
        if mode == .local, app.prefs.tier == nil { app.selectTier(app.recommendation.tier) }
        if mode == .local { app.startServices() }
    }

    private var plan: some View {
        RowGroup {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(app.cloud.isPro ? "Sotto Pro" : "Free").font(.system(size: 20, weight: .semibold)).foregroundStyle(Theme.ink)
                    if app.cloud.isLoading { ProgressView().controlSize(.small) }
                    Spacer()
                    if !app.cloud.isPro {
                        Button("Upgrade") { app.showSettings = false; app.showPaywall = true }.buttonStyle(.sotto(.primary, size: .small))
                    }
                }
                if !app.cloud.isPro {
                    let used = app.cloud.account?.wordsUsed ?? 0, limit = app.cloud.account?.wordsLimit ?? 2000
                    Text("\(used.formatted()) of \(limit.formatted()) free words used this week").font(Typo.caption).foregroundStyle(Theme.ink2)
                    ProgressLine(progress: min(1, Double(used) / Double(max(1, limit))))
                    HStack {
                        TextField("License key (SOTTO-…)", text: $license).font(.system(size: 12.5, design: .monospaced)).sottoField(focused: false)
                        Button("Activate") { Task { await app.cloud.activate(license: license) } }
                            .buttonStyle(.sotto(.secondary, size: .small)).disabled(!license.uppercased().hasPrefix("SOTTO-"))
                    }
                } else {
                    if let key = app.cloud.licenseKey {
                        HStack {
                            Text(key).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.ink2).textSelection(.enabled)
                            Spacer()
                            Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(key, forType: .string) }
                                .buttonStyle(.sotto(.ghost, size: .small))
                        }
                    }
                    Button("Manage billing") { Task { await app.cloud.manageBilling() } }.buttonStyle(.sotto(.secondary, size: .small))
                }
                if let err = app.cloud.lastError { Text(err).font(Typo.caption).foregroundStyle(Brand.ember) }
            }
            .padding(.vertical, 16)
        }
    }
}

// MARK: Microphone & sound

private struct MicrophoneSettings: View {
    @Environment(AppState.self) private var app
    @State private var devices: [AudioDevices.Device] = []
    var body: some View {
        @Bindable var prefs = app.prefs
        VStack(alignment: .leading, spacing: 16) {
            RowGroup {
                SettingRow(title: "Microphone", detail: "Built-in mics work great. A headset helps in noisy places.") {
                    Picker("", selection: Binding(get: { app.prefs.microphoneUID ?? "" }, set: { app.prefs.microphoneUID = $0.isEmpty ? nil : $0 })) {
                        Text("System default").tag("")
                        ForEach(devices) { Text($0.name).tag($0.id) }
                    }.labelsHidden().frame(width: 230)
                }
                RowDivider()
                SettingRow(title: "Microphone access", detail: app.permissions.microphone == .authorized ? "Allowed" : "Sotto can't hear you yet.") {
                    if app.permissions.microphone == .authorized {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.success)
                    } else {
                        Button("Allow") { Task { await app.permissions.requestMicrophone() } }.buttonStyle(.sotto(.primary, size: .small))
                    }
                }
            }
            RowGroup {
                SettingRow(title: "Sounds", detail: "A soft, quiet tap when Sotto starts and stops listening.") {
                    HStack(spacing: 10) {
                        Button {
                            Task { @MainActor in
                                for cue in [SoundBoard.Cue.start, .stop, .lock] {
                                    SoundBoard.play(cue, enabled: true)
                                    try? await Task.sleep(for: .milliseconds(650))
                                }
                            }
                        } label: { Label("Preview", systemImage: "play.fill") }
                        .buttonStyle(.sotto(.ghost, size: .small))
                        SottoSwitch(isOn: $prefs.playSounds)
                    }
                }
                RowDivider()
                SettingRow(title: "Mute other audio while dictating", detail: "So music and videos don't leak into the mic.") { SottoSwitch(isOn: $prefs.muteMedia) }
            }
        }
        .onAppear { devices = AudioDevices.inputs() }
    }
}

// MARK: Models

private struct ModelSettings: View {
    @Environment(AppState.self) private var app
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("On-device models. Switching downloads the new one; delete old ones to free space.")
                .font(Typo.caption).foregroundStyle(Theme.ink2)
            ForEach(ModelCatalog.all) { tier in ModelRow(tier: tier) }
            Text("\(app.hardware.shortChip) · \(app.hardware.memoryGB) GB memory · \(ByteCountFormatter.string(fromByteCount: app.hardware.freeDiskBytes, countStyle: .file)) free")
                .font(.system(size: 10.5)).foregroundStyle(Theme.ink3).padding(.top, 4)
        }
    }
}

private struct ModelRow: View {
    let tier: ModelTier
    @Environment(AppState.self) private var app

    var body: some View {
        let active = app.prefs.tier == tier.id && app.prefs.engineMode == .local
        let installed = ModelCatalog.isInstalled(tier)
        let downloading = app.downloader.isActive && app.downloader.tier == tier
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(tier.name).font(Typo.headline).foregroundStyle(Theme.ink)
                if active { Badge(text: "In use", fill: Theme.success.opacity(0.15), ink: Theme.success) }
                if tier.id == app.recommendation.tier { Badge(text: "Best for this Mac") }
                Spacer()
                Text(tier.sizeLabel).font(Typo.caption).foregroundStyle(Theme.ink3)
            }
            Text("\(tier.modelsLabel). \(tier.tagline)").font(Typo.caption).foregroundStyle(Theme.ink2)
            if downloading { ProgressLine(progress: app.downloader.progress) }
            HStack {
                if !active {
                    Button(installed ? "Use" : "Download & use") {
                        app.prefs.engineMode = .local
                        app.selectTier(tier.id)
                    }
                    .buttonStyle(.sotto(.primary, size: .small))
                }
                if downloading { Button("Cancel") { app.downloader.cancel() }.buttonStyle(.sotto(.secondary, size: .small)) }
                Spacer()
                if installed && !active {
                    Button("Delete") { ModelCatalog.delete(tier, keeping: app.activeTier) }.buttonStyle(.sotto(.danger, size: .small))
                }
            }
        }
        .padding(14)
        .background(active ? Theme.irisWash : Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(active ? Theme.ink.opacity(0.4) : Theme.line))
    }
}

// MARK: Privacy

private struct PrivacySettings: View {
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var context
    @State private var confirmClear = false
    @State private var confirmReset = false
    @State private var reportingBug = false

    var body: some View {
        @Bindable var prefs = app.prefs
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(systemName: "lock.shield").font(.system(size: 22)).foregroundStyle(Theme.ink)
                Text("Your transcripts, dictionary and notes live only on this Mac in ~/Library/Application Support/Sotto. Cloud mode sends audio to transcribe and keeps nothing.")
                    .font(Typo.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .background(Theme.irisWash, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            RowGroup {
                SettingRow(title: "Save history", detail: "Keep transcripts so you can reuse them and see stats.") { SottoSwitch(isOn: $prefs.saveHistory) }
                RowDivider()
                SettingRow(title: "Keep recordings", detail: "Audio of recent dictations stays on this Mac for 14 days, so you can replay or retry them.") {
                    SottoSwitch(isOn: $prefs.keepRecordings)
                }
                RowDivider()
                SettingRow(title: "Clear history", detail: "Deletes every saved dictation.") {
                    Button("Clear…") { confirmClear = true }.buttonStyle(.sotto(.danger, size: .small))
                }
                RowDivider()
                SettingRow(title: "Data folder") {
                    Button("Show in Finder") { NSWorkspace.shared.open(Persistence.supportDirectory) }.buttonStyle(.sotto(.secondary, size: .small))
                }
                RowDivider()
                SettingRow(title: "Restart onboarding", detail: "Models and history are kept.") {
                    Button("Restart…") { confirmReset = true }.buttonStyle(.sotto(.secondary, size: .small))
                }
            }
            SectionLabel(text: "Help")
            RowGroup {
                SettingRow(title: "Report a bug", detail: "Something broken or slow? Tell us. Diagnostics are optional and never include your words.") {
                    Button("Report…") { reportingBug = true }.buttonStyle(.sotto(.secondary, size: .small))
                }
                if let last = app.dictation.timings.first {
                    RowDivider()
                    SettingRow(title: "Last dictation", detail: String(format: "Speech %.2fs · rewrite %.2fs · total %.2fs for %.1fs of audio",
                                                                      last.speech, last.rewrite, last.total, last.audio)) {
                        Image(systemName: "gauge.with.dots.needle.67percent").foregroundStyle(last.total < 1.5 ? Theme.success : Theme.ink3)
                    }
                }
            }
        }
        .sheet(isPresented: $reportingBug) { BugReportSheet().environment(app) }
        .confirmationDialog("Clear all history?", isPresented: $confirmClear) {
            Button("Clear history", role: .destructive) {
                try? context.delete(model: Dictation.self); try? context.save()
                Recordings.deleteAll()
            }
        }
        .confirmationDialog("Restart onboarding?", isPresented: $confirmReset) {
            Button("Restart", role: .destructive) {
                app.showSettings = false
                app.prefs.onboardingStep = 0
                app.prefs.onboardingComplete = false
            }
        }
    }
}
