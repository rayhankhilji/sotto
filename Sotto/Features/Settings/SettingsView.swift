import SwiftUI
import SwiftData

/// Settings modal with a left tab rail, like Wispr's settings dialog.
struct SettingsView: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var app = app
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Settings").font(Typo.title(17)).foregroundStyle(Theme.ink)
                    .padding(.horizontal, 10).padding(.bottom, 14)
                ForEach(SettingsTab.allCases) { tab in
                    Button { app.settingsTab = tab } label: {
                        HStack(spacing: 9) {
                            Image(systemName: tab.symbol).frame(width: 18)
                            Text(tab.title)
                            Spacer()
                        }
                        .font(.system(size: 13, weight: app.settingsTab == tab ? .semibold : .regular))
                        .foregroundStyle(app.settingsTab == tab ? Theme.ink : Theme.inkMuted)
                        .padding(.horizontal, 10).frame(height: 32)
                        .background(app.settingsTab == tab ? Theme.surface : .clear, in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Text("Sotto \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                    .font(.system(size: 10.5)).foregroundStyle(Theme.inkFaint).padding(.horizontal, 10)
            }
            .padding(16)
            .frame(width: 190)
            .background(Theme.sidebar)

            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(app.settingsTab.title).font(Typo.serif(32)).foregroundStyle(Theme.ink)
                    Spacer()
                    IconButton(symbol: "xmark", help: "Close") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
                .padding(.bottom, 18)
                ScrollView {
                    Group {
                        switch app.settingsTab {
                        case .general: GeneralSettings()
                        case .engine: EngineSettings()
                        case .shortcuts: ShortcutSettings()
                        case .microphone: MicrophoneSettings()
                        case .models: ModelSettings()
                        case .privacy: PrivacySettings()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id(app.settingsTab)
                    .transition(.opacity)
                }
            }
            .padding(24)
            .background(Theme.canvas)
        }
        .frame(width: 760, height: 540)
        .animation(Motion.pick(Motion.fade), value: app.settingsTab)
    }
}

private struct SettingRow<Control: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var control: Control
    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Typo.bodyMedium).foregroundStyle(Theme.ink)
                if let detail { Text(detail).font(Typo.caption).foregroundStyle(Theme.inkMuted).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer()
            control
        }
        .padding(.vertical, 12)
    }
}

private struct SettingsGroup<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .padding(.horizontal, 16)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radiusL, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusL, style: .continuous).strokeBorder(Theme.hairline.opacity(0.7)))
            .padding(.bottom, 14)
    }
}

private struct GeneralSettings: View {
    @Environment(AppState.self) private var app
    @State private var launchAtLogin = false
    var body: some View {
        @Bindable var prefs = app.prefs
        VStack(alignment: .leading) {
            SettingsGroup {
                SettingRow(title: "Your name", detail: "Used for greetings and spelled correctly when you say it.") {
                    TextField("", text: $prefs.userName).textFieldStyle(.roundedBorder).frame(width: 180)
                }
                Divider()
                SettingRow(title: "Language", detail: "Pick one for best accuracy, or let Sotto detect it.") {
                    Picker("", selection: $prefs.language) {
                        ForEach(Preferences.languages, id: \.code) { Text($0.name).tag($0.code) }
                    }.labelsHidden().frame(width: 200)
                }
            }
            SettingsGroup {
                SettingRow(title: "Launch at login") {
                    Toggle("", isOn: $launchAtLogin).toggleStyle(.switch).labelsHidden()
                        .onChange(of: launchAtLogin) { app.prefs.launchAtLogin = launchAtLogin }
                }
                Divider()
                SettingRow(title: "Show Sotto bar when idle", detail: "A tiny pill at the bottom of your screen.") {
                    Toggle("", isOn: $prefs.showBarWhenIdle).toggleStyle(.switch).labelsHidden()
                }
                Divider()
                SettingRow(title: "Sounds", detail: "Soft cues when Sotto starts and stops listening.") {
                    Toggle("", isOn: $prefs.playSounds).toggleStyle(.switch).labelsHidden()
                }
                Divider()
                SettingRow(title: "Mute other audio while dictating", detail: "Pauses the sound from music and videos so it doesn't leak into the mic.") {
                    Toggle("", isOn: $prefs.muteMedia).toggleStyle(.switch).labelsHidden()
                }
            }
            SettingsGroup {
                SettingRow(title: "Smart rewriting", detail: "Removes fillers and false starts, applies your corrections (“2… actually 3”), formats lists.") {
                    Toggle("", isOn: $prefs.aiPolish).toggleStyle(.switch).labelsHidden()
                }
                Divider()
                SettingRow(title: "Context awareness", detail: "Reads the text around your cursor to spell names right and continue sentences naturally. Never reads password fields.") {
                    Toggle("", isOn: $prefs.contextAware).toggleStyle(.switch).labelsHidden()
                }
                Divider()
                SettingRow(title: "Learn from my edits", detail: "When you fix a word Sotto typed, it's added to your dictionary.") {
                    Toggle("", isOn: $prefs.autoLearn).toggleStyle(.switch).labelsHidden()
                }
            }
        }
        .onAppear { launchAtLogin = app.prefs.launchAtLogin }
    }
}

