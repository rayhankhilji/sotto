import SwiftUI

// MARK: Name

struct NameStep: View {
    let next: () -> Void
    @Environment(AppState.self) private var app
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var prefs = app.prefs
        StepScaffold(title: "First, what should we call you?", subtitle: "Sotto greets you by name and always spells it right.") {
            TextField("Your name", text: $prefs.userName)
                .textFieldStyle(.plain)
                .font(Typo.serif(30))
                .padding(.horizontal, 18).frame(height: 64)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(focused ? Theme.ink : Theme.hairline, lineWidth: focused ? 1.5 : 1))
                .shadow(color: focused ? Brand.lavender.opacity(0.6) : .clear, radius: 14)
                .focused($focused)
                .onSubmit(continueIfValid)
                .animation(Motion.fade, value: focused)
        } footer: {
            Button("Continue", action: continueIfValid)
                .buttonStyle(.sotto(.primary, size: .large, fullWidth: true))
                .disabled(app.prefs.userName.trimmingCharacters(in: .whitespaces).isEmpty)
                .keyboardShortcut(.defaultAction)
        }
        .onAppear { focused = true }
    }

    private func continueIfValid() {
        let name = app.prefs.userName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        app.prefs.userName = name
        next()
    }
}

// MARK: Resonate

struct ResonateStep: View {
    let next: () -> Void
    @Environment(AppState.self) private var app

    private let options: [(String, String)] = [
        ("bubble.left.and.bubble.right", "I can't keep up with my messages"),
        ("envelope", "My email backlog keeps piling up"),
        ("sparkles", "I want to talk to AI faster"),
        ("lightbulb", "I struggle to capture ideas quickly"),
        ("chevron.left.forwardslash.chevron.right", "I write code and prompts all day"),
        ("hand.raised", "Typing is tiring or painful for me"),
    ]

    var body: some View {
        StepScaffold(title: "Which of these sound like you?", subtitle: "Pick any. We'll tune Sotto around them.") {
            VStack(spacing: 8) {
                ForEach(Array(options.enumerated()), id: \.offset) { i, option in
                    ChoiceRow(symbol: option.0, text: option.1, selected: app.prefs.useCases.contains(option.1)) {
                        withAnimation(Motion.pick(Motion.bouncy)) {
                            if let idx = app.prefs.useCases.firstIndex(of: option.1) { app.prefs.useCases.remove(at: idx) }
                            else { app.prefs.useCases.append(option.1) }
                        }
                    }
                }
            }
        } footer: {
            Button(app.prefs.useCases.isEmpty ? "Skip" : "Continue", action: next)
                .buttonStyle(.sotto(app.prefs.useCases.isEmpty ? .secondary : .primary, size: .large, fullWidth: true))
                .keyboardShortcut(.defaultAction)
        }
    }
}

struct ChoiceRow: View {
    let symbol: String
    let text: String
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 14)).frame(width: 20)
                Text(text).font(.system(size: 14))
                Spacer()
                ZStack {
                    Circle().strokeBorder(selected ? Theme.ink : Theme.inkFaint, lineWidth: 1.5)
                    if selected {
                        Circle().fill(Theme.ink)
                        Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(Theme.primaryInk)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .frame(width: 20, height: 20)
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 16).frame(height: 48)
            .background(selected ? Theme.highlight : (hovering ? Theme.surface : Theme.surface.opacity(0.65)),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(selected ? Theme.ink.opacity(0.8) : Theme.hairline, lineWidth: selected ? 1.5 : 1))
            .scaleEffect(selected ? 1.01 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Motion.fade, value: hovering)
    }
}

// MARK: Engine

struct EngineStep: View {
    let next: () -> Void
    @Environment(AppState.self) private var app
    @State private var showKey = false
    @State private var key = Keychain.get("groq-key") ?? ""

    private var recommended: EngineMode {
        app.hardware.isAppleSilicon && app.hardware.memoryGB >= 16 ? .local : .cloud
    }

