import SwiftUI

// MARK: Name

struct NameStep: View {
    let next: () -> Void
    @Environment(AppState.self) private var app
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var prefs = app.prefs
        StepScaffold(title: "First, what should we call you?", subtitle: "Sotto greets you by name, and always spells it right.") {
            TextField("Your name", text: $prefs.userName)
                .font(.system(size: 20, weight: .medium))
                .focused($focused)
                .onSubmit(continueIfValid)
                .sottoField(focused: focused, height: 54)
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

// MARK: Uses

struct UsesStep: View {
    let next: () -> Void
    @Environment(AppState.self) private var app

    private let options: [(String, String)] = [
        ("bubble.left.and.bubble.right", "Messages"), ("envelope", "Email"), ("sparkles", "Prompting AI"),
        ("chevron.left.forwardslash.chevron.right", "Coding"), ("doc.text", "Docs & notes"), ("lightbulb", "Capturing ideas"),
        ("person.2", "Meetings follow-up"), ("hand.raised", "Typing less"),
    ]

    var body: some View {
        StepScaffold(title: "What will you use Sotto for?", subtitle: "Pick any. Sotto tunes its style to match.") {
            FlowWrap(spacing: 8, lineSpacing: 8) {
                ForEach(options, id: \.1) { symbol, text in
                    Chip(symbol: symbol, text: text, selected: app.prefs.useCases.contains(text)) {
                        withAnimation(Motion.pick(Motion.pop)) {
                            if let i = app.prefs.useCases.firstIndex(of: text) { app.prefs.useCases.remove(at: i) }
                            else { app.prefs.useCases.append(text) }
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

private struct Chip: View {
    let symbol: String
    let text: String
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: selected ? "checkmark" : symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                Text(text).font(.system(size: 13.5, weight: .medium))
            }
            .foregroundStyle(selected ? .white : Theme.ink)
            .padding(.horizontal, 15).frame(height: 38)
            .background(selected ? Brand.ink : (hovering ? Theme.surfaceMuted : Theme.surface), in: Capsule())
            .overlay(Capsule().strokeBorder(selected ? .clear : Theme.lineStrong.opacity(0.8)))
            .shadow(color: selected ? Brand.ink.opacity(0.25) : .black.opacity(0.03), radius: selected ? 6 : 1, y: selected ? 3 : 1)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .pressable(false, hovering: hovering)
        .onHover { hovering = $0 }
    }
}

// MARK: Engine

struct EngineStep: View {
    let next: () -> Void
    @Environment(AppState.self) private var app
    @State private var showKey = false
    @State private var key = Keychain.get("openai-key") ?? Keychain.get("groq-key") ?? ""
    @State private var keyError: String?
    @State private var checking = false
    @FocusState private var keyFocused: Bool

    private var usingKey: Bool { app.prefs.engineMode == .byok || app.prefs.engineMode == .openai }

    private var cloudLive: Bool { app.cloud.isReachable == true }

    private var recommended: EngineMode {
        if !cloudLive { return .local }
        return app.hardware.isAppleSilicon && app.hardware.memoryGB >= 16 ? .local : .cloud
    }

    var body: some View {
        StepScaffold(title: "Where should Sotto think?", subtitle: "Choose how your voice becomes text. You can switch any time.") {
            VStack(spacing: 10) {
                EngineOption(mode: .local, selected: app.prefs.engineMode == .local, recommended: recommended == .local,
                             detail: "Private and offline, free forever. One-time download.", available: true) { select(.local) }
                EngineOption(mode: .cloud, selected: app.prefs.engineMode == .cloud, recommended: recommended == .cloud,
                             detail: cloudLive ? "Instant setup, smartest rewriting. 2,000 free words a week." : "Instant setup and smartest rewriting. Opening soon.",
                             available: cloudLive) { select(.cloud) }
                VStack(alignment: .leading, spacing: 10) {
                    Button {
                        withAnimation(Motion.pick(Motion.glide)) { showKey.toggle() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: usingKey ? "checkmark.circle.fill" : "key")
                            Text(usingKey ? "Using your \(app.prefs.engineMode == .openai ? "OpenAI" : "Groq") API key" : "Or use your own OpenAI or Groq API key")
                            Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(showKey ? 180 : 0))
                        }
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(usingKey ? Theme.ink : Theme.ink2)
                    }
                    .buttonStyle(.plain)
                    if showKey {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                SecureField("sk-… (OpenAI) or gsk_… (Groq)", text: $key)
                                    .font(.system(size: 12.5, design: .monospaced))
                                    .focused($keyFocused)
                                    .sottoField(focused: keyFocused)
                                Button {
                                    useKey()
                                } label: {
                                    HStack(spacing: 6) { if checking { ProgressView().controlSize(.mini) }; Text("Use key") }
                                }
                                .buttonStyle(.sotto(.secondary))
                                .disabled(!(key.hasPrefix("gsk_") || key.hasPrefix("sk-")) || checking)
                            }
                            Text(keyError ?? "OpenAI is the most accurate, especially with accents. Groq has a free tier.")
                                .font(Typo.caption).foregroundStyle(keyError == nil ? Theme.ink3 : Theme.danger)
                        }
                        .transition(.opacity.combined(with: .offset(y: -6)))
                    }
                }
                .padding(.top, 8).padding(.leading, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } footer: {
            Button("Continue", action: next)
                .buttonStyle(.sotto(.primary, size: .large, fullWidth: true))
                .keyboardShortcut(.defaultAction)
        }
        .onAppear {
            showKey = usingKey
            Task {
                await app.cloud.refresh()
                if !cloudLive, app.prefs.engineMode == .cloud { select(.local) }
            }
        }
    }

    private func select(_ mode: EngineMode) {
        withAnimation(Motion.pick(Motion.morph)) { app.prefs.engineMode = mode }
        if mode == .cloud { Task { await app.cloud.refresh() } }
    }

    private func useKey() {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        keyError = nil
        if k.hasPrefix("gsk_") {
            Keychain.set(k, for: "groq-key")
            select(.byok)
            return
        }
        checking = true
        Task {
            keyError = await OpenAIModels.discover(key: k)
            checking = false
            if keyError == nil {
                Keychain.set(k, for: "openai-key")
                select(.openai)
            }
        }
    }
}

private struct EngineOption: View {
    let mode: EngineMode
    let selected: Bool
    let recommended: Bool
    let detail: String
    var available = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: mode == .cloud ? "cloud" : "laptopcomputer")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(selected ? Theme.ink : Theme.ink2)
                    .frame(width: 42, height: 42)
                    .background(selected ? Brand.sunWash : Theme.surfaceMuted, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(mode.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                        if !available { Badge(text: "Coming soon", fill: Theme.surfaceMuted, ink: Theme.ink2) }
                        else if recommended { Badge(text: "Best for this Mac") }
                    }
                    Text(detail).font(Typo.caption).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                CheckCircle(selected: selected)
            }
            .padding(14)
            .optionCard(selected: selected)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale(scale: 0.985))
        .disabled(!available)
        .opacity(available ? 1 : 0.6)
    }
}

// MARK: Model (local)

struct ModelStep: View {
    let next: () -> Void
    @Environment(AppState.self) private var app
    @State private var choice: ModelTier.ID?

    var body: some View {
        StepScaffold(title: "Pick your on-device model",
                     subtitle: "Matched to your \(app.hardware.shortChip). It downloads once and stays on this Mac.") {
            VStack(spacing: 8) {
                ForEach(ModelCatalog.all) { tier in
                    let selected = (choice ?? app.recommendation.tier) == tier.id
                    Button { withAnimation(Motion.pick(Motion.pop)) { choice = tier.id } } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 8) {
                                    Text(tier.name).font(.system(size: 14.5, weight: .semibold)).foregroundStyle(Theme.ink)
                                    if tier.id == app.recommendation.tier { Badge(text: "Best for this Mac") }
                                }
                                Text(tier.tagline).font(Typo.caption).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            Text(tier.sizeLabel).font(Typo.caption).foregroundStyle(Theme.ink3).monospacedDigit()
                            CheckCircle(selected: selected)
                        }
                        .padding(14)
                        .optionCard(selected: selected, radius: 14)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressScale(scale: 0.985))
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

// MARK: Permissions

struct PermissionsStep: View {
    let next: () -> Void
    @Environment(AppState.self) private var app
    var body: some View {
        let mic = app.permissions.microphone == .authorized
        let ax = app.permissions.accessibility
        StepScaffold(title: "Two quick permissions", subtitle: "Sotto only listens while you hold your key, and only types where your cursor is.") {
            VStack(spacing: 10) {
                PermissionRow(number: 1, symbol: "mic.fill", title: "Microphone", detail: "To hear you while you hold your key",
                              granted: mic, actionTitle: app.permissions.microphone == .notDetermined ? "Allow" : "Open Settings") {
                    Task { await app.permissions.requestMicrophone() }
                }
                PermissionRow(number: 2, symbol: "accessibility", title: "Accessibility", detail: "To notice your shortcut and paste into any app",
                              granted: ax, actionTitle: "Open Settings") {
                    app.permissions.requestAccessibility()
                }
                if !ax {
                    if app.permissions.accessibilitySeemsStuck {
                        StuckHint { app.permissions.repairAccessibility() }
                            .transition(.opacity.combined(with: .offset(y: -6)))
                    } else {
                        Text("In System Settings, switch on **Sotto**, then come back. Sotto notices automatically.")
                            .font(Typo.caption).foregroundStyle(Theme.ink2)
                            .padding(.top, 4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        } footer: {
            Button("Continue") {
                app.startServices()
                next()
            }
            .buttonStyle(.sotto(.primary, size: .large, fullWidth: true))
            .disabled(!(mic && ax))
            .keyboardShortcut(.defaultAction)
        }
        .animation(Motion.pick(Motion.glide), value: ax)
        .animation(Motion.pick(Motion.glide), value: app.permissions.accessibilitySeemsStuck)
    }
}

/// Shown when Sotto is switched on in System Settings but macOS still doesn't trust it
/// (a leftover entry from an older copy of the app).
private struct StuckHint: View {
    let repair: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 13)).foregroundStyle(Color(hex: 0xE59A1A))
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 8) {
                Text("Already switched on? macOS may be holding an old copy of Sotto.")
                    .font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Fix it in one click: Sotto clears the old entry and asks again. Then switch it on once more.")
                    .font(Typo.caption).foregroundStyle(Theme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Fix permission", action: repair).buttonStyle(.sotto(.dark, size: .small))
            }
        }
        .padding(14)
        .background(Color(hex: 0xFFF8EA), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color(hex: 0xF5E2B8)))
    }
}

private struct PermissionRow: View {
    let number: Int
    let symbol: String
    let title: String
    let detail: String
    let granted: Bool
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(granted ? Theme.successWash : Brand.sunWash)
                Image(systemName: granted ? "checkmark" : symbol)
                    .font(.system(size: granted ? 14 : 15, weight: .semibold))
                    .foregroundStyle(granted ? Theme.success : Theme.ink)
                    .contentTransition(.symbolEffect(.replace))
            }
            .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Typo.headline).foregroundStyle(Theme.ink)
                Text(granted ? "Allowed" : detail).font(Typo.caption).foregroundStyle(granted ? Theme.success : Theme.ink2)
            }
            Spacer()
            if !granted {
                Button(actionTitle, action: action).buttonStyle(.sotto(.primary, size: .small))
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .padding(14)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(granted ? Theme.success.opacity(0.35) : Theme.line))
        .elevation(granted ? 0 : 1)
        .animation(Motion.pick(Motion.morph), value: granted)
    }
}