private struct ShortcutSettings: View {
    @Environment(AppState.self) private var app
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsGroup {
                SettingRow(title: "Push to talk", detail: "Hold to dictate, release to paste.") {
                    Picker("", selection: Binding(get: { app.prefs.hotkey }, set: { app.setHotkey($0) })) {
                        ForEach(Hotkey.allCases) { Text($0.title).tag($0) }
                    }.labelsHidden().frame(width: 140)
                }
            }
            SettingsGroup {
                ShortcutLine(keys: app.prefs.hotkey.keycaps, text: "Hold to dictate")
                Divider()
                ShortcutLine(keys: app.prefs.hotkey.keycaps + app.prefs.hotkey.keycaps, text: "Double-tap for hands-free, tap again to finish")
                Divider()
                ShortcutLine(keys: app.prefs.hotkey.commandKeycaps, text: "Command mode: edit selected text with your voice")
                Divider()
                ShortcutLine(keys: ["esc"], text: "Cancel")
            }
            if !app.permissions.accessibility {
                PermissionCard(symbol: "accessibility", title: "Accessibility is off", granted: false, actionTitle: "Open Settings") {
                    app.permissions.requestAccessibility()
                }
            }
        }
        .onAppear { app.permissions.refresh(); if app.permissions.accessibility { app.startServices() } }
    }
}

private struct ShortcutLine: View {
    let keys: [String]
    let text: String
    var body: some View {
        HStack {
            Text(text).font(Typo.body).foregroundStyle(Theme.ink)
            Spacer()
            HStack(spacing: 3) { ForEach(Array(keys.enumerated()), id: \.offset) { Keycap(text: $0.element) } }
        }
        .padding(.vertical, 11)
    }
}

private struct MicrophoneSettings: View {
    @Environment(AppState.self) private var app
    @State private var devices: [AudioDevices.Device] = []
    var body: some View {
        VStack(alignment: .leading) {
            SettingsGroup {
                SettingRow(title: "Microphone", detail: "Built-in mics work great. Headsets are even better in noisy places.") {
                    Picker("", selection: Binding(get: { app.prefs.microphoneUID ?? "" },
                                                  set: { app.prefs.microphoneUID = $0.isEmpty ? nil : $0 })) {
                        Text("System default").tag("")
                        ForEach(devices) { Text($0.name).tag($0.id) }
                    }.labelsHidden().frame(width: 220)
                }
                Divider()
                SettingRow(title: "Microphone access", detail: app.permissions.microphone == .authorized ? "Allowed" : "Sotto can't hear you yet.") {
                    if app.permissions.microphone != .authorized {
                        Button("Allow") { Task { await app.permissions.requestMicrophone() } }.buttonStyle(.sotto(.accent, size: .small))
                    } else {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.success)
                    }
                }
            }
        }
        .onAppear { devices = AudioDevices.inputs() }
    }
}

private struct ModelSettings: View {
    @Environment(AppState.self) private var app
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Your models run entirely on this Mac. Switching downloads the new one; you can delete old ones to free space.")
                .font(Typo.caption).foregroundStyle(Theme.inkMuted)
                .padding(.bottom, 4)
            ForEach(ModelCatalog.all) { tier in
                ModelSettingsRow(tier: tier)
            }
            Text("\(app.hardware.shortChip) · \(app.hardware.memoryGB) GB memory · \(ByteCountFormatter.string(fromByteCount: app.hardware.freeDiskBytes, countStyle: .file)) free")
                .font(.system(size: 10.5)).foregroundStyle(Theme.inkFaint)
                .padding(.top, 6)
        }
    }
}