    var body: some View {
        StepScaffold(title: "How should Sotto think?", subtitle: "Pick where your voice is turned into text. You can switch anytime.") {
            VStack(spacing: 10) {
                EngineCard(mode: .cloud, selected: app.prefs.engineMode == .cloud, recommended: recommended == .cloud,
                           bullets: ["Ready instantly, nothing to download", "Smartest rewriting, any accent", "2,000 free words every week"]) {
                    select(.cloud)
                }
                EngineCard(mode: .local, selected: app.prefs.engineMode == .local, recommended: recommended == .local,
                           bullets: ["Private: audio never leaves this Mac", "Free forever, works offline",
                                     "One-time download from \(ModelCatalog.light.sizeLabel)"]) {
                    select(.local)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        withAnimation(Motion.pick(Motion.snappy)) { showKey.toggle() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: app.prefs.engineMode == .byok ? "checkmark.circle.fill" : "key")
                            Text("Have a Groq API key? Use it instead").underline()
                        }
                        .font(Typo.caption).foregroundStyle(Theme.inkMuted)
                    }
                    .buttonStyle(.plain)
                    if showKey {
                        HStack(spacing: 8) {
                            SecureField("gsk_…", text: $key)
                                .textFieldStyle(.plain).font(.system(size: 13, design: .monospaced))
                                .padding(.horizontal, 12).frame(height: 36)
                                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline))
                            Button("Use key") {
                                Keychain.set(key.trimmingCharacters(in: .whitespaces), for: "groq-key")
                                select(.byok)
                            }
                            .buttonStyle(.sotto(.secondary, size: .small))
                            .disabled(!key.hasPrefix("gsk_"))
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .padding(.top, 4)
            }
        } footer: {
            Button("Continue", action: next)
                .buttonStyle(.sotto(.primary, size: .large, fullWidth: true))
                .keyboardShortcut(.defaultAction)
        }
        .onAppear { showKey = app.prefs.engineMode == .byok }
    }

    private func select(_ mode: EngineMode) {
        withAnimation(Motion.pick(Motion.snappy)) { app.prefs.engineMode = mode }
        if mode == .cloud { Task { await app.cloud.refresh() } }
    }
}

private struct EngineCard: View {
    let mode: EngineMode
    let selected: Bool
    let recommended: Bool
    let bullets: [String]
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: mode == .cloud ? "cloud.fill" : "laptopcomputer")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(selected ? Brand.forest : Theme.ink)
                    .frame(width: 40, height: 40)
                    .background(selected ? Brand.lavender : Theme.surfaceSunk, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(mode.title).font(Typo.serif(24)).foregroundStyle(Theme.ink)
                        if recommended { Badge(text: "Best for your Mac", fill: Brand.orange, ink: .white) }
                    }
                    ForEach(bullets, id: \.self) { b in
                        HStack(spacing: 7) {
                            Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(Theme.inkMuted)
                            Text(b).font(Typo.caption).foregroundStyle(Theme.inkMuted)
                        }
                    }
                }
                Spacer()
            }
            .padding(16)
            .background(selected ? Theme.highlight : Theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(selected ? Theme.ink : (hovering ? Theme.inkFaint : Theme.hairline), lineWidth: selected ? 1.5 : 1))
            .offset(y: hovering && !selected ? -2 : 0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(Motion.pick(Motion.snappy)) { hovering = h } }
    }
}

// MARK: Model (local)

struct ModelStep: View {
    let next: () -> Void
    @Environment(AppState.self) private var app
    @State private var choice: ModelTier.ID?

    var body: some View {
        StepScaffold(title: "Pick your on-device model",
                     subtitle: "We picked the best fit for your \(app.hardware.shortChip). It downloads once and is yours.") {
            VStack(spacing: 10) {
                ForEach(ModelCatalog.all) { tier in
                    ModelCard(tier: tier,
                              recommended: tier.id == app.recommendation.tier,
                              reason: tier.id == app.recommendation.tier ? app.recommendation.reason : nil,
                              fits: HardwareProfiler.fits(tier, on: app.hardware),
                              selected: (choice ?? app.recommendation.tier) == tier.id) {
                        withAnimation(Motion.pick(Motion.snappy)) { choice = tier.id }
                    }
                }
            }
        } footer: {
            Button("Download \(ModelCatalog.tier(choice ?? app.recommendation.tier).name)") {
                app.selectTier(choice ?? app.recommendation.tier)
                next()
            }
            .buttonStyle(.sotto(.primary, size: .large, fullWidth: true))
            .keyboardShortcut(.defaultAction)
        }
        .onAppear { choice = app.prefs.tier ?? app.recommendation.tier }
    }
}