// MARK: Shortcut

struct ShortcutStep: View {
    let next: () -> Void
    @Environment(AppState.self) private var app

    var body: some View {
        @Bindable var prefs = app.prefs
        StepScaffold(title: "Your talk key", subtitle: "Hold it, speak, let go. Click the field to change it to anything you like.") {
            VStack(alignment: .leading, spacing: 14) {
                RowGroup {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Push to talk").font(Typo.bodyMedium).foregroundStyle(Theme.ink)
                        ShortcutField(action: .pushToTalk, combo: app.prefs.shortcuts.primary(.pushToTalk), canDelete: false, width: nil) { combo in
                            guard let combo else { return }
                            var s = app.prefs.shortcuts
                            s.bindings[.pushToTalk] = [combo] + s.combos(.pushToTalk).dropFirst()
                            app.updateShortcuts(s)
                        }
                    }
                    .padding(.vertical, 14)
                    RowDivider()
                    SettingRow(title: "Double-tap for hands-free", detail: "Tap twice, talk freely, tap again") {
                        SottoSwitch(isOn: Binding(get: { app.prefs.shortcuts.doubleTapHandsFree },
                                                  set: { v in var s = app.prefs.shortcuts; s.doubleTapHandsFree = v; app.updateShortcuts(s) }))
                    }
                }
                if app.prefs.shortcuts.primary(.pushToTalk) == .fn {
                    Label {
                        Text("If fn opens the emoji picker, set **System Settings → Keyboard → Press 🌐 key to → Do Nothing**.")
                    } icon: { Image(systemName: "info.circle") }
                    .font(Typo.caption).foregroundStyle(Theme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 10) {
                    Text("Language").font(Typo.bodyMedium).foregroundStyle(Theme.ink)
                    Spacer()
                    Picker("", selection: $prefs.language) {
                        ForEach(Preferences.languages, id: \.code) { Text($0.name).tag($0.code) }
                    }
                    .labelsHidden().frame(width: 220)
                }
                .padding(.horizontal, 4)
            }
        } footer: {
            Button("Continue", action: next)
                .buttonStyle(.sotto(.primary, size: .large, fullWidth: true))
                .keyboardShortcut(.defaultAction)
        }
    }
}