private struct ModelSettingsRow: View {
    let tier: ModelTier
    @Environment(AppState.self) private var app

    var body: some View {
        let active = app.prefs.tier == tier.id
        let installed = ModelCatalog.isInstalled(tier)
        let downloading = app.downloader.isActive && app.downloader.tier == tier
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(tier.name).font(Typo.headline).foregroundStyle(Theme.ink)
                if active { Badge(text: "In use", fill: Theme.success.opacity(0.18), ink: Theme.success) }
                if tier.id == app.recommendation.tier { Badge(text: "Recommended", fill: Brand.orange, ink: .white) }
                Spacer()
                Text(tier.sizeLabel).font(Typo.caption).foregroundStyle(Theme.inkMuted)
            }
            Text("\(tier.speechName) + \(tier.languageName). \(tier.tagline)").font(Typo.caption).foregroundStyle(Theme.inkMuted)
            if downloading {
                DownloadBar(progress: app.downloader.progress)
            }
            HStack {
                if !active {
                    Button(installed ? "Use this model" : "Download & use") { app.selectTier(tier.id) }
                        .buttonStyle(.sotto(.primary, size: .small))
                }
                if downloading {
                    Button("Cancel") { app.downloader.cancel() }.buttonStyle(.sotto(.secondary, size: .small))
                }
                Spacer()
                if installed && !active {
                    Button("Delete") { ModelCatalog.delete(tier, keeping: app.activeTier) }
                        .buttonStyle(.sotto(.ghost, size: .small))
                }
            }
        }
        .padding(14)
        .background(active ? Theme.highlight : Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radiusL, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusL, style: .continuous).strokeBorder(active ? Theme.highlightInk.opacity(0.5) : Theme.hairline))
    }
}

private struct PrivacySettings: View {
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var context
    @State private var confirmClear = false
    @State private var confirmReset = false

    var body: some View {
        @Bindable var prefs = app.prefs
        VStack(alignment: .leading) {
            Card(fill: Brand.lilac) {
                HStack(spacing: 14) {
                    Image(systemName: "lock.shield").font(.system(size: 22)).foregroundStyle(Brand.forest)
                    Text("Sotto has no servers. Your voice, transcripts, dictionary and notes are stored only on this Mac, in ~/Library/Application Support/Sotto.")
                        .font(Typo.body).foregroundStyle(Brand.forest)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.bottom, 14)
            SettingsGroup {
                SettingRow(title: "Save history", detail: "Keep transcripts so you can copy them later and see your stats.") {
                    Toggle("", isOn: $prefs.saveHistory).toggleStyle(.switch).labelsHidden()
                }
                Divider()
                SettingRow(title: "Clear history", detail: "Deletes every saved dictation.") {
                    Button("Clear…") { confirmClear = true }.buttonStyle(.sotto(.secondary, size: .small))
                }
                Divider()
                SettingRow(title: "Show data folder") {
                    Button("Open") { NSWorkspace.shared.open(Persistence.supportDirectory) }.buttonStyle(.sotto(.secondary, size: .small))
                }
                Divider()
                SettingRow(title: "Reset Sotto", detail: "Restarts onboarding. Downloaded models are kept.") {
                    Button("Reset…") { confirmReset = true }.buttonStyle(.sotto(.secondary, size: .small))
                }
            }
        }
        .confirmationDialog("Clear all history?", isPresented: $confirmClear) {
            Button("Clear history", role: .destructive) {
                try? context.delete(model: Dictation.self)
                try? context.save()
            }
        }
        .confirmationDialog("Reset Sotto and restart onboarding?", isPresented: $confirmReset) {
            Button("Reset", role: .destructive) {
                app.showSettings = false
                app.prefs.onboardingStep = 0
                app.prefs.onboardingComplete = false
            }
        }
    }
}

// MARK: - Engine & plan

private struct EngineSettings: View {
    @Environment(AppState.self) private var app
    @State private var key = Keychain.get("groq-key") ?? ""
    @State private var license = ""

