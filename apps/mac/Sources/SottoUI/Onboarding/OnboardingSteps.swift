import AppKit
import SottoKit
import SwiftUI

// MARK: Welcome

/// What Sotto does, in one example (ONBOARDING.md §3.1): what you say, typed in word by word, then the first
/// lines of the prompt Claude Code gets, blurring in once.
struct WelcomeExample: View {
    var still = false
    @State private var words = 0
    @State private var promptShown = false

    static let utterance = "ok so the jump feels floaty, like make it snappier and maybe let me jump a bit after I run off a ledge"
    static let lines = [
        "Tighten the platformer's jump so it feels snappy:",
        "- Raise gravity on the way down; keep the apex short.",
        "- Add 100 ms of coyote time after leaving a ledge.",
    ]

    var body: some View {
        let all = Self.utterance.split(separator: " ")
        let shown = still ? all.count : words
        StageCard(height: OnboardingLayout.welcomeStage) {
            Text("YOU SAY").font(Theme.font(.caption)).foregroundStyle(Theme.textTertiary)
            // Laid out at its full length, so typing in never reflows the card.
            ZStack(alignment: .topLeading) {
                Text("“\(Self.utterance)”").hidden()
                Text("“\(all.prefix(shown).joined(separator: " "))\(shown == all.count ? "”" : "")")
            }
            .textStyle(.body)
            .foregroundStyle(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, Theme.Space.pt6)
            Theme.line.frame(height: Theme.hairline).padding(.vertical, Theme.Space.pt16)
            HStack(spacing: Theme.Space.pt6) {
                BrandIcon(agent: .claudeCode, size: 16)
                Text("CLAUDE CODE GETS").font(Theme.font(.caption)).foregroundStyle(Theme.textTertiary)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(Self.lines.enumerated()), id: \.offset) { i, line in
                    Text(Self.marked(line))
                        .textStyle(.body)
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.9)
                        .reveal(still || promptShown, group: i)
                }
            }
            .padding(.top, Theme.Space.pt6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("You say: \(Self.utterance). Claude Code gets: \(Self.lines.joined(separator: " "))")
        .task {
            guard !still, words == 0 else { return }
            for i in 1...all.count {
                try? await Task.sleep(for: .milliseconds(40))
                guard !Task.isCancelled else { return }
                words = i
            }
            promptShown = true
        }
    }

    /// The terms Sotto added, underlined in the accent (SPEC §3.5).
    static func marked(_ line: String) -> AttributedString {
        var text = AttributedString(line)
        if let range = text.range(of: "coyote time") {
            text[range].underlineStyle = Text.LineStyle(pattern: .solid, color: Theme.accent)
        }
        return text
    }
}

// MARK: Microphone and speech

struct MicrophoneStage: View {
    let model: AppModel

    var body: some View {
        StageCard {
            PermissionHeader(icon: .microphone, title: "Microphone", reason: "To hear you while you hold \(model.settings.hotkey.label)", chip: chip)
            LevelMeter(level: model.microphone == .allowed ? model.onboardingLevel : 0)
                .padding(.top, Theme.Space.pt20)
            ZStack(alignment: .leading) {
                Text(line).id(line).transition(.swap(false))
            }
            .textStyle(.meta)
            .foregroundStyle(Theme.textSecondary)
            .lineLimit(1)
            .frame(height: 16)
            .padding(.top, Theme.Space.pt8)
            Spacer(minLength: 0)
            Text("You can change this in System Settings › Privacy & Security › Microphone.")
                .textStyle(.meta)
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .animation(Motion.settle(false), value: line)
    }

    private var chip: StatusChip.Kind {
        switch model.microphone {
        case .allowed: .allowed
        case .notRequested: model.microphoneAsking ? .waiting : .needsYou
        case .waiting: .needsYou
        }
    }

    private var line: String {
        switch model.microphone {
        case .allowed: model.onboardingHeard ? "Sotto hears you." : "Say something. The bar should move."
        case .notRequested: model.microphoneAsking ? "Choose Allow in the dialog." : "The bar moves when Sotto hears you."
        case .waiting: "macOS has the microphone turned off for Sotto."
        }
    }
}

struct SpeechStage: View {
    let model: AppModel

