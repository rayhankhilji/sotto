import SwiftUI

// MARK: Welcome / intro

struct WelcomeStep: View {
    let next: () -> Void
    @State private var visible = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer()
            Wordmark(size: 72, animated: true).entrance(0, visible: visible)
            Text("THINK    SPEAK    DO")
                .font(.system(size: 12, weight: .semibold))
                .tracking(3)
                .foregroundStyle(Theme.inkMuted)
                .padding(.top, 10)
                .entrance(1, visible: visible)
            Text("Talk naturally and Sotto writes it for you, in every app. Private, on-device, and free forever.")
                .font(.system(size: 16))
                .foregroundStyle(Theme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 28)
                .entrance(2, visible: visible)
            Spacer()
            Button("Get started", action: next)
                .buttonStyle(.sotto(.primary, size: .large))
                .keyboardShortcut(.defaultAction)
                .entrance(3, visible: visible)
            HStack(spacing: 6) {
                Image(systemName: "lock.fill").font(.system(size: 10))
                Text("No account. No paywall. Nothing leaves your Mac.")
            }
            .font(Typo.caption).foregroundStyle(Theme.inkFaint)
            .padding(.top, 14)
            .entrance(4, visible: visible)
        }
        .modifier(AppearFlag(visible: $visible))
    }
}

struct IntroStep: View {
    let next: () -> Void
    var body: some View {
        StepScaffold(title: "Let's set up Sotto", subtitle: "This only takes a moment.") {
            VStack(alignment: .leading, spacing: 14) {
                IntroRow(symbol: "person.crop.circle", text: "Tell us a little about you")
                IntroRow(symbol: "cpu", text: "Pick a model that fits your Mac")
                IntroRow(symbol: "hand.raised", text: "Allow microphone & accessibility")
                IntroRow(symbol: "keyboard", text: "Choose your shortcut and try it")
            }
        } footer: {
            Button("Set up", action: next).buttonStyle(.sotto(.lavender, size: .large, fullWidth: true))
                .keyboardShortcut(.defaultAction)
        }
    }
}

private struct IntroRow: View {
    let symbol: String
    let text: String
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 14)).frame(width: 30, height: 30)
                .background(Theme.highlight, in: RoundedRectangle(cornerRadius: 9))
                .foregroundStyle(Theme.highlightInk)
            Text(text).font(.system(size: 14.5)).foregroundStyle(Theme.ink)
        }
    }
}

// MARK: Name