// MARK: Download

struct DownloadStep: View {
    let next: () -> Void
    @Environment(AppState.self) private var app

    var body: some View {
        let dl = app.downloader
        let tier = app.activeTier ?? ModelCatalog.light
        let progress = app.isModelReady ? 1 : dl.progress
        StepScaffold(title: app.isModelReady ? "Your model is ready" : "Downloading \(tier.name)",
                     subtitle: app.isModelReady ? "Everything lives on this Mac now." : "\(tier.modelsLabel). After this, Sotto works fully offline.") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(Int(progress * 100))%").font(.system(size: 48, weight: .semibold)).tracking(-1.2).foregroundStyle(Theme.ink)
                        .contentTransition(.numericText(value: progress))
                    Spacer()
                    Text(statusText(dl, tier: tier)).font(Typo.caption).foregroundStyle(Theme.ink2).monospacedDigit()
                }
                ProgressLine(progress: progress)
                if case .failed(let message) = dl.phase {
                    HStack {
                        Text(message).font(Typo.caption).foregroundStyle(Theme.danger)
                        Spacer()
                        Button("Retry") { dl.retry() }.buttonStyle(.sotto(.secondary, size: .small))
                    }
                }
            }
            .animation(Motion.pick(Motion.glide), value: progress)
        } footer: {
            Button(app.isModelReady ? "Continue" : "Downloading…", action: next)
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

struct ProgressLine: View {
    let progress: Double
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.surfaceHover)
                Capsule()
                    .fill(LinearGradient(colors: [Color(hex: 0x52C07D), Brand.leaf], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(6, geo.size.width * progress))
            }
        }
        .frame(height: 6)
        .animation(Motion.pick(Motion.glide), value: progress)
    }
}