    var body: some View {
        @Bindable var prefs = app.prefs
        VStack(alignment: .leading, spacing: 0) {
            SettingsGroup {
                ForEach(EngineMode.allCases) { mode in
                    Button { select(mode) } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: app.prefs.engineMode == mode ? "largecircle.fill.circle" : "circle")
                                .font(.system(size: 15)).foregroundStyle(app.prefs.engineMode == mode ? Theme.ink : Theme.inkFaint)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(mode.title).font(Typo.bodyMedium).foregroundStyle(Theme.ink)
                                Text(mode.detail).font(Typo.caption).foregroundStyle(Theme.inkMuted).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                        }
                        .padding(.vertical, 11)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if mode != EngineMode.allCases.last { Divider() }
                }
            }

            switch app.prefs.engineMode {
            case .cloud: cloudPlan
            case .byok: groqKey
            case .local:
                SettingsGroup {
                    SettingRow(title: "Rewrite with the on-device model",
                               detail: app.hardware.isAppleSilicon ? "Polishes text locally." : "Adds a few seconds per dictation on Intel Macs.") {
                        Toggle("", isOn: $prefs.localPolish).toggleStyle(.switch).labelsHidden()
                    }
                    Divider()
                    SettingRow(title: "Models", detail: app.activeTier.map { "\($0.name): \($0.speechName) + \($0.languageName)" } ?? "None yet") {
                        Button("Manage") { app.settingsTab = .models }.buttonStyle(.sotto(.secondary, size: .small))
                    }
                }
            }
        }
        .onAppear { if app.prefs.engineMode == .cloud { Task { await app.cloud.refresh() } } }
    }

    private func select(_ mode: EngineMode) {
        withAnimation(Motion.pick(Motion.snappy)) { app.prefs.engineMode = mode }
        if mode == .cloud { Task { await app.cloud.refresh() } }
        if mode == .local, app.prefs.tier == nil { app.selectTier(app.recommendation.tier) }
        if mode == .local { app.startServices() }
    }

    private var cloudPlan: some View {
        SettingsGroup {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(app.cloud.isPro ? "Sotto Pro" : "Free plan").font(Typo.serif(26)).foregroundStyle(Theme.ink)
                    Spacer()
                    if app.cloud.isLoading { ProgressView().controlSize(.small) }
                }
                CloudUsageMeter()
                if app.cloud.isPro {
                    if let key = app.cloud.licenseKey {
                        HStack {
                            Text(key).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.inkMuted).textSelection(.enabled)
                            Spacer()
                            Button("Copy") {
                                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(key, forType: .string)
                            }.buttonStyle(.sotto(.ghost, size: .small))
                        }
                    }
                    Button("Manage billing") { Task { await app.cloud.manageBilling() } }
                        .buttonStyle(.sotto(.secondary, size: .small))
                } else {
                    HStack {
                        TextField("License key (SOTTO-…)", text: $license)
                            .textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced))
                        Button("Activate") { Task { await app.cloud.activate(license: license) } }
                            .buttonStyle(.sotto(.secondary, size: .small))
                            .disabled(!license.uppercased().hasPrefix("SOTTO-"))
                    }
                }
                if let err = app.cloud.lastError {
                    Text(err).font(Typo.caption).foregroundStyle(Brand.orange)
                }
            }
            .padding(.vertical, 14)
        }
    }

    private var groqKey: some View {
        SettingsGroup {
            VStack(alignment: .leading, spacing: 10) {
                Text("Groq API key").font(Typo.bodyMedium).foregroundStyle(Theme.ink)
                Text("Stored in your Keychain. Audio goes straight from this Mac to Groq. Get a key at console.groq.com/keys.")
                    .font(Typo.caption).foregroundStyle(Theme.inkMuted)
                HStack {
                    SecureField("gsk_…", text: $key).textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced))
                    Button("Save") { Keychain.set(key.trimmingCharacters(in: .whitespaces), for: "groq-key") }
                        .buttonStyle(.sotto(.primary, size: .small))
                        .disabled(!key.hasPrefix("gsk_"))
                }
            }
            .padding(.vertical, 14)
        }
    }
}