    var body: some View {
        StageCard {
            PermissionHeader(icon: .dictation, title: "Speech Recognition", reason: "To turn what you say into words", chip: chip)
            Text(line)
                .textStyle(.meta)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, Theme.Space.pt20)
            Spacer(minLength: 0)
            Text("You can change this in System Settings › Privacy & Security › Speech Recognition.")
                .textStyle(.meta)
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var chip: StatusChip.Kind {
        switch model.speech {
        case .allowed: .allowed
        case .notRequested: model.speechAsking ? .waiting : .needsYou
        case .waiting: .needsYou
        }
    }

    private var line: String {
        switch model.speech {
        case .waiting: "macOS has speech recognition turned off for Sotto."
        case .notRequested where model.speechAsking: "Choose Allow in the dialog."
        default: "Sotto uses on-device recognition. Nothing you say is sent to Apple."
        }
    }
}

// MARK: Accessibility

/// The how-to and the list diagram; Waiting loops the diagram's switch; Stale (12 s in Waiting, or back from
/// System Settings still untrusted) offers the reset; Allowed collapses to one line (ONBOARDING.md §3.4).
struct AccessibilityStage: View {
    @Bindable var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let staleAfter: Duration = .seconds(12)

    var body: some View {
        StageCard {
            PermissionHeader(icon: .insert, title: "Accessibility", reason: "To type into your apps", chip: chip)
            ZStack(alignment: .topLeading) {
                switch phase {
                case .allowed:
                    Text("Sotto can type for you.")
                        .textStyle(.body)
                        .foregroundStyle(Theme.text)
                        .transition(.blurIn(reduceMotion))
                case .stale:
                    stale.transition(.blurIn(reduceMotion))
                case .howTo:
                    VStack(alignment: .leading, spacing: 0) {
                        HowToRow(number: 1, text: "Open Accessibility settings.", done: model.accessibility == .waiting)
                        HowToRow(number: 2, text: "Drag Sotto into the list, or switch it on.")
                        AccessibilityDiagram(looping: model.accessibility == .waiting, on: false)
                            .padding(.leading, Theme.Space.pt32)
                    }
                    .transition(.blurIn(reduceMotion))
                }
            }
            .padding(.top, Theme.Space.pt8)
        }
        .animation(Motion.morph(reduceMotion), value: phase)
        .task(id: model.accessibility == .waiting && !model.accessibilityStuck) {
            guard model.accessibility == .waiting, !model.accessibilityStuck else { return }
            try? await Task.sleep(for: Self.staleAfter)
            guard !Task.isCancelled, model.accessibility == .waiting else { return }
            model.accessibilityStuck = true
        }
    }

    enum Phase: Equatable { case howTo, stale, allowed }

    private var phase: Phase {
        if model.accessibility == .allowed { return .allowed }
        return model.accessibility == .waiting && model.accessibilityStuck ? .stale : .howTo
    }

    private var chip: StatusChip.Kind {
        switch model.accessibility {
        case .allowed: .allowed
        case .notRequested: .needsYou
        case .waiting: model.accessibilityStuck ? .needsYou : .waiting
        }
    }

    private var stale: some View {
        HStack(alignment: .top, spacing: Theme.Space.pt12) {
            Image(systemName: "info.circle")
                .font(Theme.font(.body))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: Theme.Space.pt4) {
                Text("Switched on and still waiting?").textStyle(.body, weight: .semibold).foregroundStyle(Theme.text)
                Text("macOS can keep the switch for an older copy of Sotto. Reset removes Sotto from the list and asks again.")
                    .textStyle(.label)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Theme.Space.pt16) {
                    Button("Reset and ask again") { model.actions.resetAccessibility() }
                        .buttonStyle(SottoButtonStyle(.secondary))
                    // Some Macs only see a new grant after the app starts again.
                    Button("Restart Sotto") { model.actions.relaunch() }
                        .buttonStyle(SottoButtonStyle(.tertiary))
                }
                .fixedSize()
                .padding(.top, Theme.Space.pt12)
            }
        }
        .padding(.top, Theme.Space.pt12)
    }
}