struct ModelCard: View {
    let tier: ModelTier
    let recommended: Bool
    let reason: String?
    let fits: Bool
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Text(tier.name).font(Typo.serif(24)).foregroundStyle(Theme.ink)
                    if recommended { Badge(text: "Best for your Mac", fill: Brand.orange, ink: .white) }
                    if !fits { Badge(text: "May be slow", fill: Theme.surfaceSunk, ink: Theme.inkMuted) }
                    Spacer()
                    Text(tier.sizeLabel).font(Typo.caption).foregroundStyle(Theme.inkMuted).monospacedDigit()
                }
                Text(reason ?? tier.tagline).font(Typo.caption).foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 18) {
                    Meter(label: "Speed", value: tier.speed)
                    Meter(label: "Accuracy", value: tier.quality)
                }
                .padding(.top, 2)
            }
            .padding(14)
            .background(selected ? Theme.highlight : Theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(selected ? Theme.ink : (hovering ? Theme.inkFaint : Theme.hairline), lineWidth: selected ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Motion.fade, value: hovering)
    }
}

private struct Meter: View {
    let label: String
    let value: Int
    var body: some View {
        HStack(spacing: 6) {
            Text(label).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Theme.inkMuted)
            HStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { i in
                    Capsule().fill(i < value ? Theme.ink : Theme.hairline).frame(width: 14, height: 4)
                }
            }
        }
    }
}

// MARK: Permissions

struct MicrophoneStep: View {
    let next: () -> Void
    @Environment(AppState.self) private var app
    var body: some View {
        let granted = app.permissions.microphone == .authorized
        StepScaffold(title: granted ? "Now say hi." : "Let Sotto hear you",
                     subtitle: granted ? "Watch the orb react. Sotto only listens while you hold your shortcut."
                                       : "Sotto only listens while you hold your shortcut. Nothing is ever recorded in the background.") {
            PermissionCard(symbol: "mic.fill", title: "Microphone", granted: granted,
                           actionTitle: app.permissions.microphone == .notDetermined ? "Allow" : "Open Settings") {
                Task { await app.permissions.requestMicrophone(); startMonitor() }
            }
        } footer: {
            Button("Continue", action: next)
                .buttonStyle(.sotto(.primary, size: .large, fullWidth: true))
                .disabled(!granted)
                .keyboardShortcut(.defaultAction)
        }
        .onAppear(perform: startMonitor)
        .onDisappear { if app.recorder.isRecording, !app.dictation.state.isListening { _ = app.recorder.stop() } }
    }

    /// Live level preview so the orb on the stage reacts to the user's voice.
    private func startMonitor() {
        guard app.permissions.microphone == .authorized, !app.recorder.isRecording else { return }
        try? app.recorder.start(deviceUID: app.prefs.microphoneUID)
    }
}

struct AccessibilityStep: View {
    let next: () -> Void
    @Environment(AppState.self) private var app
    var body: some View {
        let granted = app.permissions.accessibility
        StepScaffold(title: "Let Sotto type anywhere",
                     subtitle: "Accessibility lets Sotto hear your shortcut and paste right where your cursor is, in any app.") {
            VStack(alignment: .leading, spacing: 14) {
                PermissionCard(symbol: "accessibility", title: "Accessibility", granted: granted, actionTitle: "Open Settings") {
                    app.permissions.requestAccessibility()
                }
                if !granted {
                    VStack(alignment: .leading, spacing: 7) {
                        Label("Click **Open Settings**", systemImage: "1.circle")
                        Label("Switch on **Sotto** in the list", systemImage: "2.circle")
                        Label("Come back. We'll notice automatically", systemImage: "3.circle")
                    }
                    .font(Typo.body).foregroundStyle(Theme.inkMuted)
                    .transition(.opacity)
                }
            }
        } footer: {
            Button("Continue") {
                app.startServices()
                next()
            }
            .buttonStyle(.sotto(.primary, size: .large, fullWidth: true))
            .disabled(!granted)
            .keyboardShortcut(.defaultAction)
        }
        .animation(Motion.pick(Motion.soft), value: granted)
    }
}

struct PermissionCard: View {
    let symbol: String
    let title: String
    let granted: Bool
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 18))
                .frame(width: 44, height: 44)
                .background(granted ? Theme.success.opacity(0.15) : Theme.highlight, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .foregroundStyle(granted ? Theme.success : Theme.highlightInk)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Typo.headline).foregroundStyle(Theme.ink)
                Text(granted ? "Allowed" : "Required").font(Typo.caption).foregroundStyle(granted ? Theme.success : Theme.inkMuted)
            }
            Spacer()
            if granted {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 24)).foregroundStyle(Theme.success)
                    .transition(.scale.combined(with: .opacity))
            } else {
                Button(actionTitle, action: action).buttonStyle(.sotto(.accent))
            }
        }
        .padding(16)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.hairline))
        .animation(Motion.pick(Motion.bouncy), value: granted)
    }
}