struct NameStep: View {
    let next: () -> Void
    @Environment(AppState.self) private var app
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var prefs = app.prefs
        StepScaffold(title: "What should we call you?", subtitle: "Sotto uses your name to greet you and spell it right.") {
            TextField("Your name", text: $prefs.userName)
                .textFieldStyle(.plain)
                .font(.system(size: 18))
                .padding(.horizontal, 16).frame(height: 52)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radiusM))
                .overlay(RoundedRectangle(cornerRadius: Theme.radiusM).strokeBorder(focused ? Theme.ink : Theme.hairline, lineWidth: focused ? 1.5 : 1))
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
        ("doc.text", "I write a lot of docs and notes"),
        ("hand.raised", "Typing is tiring or painful for me"),
    ]

    var body: some View {
        StepScaffold(title: "Which of these do you resonate with?", subtitle: "Select all that apply.") {
            VStack(spacing: 8) {
                ForEach(options, id: \.1) { symbol, text in
                    ChoiceRow(symbol: symbol, text: text, selected: app.prefs.useCases.contains(text)) {
                        withAnimation(Motion.pick(Motion.snappy)) {
                            if let i = app.prefs.useCases.firstIndex(of: text) { app.prefs.useCases.remove(at: i) }
                            else { app.prefs.useCases.append(text) }
                        }
                    }
                }
            }
        } footer: {
            Button(app.prefs.useCases.isEmpty ? "Skip" : "Next", action: next)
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
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(selected ? Theme.highlightInk : Theme.inkFaint)
                    .contentTransition(.symbolEffect(.replace))
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 16).frame(height: 48)
            .background(selected ? Theme.highlight : (hovering ? Theme.surface : Theme.surface.opacity(0.6)),
                        in: RoundedRectangle(cornerRadius: Theme.radiusM, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusM, style: .continuous)
                .strokeBorder(selected ? Theme.highlightInk.opacity(0.6) : Theme.hairline, lineWidth: selected ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: Model choice

struct ModelStep: View {
    let next: () -> Void
    @Environment(AppState.self) private var app
    @State private var choice: ModelTier.ID?

    var body: some View {
        StepScaffold(title: "Pick your model",
                     subtitle: "Everything runs on your Mac: no cloud, no account. We download it once and it's yours.") {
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
            VStack(alignment: .leading, spacing: 10) {
                Button("Download \(ModelCatalog.tier(choice ?? app.recommendation.tier).name)") {
                    app.selectTier(choice ?? app.recommendation.tier)
                    next()
                }
                .buttonStyle(.sotto(.primary, size: .large, fullWidth: true))
                .keyboardShortcut(.defaultAction)
                Text("Downloads in the background while you finish setup. You can switch anytime in Settings.")
                    .font(Typo.caption).foregroundStyle(Theme.inkFaint)
            }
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
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(tier.name).font(Typo.title(17)).foregroundStyle(Theme.ink)
                    if recommended { Badge(text: "Recommended for your Mac", fill: Brand.orange, ink: .white) }
                    if !fits { Badge(text: "May be slow", fill: Theme.surfaceSunk, ink: Theme.inkMuted) }
                    Spacer()
                    Text(tier.sizeLabel).font(Typo.caption).foregroundStyle(Theme.inkMuted).monospacedDigit()
                }
                Text(reason ?? tier.tagline).font(Typo.caption).foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 18) {
                    Meter(label: "Speed", value: tier.speed)
                    Meter(label: "Accuracy", value: tier.quality)
                    Spacer()
                    Text("\(tier.speechName) · \(tier.languageName)").font(.system(size: 10.5)).foregroundStyle(Theme.inkFaint)
                }
                .padding(.top, 2)
            }
            .padding(14)
            .background(selected ? Theme.highlight : Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radiusL, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusL, style: .continuous)
                .strokeBorder(selected ? Theme.ink : (hovering ? Theme.inkFaint : Theme.hairline), lineWidth: selected ? 1.5 : 1))
            .scaleEffect(selected ? 1 : (hovering ? 1.005 : 1))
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
        StepScaffold(title: "Let Sotto hear you",
                     subtitle: "Sotto only listens while you hold your shortcut. Audio is transcribed on this Mac and never stored or sent anywhere.") {
            PermissionCard(symbol: "mic.fill", title: "Microphone", granted: granted,
                           actionTitle: app.permissions.microphone == .notDetermined ? "Allow" : "Open Settings") {
                Task { await app.permissions.requestMicrophone() }
            }
        } footer: {
            Button("Continue", action: next)
                .buttonStyle(.sotto(.primary, size: .large, fullWidth: true))
                .disabled(!granted)
                .keyboardShortcut(.defaultAction)
        }
    }
}

struct AccessibilityStep: View {
    let next: () -> Void
    @Environment(AppState.self) private var app
    var body: some View {
        let granted = app.permissions.accessibility
        StepScaffold(title: "Let Sotto type for you",
                     subtitle: "Accessibility lets Sotto notice your shortcut and paste text where your cursor is, in any app.") {
            VStack(alignment: .leading, spacing: 14) {
                PermissionCard(symbol: "accessibility", title: "Accessibility", granted: granted, actionTitle: "Open Settings") {
                    app.permissions.requestAccessibility()
                }
                if !granted {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Click **Open Settings**", systemImage: "1.circle")
                        Label("Turn on **Sotto** in the list", systemImage: "2.circle")
                        Label("Come back here, we'll notice", systemImage: "3.circle")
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
                .frame(width: 42, height: 42)
                .background(granted ? Theme.success.opacity(0.15) : Theme.highlight, in: RoundedRectangle(cornerRadius: 12))
                .foregroundStyle(granted ? Theme.success : Theme.highlightInk)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Typo.headline).foregroundStyle(Theme.ink)
                Text(granted ? "Allowed" : "Required").font(Typo.caption).foregroundStyle(granted ? Theme.success : Theme.inkMuted)
            }
            Spacer()
            if granted {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 22)).foregroundStyle(Theme.success)
                    .transition(.scale.combined(with: .opacity))
            } else {
                Button(actionTitle, action: action).buttonStyle(.sotto(.accent))
            }
        }
        .padding(16)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radiusL, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusL, style: .continuous).strokeBorder(Theme.hairline))
        .animation(Motion.pick(Motion.bouncy), value: granted)
    }
}