// MARK: Model

/// The Model step's choices, kept by the view that owns the footer, so the footer's Test and continue reads them.
@MainActor @Observable
final class ModelStepState {
    enum Choice: Hashable { case local, key, cloud }

    var choice: Choice?
    /// "ollama/qwen3-coder:30b": the local provider and model picked.
    var local: String?
    var key = ""
    /// The provider under test, its answer time once it answered, or why it didn't.
    var testing: ProviderKind?
    var answered: Double?
    var answeredBy: ProviderKind?
    var failure: String?

    var keyProvider: ProviderKind? { APIKeyPrefix.provider(for: key) }

    /// The local pick split into provider and model id.
    var localPick: (kind: ProviderKind, model: String)? {
        guard let local, let slash = local.firstIndex(of: "/"), let kind = ProviderKind(rawValue: String(local[..<slash])) else { return nil }
        return (kind, String(local[local.index(after: slash)...]))
    }

    func canTest(_ model: AppModel) -> Bool {
        switch choice {
        case .local: localPick != nil
        case .key: keyProvider != nil
        case .cloud: model.keys.contains(.sottoCloud)
        case nil: false
        }
    }

    /// Chooses a default once: the largest local coding model when one was found, else the key row.
    func settleDefault(_ model: AppModel) {
        let ids = model.onboardingLocals.flatMap { p in p.models.map { "\(p.kind.rawValue)/\($0.id)" } }
        if local == nil || !ids.contains(local ?? "") {
            local = model.onboardingLocals.lazy.compactMap { p in
                LocalModelPick.best(p.models.map(\.id)).map { "\(p.kind.rawValue)/\($0)" }
            }.first
        }
        guard testing == nil, answered == nil, key.isEmpty, choice != .cloud else { return }
        if choice == nil || choice == .key || (choice == .local && local == nil) {
            choice = local != nil ? .local : .key
        }
    }

    /// Test and continue: puts the choice first in the provider order and sends a one-line test compile.
    func test(_ model: AppModel) {
        failure = nil
        switch choice {
        case .local:
            guard let pick = localPick else { return }
            prefer(pick.kind, compile: "\(pick.kind.rawValue)/\(pick.model)", model: model)
            testing = pick.kind
            model.actions.testProvider(pick.kind, pick.model)
        case .key:
            guard let kind = keyProvider else { return }
            model.actions.saveKey(kind, key.trimmingCharacters(in: .whitespacesAndNewlines))
            prefer(kind, compile: "auto", model: model)
            testing = kind
            model.actions.testProvider(kind, nil)
        case .cloud:
            prefer(.sottoCloud, compile: "auto", model: model)
            testing = .sottoCloud
            model.actions.testProvider(.sottoCloud, nil)
        case nil:
            break
        }
    }

    private func prefer(_ kind: ProviderKind, compile: String, model: AppModel) {
        let rest = (model.config?.providerOrder ?? []).filter { $0 != kind }
        model.actions.setConfig(SottoConfigPatch(compileModel: compile, providerOrder: [kind] + rest))
    }

    /// Follows the test: on an answer the row's chip shows the time for 600 ms, then `advance`.
    func observe(_ status: [ProviderKind: AppModel.ProviderStatus], model: AppModel, advance: @escaping @MainActor () -> Void) {
        guard let kind = testing else { return }
        switch status[kind] {
        case .tested(let ms):
            testing = nil
            answered = ms
            answeredBy = kind
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(600))
                advance()
            }
        case .failed(let message):
            testing = nil
            failure = message
        default:
            break
        }
    }
}

/// Three options in one card (ONBOARDING.md §3.5): the selected row opens to 120, the others stay 64.
struct ModelStage: View {
    @Bindable var model: AppModel
    @Bindable var state: ModelStepState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let collapsed: CGFloat = 64
    static let expanded: CGFloat = 120