// MARK: Shortcut + language

struct ShortcutStep: View {
    let next: () -> Void
    @Environment(AppState.self) private var app

    var body: some View {
        @Bindable var prefs = app.prefs
        StepScaffold(title: "Your talk key", subtitle: "Hold it to speak, let go to paste. Double-tap for hands-free.") {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 8) {
                    ForEach(Hotkey.allCases) { key in
                        HotkeyChip(key: key, selected: app.prefs.hotkey == key) {
                            withAnimation(Motion.pick(Motion.bouncy)) { app.setHotkey(key) }
                        }
                    }
                }
                if app.prefs.hotkey == .fn {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "info.circle")
                        Text("If fn opens emoji or dictation, set **System Settings → Keyboard → Press 🌐 key to → Do Nothing**.")
                    }
                    .font(Typo.caption).foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Language").font(Typo.headline).foregroundStyle(Theme.ink)
                    Picker("", selection: $prefs.language) {
                        ForEach(Preferences.languages, id: \.code) { Text($0.name).tag($0.code) }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 260)
                }
            }
        } footer: {
            Button("Continue", action: next)
                .buttonStyle(.sotto(.primary, size: .large, fullWidth: true))
                .keyboardShortcut(.defaultAction)
        }
    }
}

struct HotkeyChip: View {
    let key: Hotkey
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                ForEach(key.keycaps, id: \.self) { cap in
                    Text(cap).font(.system(size: 16, weight: .semibold, design: .rounded))
                }
            }
            .frame(minWidth: 66).frame(height: 58).padding(.horizontal, 10)
            .foregroundStyle(selected ? Theme.primaryInk : Theme.ink)
            .background(selected ? Theme.primaryFill : Theme.surface, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Theme.hairline))
            .shadow(color: .black.opacity(selected ? 0.14 : 0.04), radius: selected ? 8 : 2, y: selected ? 4 : 1)
            .offset(y: hovering && !selected ? -2 : 0)
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(Motion.pick(Motion.snappy)) { hovering = h } }
        .help(key.title)
    }
}

// MARK: Download

struct DownloadStep: View {
    let next: () -> Void
    @Environment(AppState.self) private var app

    var body: some View {
        let dl = app.downloader
        let tier = app.activeTier ?? ModelCatalog.light
        StepScaffold(title: app.isModelReady ? "Your model is ready" : "Downloading \(tier.name)",
                     subtitle: app.isModelReady ? "Everything lives on your Mac now. Let's try it."
                                                : "\(tier.speechName) + \(tier.languageName). After this, Sotto works fully offline.") {
            VStack(alignment: .leading, spacing: 12) {
                DownloadBar(progress: app.isModelReady ? 1 : dl.progress)
                HStack {
                    Text(statusText(dl, tier: tier)).font(Typo.caption).foregroundStyle(Theme.inkMuted).monospacedDigit()
                    Spacer()
                    if case .failed = dl.phase {
                        Button("Retry") { dl.retry() }.buttonStyle(.sotto(.secondary, size: .small))
                    }
                }
                if case .failed(let message) = dl.phase {
                    Text(message).font(Typo.caption).foregroundStyle(Brand.orange)
                }
            }
        } footer: {
            Button(app.isModelReady ? "Try it out" : "Waiting for download…", action: next)
                .buttonStyle(.sotto(.primary, size: .large, fullWidth: true))
                .disabled(!app.isModelReady)
                .keyboardShortcut(.defaultAction)
        }
        .onAppear { if !app.isModelReady && !dl.isActive { dl.start(tier) } }
    }

    private func statusText(_ dl: ModelDownloader, tier: ModelTier) -> String {
        if app.isModelReady { return "\(tier.sizeLabel) · Installed" }
        switch dl.phase {
        case .verifying: return "Verifying…"
        case .failed: return "Paused"
        default:
            let done = ByteCountFormatter.string(fromByteCount: dl.bytesDone, countStyle: .file)
            return "\(done) of \(tier.sizeLabel)" + (dl.etaText.map { " · \($0)" } ?? "")
        }
    }
}