// MARK: Shortcut + language

struct ShortcutStep: View {
    let next: () -> Void
    @Environment(AppState.self) private var app

    var body: some View {
        @Bindable var prefs = app.prefs
        StepScaffold(title: "Your shortcut", subtitle: "Hold it to talk, let go to paste. Double-tap for hands-free.") {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 8) {
                    ForEach(Hotkey.allCases) { key in
                        HotkeyChip(key: key, selected: app.prefs.hotkey == key) {
                            withAnimation(Motion.pick(Motion.snappy)) { app.setHotkey(key) }
                        }
                    }
                }
                if app.prefs.hotkey == .fn {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "info.circle")
                        Text("If pressing fn opens emoji or dictation, set **System Settings → Keyboard → Press 🌐 key to** “Do Nothing”.")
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
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                ForEach(key.keycaps, id: \.self) { cap in
                    Text(cap).font(.system(size: 15, weight: .semibold, design: .rounded))
                }
            }
            .frame(minWidth: 64).frame(height: 56).padding(.horizontal, 10)
            .foregroundStyle(selected ? Theme.primaryInk : Theme.ink)
            .background(selected ? Theme.primaryFill : Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hairline))
            .shadow(color: .black.opacity(selected ? 0.12 : 0), radius: 6, y: 3)
        }
        .buttonStyle(.plain)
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
                     subtitle: app.isModelReady ? "Everything's on your Mac now. Let's try it." : "\(tier.speechName) + \(tier.languageName). After this, Sotto works fully offline.") {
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
    @State private var shimmer = false
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.surfaceSunk)
                Capsule()
                    .fill(LinearGradient(colors: [Brand.lavender, Brand.orange.opacity(0.85)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(10, geo.size.width * progress))
                    .overlay(
                        Capsule().fill(.white.opacity(0.35))
                            .frame(width: 40)
                            .offset(x: shimmer ? geo.size.width * progress : -40)
                            .mask(Capsule())
                    , alignment: .leading)
                    .clipShape(Capsule())
            }
        }
        .frame(height: 10)
        .animation(Motion.soft, value: progress)
        .onAppear {
            withAnimation(.linear(duration: 1.6).repeatForever(autoreverses: false)) { shimmer = true }
        }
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
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 6) {
                    Text("Hold").foregroundStyle(Theme.inkMuted)
                    ForEach(app.prefs.hotkey.keycaps, id: \.self) { Keycap(text: $0) }
                    Text("and say something, then let go.").foregroundStyle(Theme.inkMuted)
                }
                .font(.system(size: 15))
                Text("“Hey team, I'm running five minutes late, start without me.”")
                    .font(Typo.hand(26))
                    .foregroundStyle(Theme.ink)
                    .padding(.vertical, 4)
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $text)
                        .font(.system(size: 15))
                        .scrollContentBackground(.hidden)
                        .focused($focused)
                        .padding(10)
                    if text.isEmpty {
                        Text("Your words appear here…").font(.system(size: 15)).foregroundStyle(Theme.inkFaint)
                            .padding(.horizontal, 15).padding(.vertical, 10)
                            .allowsHitTesting(false)
                    }
                }
                .frame(height: 130)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radiusM))
                .overlay(RoundedRectangle(cornerRadius: Theme.radiusM).strokeBorder(focused ? Theme.ink : Theme.hairline))
                if !app.permissions.accessibility {
                    Button("Or click to start / stop") { app.dictation.toggle() }
                        .buttonStyle(.sotto(.secondary, size: .small))
                }
            }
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
        StepScaffold(title: "You're all set\(app.prefs.firstName.isEmpty ? "" : ", \(app.prefs.firstName)")",
                     subtitle: "Sotto lives in your menu bar. Hold your shortcut in any app (Slack, Mail, Notes, your editor) and just speak.") {
            VStack(alignment: .leading, spacing: 12) {
                TipRow(keys: app.prefs.hotkey.keycaps, text: "Hold to dictate")
                TipRow(keys: app.prefs.hotkey.keycaps + app.prefs.hotkey.keycaps, text: "Double-tap for hands-free")
                TipRow(keys: app.prefs.hotkey.commandKeycaps, text: "Select text, hold, and say how to change it")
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
                .frame(minWidth: 90, alignment: .leading)
            Text(text).font(.system(size: 14)).foregroundStyle(Theme.ink)
        }
    }
}