// MARK: Practice

struct PracticeStep: View {
    let next: () -> Void
    @Environment(AppState.self) private var app
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        StepScaffold(title: "Now you try", subtitle: nil) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 6) {
                    Text("Hold").foregroundStyle(Theme.ink2)
                    KeysView(keys: app.prefs.talkKeys)
                    Text("and read this aloud:").foregroundStyle(Theme.ink2)
                }
                .font(.system(size: 14))
                Text("“Um, hey team, I'm running five, no, ten minutes late. Start without me.”")
                    .font(.system(size: 19, weight: .medium))
                    .lineSpacing(3)
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $text)
                        .font(.system(size: 14.5))
                        .scrollContentBackground(.hidden)
                        .focused($focused)
                        .padding(8)
                    if text.isEmpty {
                        Text("Your words land here…").font(.system(size: 14.5)).foregroundStyle(Theme.ink3)
                            .padding(.horizontal, 13).padding(.vertical, 8)
                            .allowsHitTesting(false)
                    }
                }
                .frame(height: 100)
                .sottoField(focused: focused)
                if !text.isEmpty {
                    Label("Filler gone, correction applied. That's Sotto.", systemImage: "sparkles")
                        .font(Typo.caption).foregroundStyle(Theme.ink)
                        .transition(.opacity.combined(with: .offset(y: 6)))
                }
            }
            .animation(Motion.pick(Motion.glide), value: text.isEmpty)
        } footer: {
            Button(text.isEmpty ? "Skip for now" : "Continue", action: next)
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
                     subtitle: "Sotto lives in your menu bar. Here's everything you need:") {
            RowGroup {
                TipLine(keys: app.prefs.talkKeys, text: "Hold to dictate")
                RowDivider()
                TipLine(keys: app.prefs.talkKeys + ["×2"], text: "Double-tap for hands-free")
                RowDivider()
                TipLine(keys: app.prefs.shortcuts.glyphs(.commandMode), text: "Edit selected text by voice")
                RowDivider()
                TipLine(keys: app.prefs.shortcuts.glyphs(.pasteLast), text: "Paste last dictation")
                RowDivider()
                TipLine(keys: app.prefs.shortcuts.glyphs(.cancel), text: "Cancel (and undo the cancel)")
            }
        } footer: {
            Button("Start using Sotto", action: finish)
                .buttonStyle(.sotto(.primary, size: .large, fullWidth: true))
                .keyboardShortcut(.defaultAction)
        }
    }
}

struct TipLine: View {
    let keys: [String]
    let text: String
    var body: some View {
        HStack {
            Text(text).font(Typo.body).foregroundStyle(Theme.ink)
            Spacer()
            KeysView(keys: keys)
        }
        .padding(.vertical, 10)
    }
}