    var body: some View {
        VStack(spacing: 0) {
            row(.local, title: localTitle, detail: localDetail, chip: localChip) { localExtra }
            Theme.line.frame(height: Theme.hairline)
            row(.key, title: "Your API key", detail: "Anthropic, OpenAI, OpenRouter, Groq or Gemini", chip: chip(for: state.keyProvider)) { keyExtra }
            Theme.line.frame(height: Theme.hairline)
            row(.cloud, title: "Sotto Cloud", detail: "Free to start. We run the model for you.", chip: chip(for: .sottoCloud)) { cloudExtra }
        }
        .frame(width: OnboardingLayout.column, height: OnboardingLayout.stage, alignment: .top)
        .surface(Theme.raised, radius: OnboardingLayout.cardRadius, edge: Theme.lineRaised)
        .clipShape(Theme.shape(OnboardingLayout.cardRadius))
        .animation(Motion.morph(reduceMotion), value: state.choice)
        .onAppear { state.settleDefault(model) }
        .onChange(of: model.onboardingLocals) { _, _ in state.settleDefault(model) }
    }

    private func row<Extra: View>(_ choice: ModelStepState.Choice, title: String, detail: String, chip: (StatusChip.Kind, String?)?,
                                  @ViewBuilder extra: () -> Extra) -> some View {
        let selected = state.choice == choice
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Theme.Space.pt12) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(Theme.font(.body))
                    .foregroundStyle(selected ? Theme.accent : Theme.textTertiary)
                    .frame(width: 16, height: 16)
                VStack(alignment: .leading, spacing: Theme.Space.pt2) {
                    Text(title).textStyle(.title).foregroundStyle(Theme.text).lineLimit(1)
                    Text(detail).textStyle(.meta).foregroundStyle(Theme.textSecondary).lineLimit(1).minimumScaleFactor(0.9)
                }
                Spacer(minLength: Theme.Space.pt8)
                if let chip { StatusChip(kind: chip.0, label: chip.1) }
            }
            .frame(height: Self.collapsed)
            .contentShape(Rectangle())
            .onTapGesture {
                guard state.testing == nil else { return }
                state.choice = choice
                state.failure = nil
            }
            if selected {
                extra()
                    .padding(.leading, 28)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .transition(.blurIn(reduceMotion, delay: 0.06))
            }
        }
        .padding(.horizontal, Theme.Space.pt16)
        .frame(height: selected ? Self.expanded : Self.collapsed, alignment: .top)
        .clipped()
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .accessibilityLabel(title)
    }

    private func chip(for kind: ProviderKind?) -> (StatusChip.Kind, String?)? {
        guard let kind else { return nil }
        if state.testing == kind { return (.waiting, "Testing") }
        if state.answeredBy == kind, let ms = state.answered { return (.allowed, "Answered in \(Format.latency(ms: ms))") }
        return nil
    }

    // Local

    private var localProvider: ProviderInfo? {
        state.localPick.flatMap { pick in model.onboardingLocals.first { $0.kind == pick.kind } } ?? model.onboardingLocals.first
    }

    private var localTitle: String { localProvider?.label ?? "On this Mac" }

    private var localDetail: String {
        if model.onboardingScanning, model.onboardingLocals.isEmpty { return "Looking for Ollama and LM Studio…" }
        if let pick = state.localPick { return "\(pick.model), found on this Mac" }
        return "Install Ollama or LM Studio, then check again"
    }

    private var localChip: (StatusChip.Kind, String?)? {
        if let pick = state.localPick, let tested = chip(for: pick.kind) { return tested }
        if model.onboardingScanning, model.onboardingLocals.isEmpty { return (.waiting, "Looking") }
        return state.localPick == nil ? nil : (.allowed, "Found")
    }

    @ViewBuilder private var localExtra: some View {
        if model.onboardingLocals.isEmpty {
            HStack(spacing: Theme.Space.pt16) {
                textButton("Get Ollama") { model.actions.openURL(URL(string: "https://ollama.com/download")!) }
                textButton("Get LM Studio") { model.actions.openURL(URL(string: "https://lmstudio.ai")!) }
                textButton("Check again") { model.actions.refreshProviders() }
                    .disabled(model.onboardingScanning)
            }
            .fixedSize()
        } else {
            VStack(alignment: .leading, spacing: Theme.Space.pt6) {
                Picker("Model", selection: Binding(get: { state.local ?? "" }, set: { state.local = $0 })) {
                    ForEach(model.onboardingLocals, id: \.kind) { p in
                        ForEach(p.models, id: \.id) { m in
                            Text(model.onboardingLocals.count > 1 ? "\(p.label) · \(m.id)" : m.id).tag("\(p.kind.rawValue)/\(m.id)")
                        }
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(maxWidth: .infinity)
                .disabled(state.testing != nil)
                note(state.failure ?? "The largest coding model, picked for you.", failed: state.failure != nil)
            }
        }
    }

    // Key

    private var keyExtra: some View {
        VStack(alignment: .leading, spacing: Theme.Space.pt6) {
            SecureField("Paste a key", text: $state.key)
                .textFieldStyle(.roundedBorder)
                .frame(height: Theme.Layout.control)
                .disabled(state.testing != nil)
                .accessibilityLabel("API key")
                .onChange(of: state.key) { _, _ in state.failure = nil }
            if let failure = state.failure {
                note(failure, failed: true)
            } else if let kind = state.keyProvider {
                note("\(kind.displayName) key. Stored in your Keychain.", failed: false)
            } else {
                note(state.key.isEmpty ? "Sotto tells the provider from the key." : "Sotto doesn't recognise this key.", failed: false)
            }
        }
    }

    // Cloud

    @ViewBuilder private var cloudExtra: some View {
        VStack(alignment: .leading, spacing: Theme.Space.pt6) {
            if model.keys.contains(.sottoCloud) {
                note(state.failure ?? "Set up on this Mac. Test it to continue.", failed: state.failure != nil)
            } else {
                Button("Start free") { model.actions.signInToCloud() }
                    .buttonStyle(SottoButtonStyle(.secondary))
                    .fixedSize()
                    .disabled(model.providerStatus[.sottoCloud] == .testing)
                if case .failed(let message) = model.providerStatus[.sottoCloud] {
                    note(message, failed: true)
                } else {
                    note("No account or card needed.", failed: false)
                }
            }
        }
    }

    private func note(_ text: String, failed: Bool) -> some View {
        Text(text)
            .textStyle(.meta)
            .foregroundStyle(failed ? Theme.danger : Theme.textTertiary)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func textButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(SottoButtonStyle(.tertiary))
    }
}

// MARK: Try it

/// The practice field (ONBOARDING.md §3.6): an editable field the real overlay's pill draws into while you talk;
/// the compiled prompt arrives as a card over it, and Insert types it in.
struct TryStage: View {
    @Bindable var model: AppModel
    @FocusState private var focused: Bool
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let listening = talking
        VStack(alignment: .leading, spacing: Theme.Space.pt8) {
            ZStack(alignment: .leading) {
                if model.onboardingInserted {
                    HStack(spacing: Theme.Space.pt6) {
                        CheckMark(color: Theme.success, lineWidth: 1.75).frame(width: 10, height: 8)
                        Text("That's it. In an agent, Insert types it into the chat.")
                            .font(Theme.font(.label))
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                            .minimumScaleFactor(0.9)
                    }
                    .transition(.blurIn(reduceMotion))
                } else {
                    HStack {
                        Text("PRACTICE").font(Theme.font(.caption)).foregroundStyle(Theme.textTertiary)
                        Spacer()
                        HStack(spacing: Theme.Space.pt6) {
                            Text("Hold").font(Theme.font(.caption)).foregroundStyle(Theme.textTertiary)
                            Keycap(model.settings.hotkey.label)
                        }
                        .opacity(pulse ? 1 : 0.6)
                    }
                    .transition(.opacity)
                }
            }
            .frame(height: 20)
            TextEditor(text: $model.onboardingPractice)
                .font(Theme.font(.body))
                .scrollContentBackground(.hidden)
                .foregroundStyle(listening ? Theme.textTertiary : Theme.text)
                .focused($focused)
                .animation(.easeInOut(duration: Tokens.Duration.base), value: listening)
                .accessibilityLabel("Practice field")
        }
        .padding(Theme.Space.pt16)
        .frame(width: OnboardingLayout.column, height: OnboardingLayout.stage, alignment: .topLeading)
        .background(Theme.control, in: Theme.shape(OnboardingLayout.cardRadius))
        .overlay(alignment: .bottom) { overlay }
        .animation(Motion.morph(reduceMotion), value: model.onboardingTry)
        .animation(Motion.morph(reduceMotion), value: model.onboardingInserted)
        .onAppear { focused = !model.instant }
        .onChange(of: model.onboardingTry) { _, t in if t != nil { focused = false } }
        .task(id: model.onboardingHotkeyHeld || model.onboardingInserted || reduceMotion) {
            // The keycap pulses once every 3 s until the key is pressed.
            guard !reduceMotion, !model.onboardingHotkeyHeld, !model.onboardingInserted else {
                pulse = true
                return
            }
            while !Task.isCancelled {
                withAnimation(.easeInOut(duration: 0.4)) { pulse = true }
                try? await Task.sleep(for: .milliseconds(800))
                withAnimation(.easeInOut(duration: 0.6)) { pulse = false }
                try? await Task.sleep(for: .milliseconds(2200))
            }
        }
    }

    /// The overlay is mid-utterance: listening, transcribing or writing the prompt.
    private var talking: Bool {
        guard let phase = model.onboardingOverlay?.phase else { return false }
        switch phase {
        case .listening, .transcribing, .compiling: return true
        default: return false
        }
    }

    @ViewBuilder private var overlay: some View {
        if talking, let pill = model.onboardingOverlay {
            Overlay(model: pill)
                .environment(\.colorScheme, .dark)
                .frame(height: 120, alignment: .bottom)
                .padding(.bottom, Theme.Space.pt8)
                .allowsHitTesting(false)
                .transition(.blurIn(reduceMotion))
        } else if let t = model.onboardingTry, !model.onboardingInserted {
            card(t)
                .padding(.bottom, Theme.Space.pt8)
                .transition(.blurIn(reduceMotion))
        }
    }

    private func card(_ t: AppModel.OnboardingTry) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.pt8) {
            HStack(spacing: Theme.Space.pt6) {
                SottoMark(color: Ink.text, small: true).frame(width: 16, height: 16)
                Text("Practice · nothing is sent").font(OverlayType.support).foregroundStyle(Ink.text).lineLimit(1)
            }
            FadingScroll(maxHeight: 96) {
                PromptText(text: t.result.prompt, terms: t.result.terms, upgrades: t.result.upgrades, animate: !model.instant)
            }
            HStack(spacing: Theme.Space.pt8) {
                Spacer(minLength: 0)
                Button { model.actions.copy(t.result.prompt) } label: {
                    HStack(spacing: Theme.Space.pt6) {
                        SottoIconImage(icon: .copy, size: 16)
                        Text("Copy").font(OverlayType.name)
                    }
                    .foregroundStyle(Ink.text)
                    .padding(.horizontal, Theme.Space.pt12)
                    .frame(height: 36)
                    .background(Ink.raised, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                PrimaryCapsule(title: "Confirm", key: "↵") { insert(t) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(Theme.Space.pt16)
        .frame(width: 340)
        .background(Ink.surface, in: Theme.shape(OverlayGeometry.card))
        .overlay(Theme.shape(OverlayGeometry.card).strokeBorder(Ink.stroke, lineWidth: 1))
        .environment(\.colorScheme, .dark)
    }

    /// Types the prompt into the field a line at a time, 18 ms apart.
    private func insert(_ t: AppModel.OnboardingTry) {
        var text = model.onboardingPractice
        if !text.isEmpty, !text.hasSuffix("\n") { text += "\n" }
        model.onboardingInserted = true
        let lines = t.result.prompt.components(separatedBy: "\n")
        Task { @MainActor in
            for (i, line) in lines.enumerated() {
                text += (i == 0 ? "" : "\n") + line
                model.onboardingPractice = text
                if !reduceMotion { try? await Task.sleep(for: .milliseconds(Int(Tokens.Duration.stagger * 1000))) }
            }
        }
    }
}

// MARK: Done

/// What's on and what was skipped, with where to fix it (ONBOARDING.md §3.7).
struct DoneStage: View {
    let model: AppModel
    @Binding var openAtLogin: Bool
    let turnOnTyping: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            row(.microphone, "Microphone") {
                StatusChip(kind: model.microphone == .allowed ? .allowed : .skipped)
            }
            row(.insert, "Typing") {
                if model.accessibility == .allowed {
                    StatusChip(kind: .allowed)
                } else {
                    Text("Copy prompts from the card").textStyle(.label).foregroundStyle(Theme.textSecondary).lineLimit(1)
                    Button("Turn on", action: turnOnTyping).buttonStyle(SottoButtonStyle(.secondary)).fixedSize()
                }
            }
            row(.models, "Model") {
                if let resolved = model.autoResolution {
                    Text(resolved.replacingOccurrences(of: ", ", with: " · "))
                        .textStyle(.label)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    StatusChip(kind: .allowed)
                } else {
                    Text("Pick one in Settings").textStyle(.label).foregroundStyle(Theme.textSecondary).lineLimit(1)
                    StatusChip(kind: .skipped)
                }
            }
            row(.shortcuts, "Talk key") { Keycap(model.settings.hotkey.label) }
            coachRow
            HStack(spacing: Theme.Space.pt12) {
                SottoIconImage(icon: .general, size: 16).foregroundStyle(Theme.textSecondary)
                Text("Open Sotto when you log in").textStyle(.body).foregroundStyle(Theme.text)
                Spacer(minLength: Theme.Space.pt8)
                Toggle("Open Sotto when you log in", isOn: $openAtLogin).labelsHidden().toggleStyle(.switch).tint(Theme.accent).controlSize(.small)
            }
            .frame(height: Self.rowHeight)
        }
        .padding(.horizontal, Theme.Space.pt16)
        .padding(.vertical, Theme.Space.pt4)
        .frame(width: OnboardingLayout.column, height: OnboardingLayout.stage, alignment: .top)
        .surface(Theme.raised, radius: OnboardingLayout.cardRadius, edge: Theme.lineRaised)
    }

    /// Six rows in the stage's 248: five of 38 and the coach's two lines in 50, with the 4 pt padding above and below.
    static let rowHeight: CGFloat = 38
    static let coachRowHeight: CGFloat = 50

    /// The prompt coach, on by default and said plainly: what it reads, and where the text goes.
    private var coachRow: some View {
        HStack(spacing: Theme.Space.pt12) {
            SottoIconImage(icon: .textCursor, size: 16).foregroundStyle(Theme.textSecondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("Suggest better prompts as I type").textStyle(.body).foregroundStyle(Theme.text).lineLimit(1)
                Text("Only in AI agent inputs; what you type there goes to your prompt model.")
                    .textStyle(.label).foregroundStyle(Theme.textSecondary).lineLimit(1).truncationMode(.tail)
            }
            .layoutPriority(1)
            Spacer(minLength: Theme.Space.pt8)
            Toggle("Suggest better prompts as I type", isOn: Binding(get: { model.settings.suggestAsYouType }, set: { on in
                var s = model.settings
                s.suggestAsYouType = on
                model.actions.updateSettings(s)
            }))
            .labelsHidden().toggleStyle(.switch).tint(Theme.accent).controlSize(.small)
        }
        .frame(height: Self.coachRowHeight)
        .divider(.bottom)
        .accessibilityElement(children: .combine)
    }

    private func row<Trailing: View>(_ icon: SottoIcon, _ title: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: Theme.Space.pt12) {
            SottoIconImage(icon: icon, size: 16).foregroundStyle(Theme.textSecondary)
            Text(title).textStyle(.body).foregroundStyle(Theme.text).lineLimit(1).layoutPriority(1)
            Spacer(minLength: Theme.Space.pt8)
            trailing()
        }
        .frame(height: Self.rowHeight)
        .divider(.bottom)
        .accessibilityElement(children: .combine)
    }
}