struct DownloadBar: View {
    let progress: Double
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.surfaceSunk)
                Capsule()
                    .fill(LinearGradient(colors: [Brand.lavender, Color(hex: 0xB79CF2)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(8, geo.size.width * progress))
                    .overlay(alignment: .trailing) {
                        Circle().fill(.white).frame(width: 6, height: 6).padding(.trailing, 2)
                            .opacity(progress > 0.02 && progress < 1 ? 1 : 0)
                    }
            }
        }
        .frame(height: 10)
        .animation(Motion.soft, value: progress)
    }
}

// MARK: Practice

struct PracticeStep: View {
    let next: () -> Void
    @Environment(AppState.self) private var app
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        StepScaffold(title: "Give it a try", subtitle: nil) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 6) {
                    Text("Hold").foregroundStyle(Theme.inkMuted)
                    ForEach(app.prefs.hotkey.keycaps, id: \.self) { Keycap(text: $0) }
                    Text("and read this out, then let go:").foregroundStyle(Theme.inkMuted)
                }
                .font(.system(size: 15))
                Text("“Um, hey team, I'm running five, no, ten minutes late. Start without me.”")
                    .font(Typo.serif(24, italic: true))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                // A mock message composer: where the words land.
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        Circle().fill(Brand.lavender).frame(width: 22, height: 22)
                            .overlay(Text("#").font(.system(size: 11, weight: .bold)).foregroundStyle(Brand.forest))
                        Text("team-standup").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.ink)
                        Spacer()
                    }
                    .padding(12)
                    Divider().overlay(Theme.hairline)
                    ZStack(alignment: .topLeading) {
                        TextEditor(text: $text)
                            .font(.system(size: 15))
                            .scrollContentBackground(.hidden)
                            .focused($focused)
                            .padding(10)
                        if text.isEmpty {
                            Text("Message #team-standup").font(.system(size: 15)).foregroundStyle(Theme.inkFaint)
                                .padding(.horizontal, 15).padding(.vertical, 10)
                                .allowsHitTesting(false)
                        }
                    }
                    .frame(height: 96)
                }
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(focused ? Theme.ink : Theme.hairline))
                .animation(Motion.fade, value: focused)
                if !text.isEmpty {
                    Label("Fillers gone, correction applied. That's the magic.", systemImage: "sparkles")
                        .font(Typo.caption).foregroundStyle(Theme.highlightInk)
                        .transition(.opacity.combined(with: .offset(y: 6)))
                }
                if !app.permissions.accessibility {
                    Button("Or click to start and stop") { app.dictation.toggle() }
                        .buttonStyle(.sotto(.secondary, size: .small))
                }
            }
            .animation(Motion.pick(Motion.soft), value: text.isEmpty)
        } footer: {
            Button(text.isEmpty ? "Skip for now" : "Looks great", action: next)
                .buttonStyle(.sotto(text.isEmpty ? .secondary : .primary, size: .large, fullWidth: true))
        }
        .onAppear { focused = true }
    }
}

// MARK: Done

struct DoneStep: View {
    let finish: () -> Void
    @Environment(AppState.self) private var app
    var body: some View {
        StepScaffold(title: "You're all set\(app.prefs.firstName.isEmpty ? "." : ", \(app.prefs.firstName).")",
                     subtitle: "Sotto lives in your menu bar. Hold your key in any app and just speak.") {
            VStack(alignment: .leading, spacing: 12) {
                TipRow(keys: app.prefs.hotkey.keycaps, text: "Hold to dictate")
                TipRow(keys: app.prefs.hotkey.keycaps + app.prefs.hotkey.keycaps, text: "Double-tap for hands-free")
                TipRow(keys: app.prefs.hotkey.commandKeycaps, text: "Select text, hold, say how to change it")
                TipRow(keys: ["⌃", "⌘", "V"], text: "Paste your last dictation again")
                TipRow(keys: ["esc"], text: "Cancel anytime")
            }
        } footer: {
            Button("Start using Sotto", action: finish)
                .buttonStyle(.sotto(.accent, size: .large, fullWidth: true))
                .keyboardShortcut(.defaultAction)
        }
    }
}

struct TipRow: View {
    let keys: [String]
    let text: String
    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 3) { ForEach(Array(keys.enumerated()), id: \.offset) { Keycap(text: $0.element) } }
                .frame(minWidth: 96, alignment: .leading)
            Text(text).font(.system(size: 14)).foregroundStyle(Theme.ink)
        }
    }
}
