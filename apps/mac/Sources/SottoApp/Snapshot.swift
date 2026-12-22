import AppKit
import SottoKit
import SottoUI
import SwiftUI

/// `Sotto --snapshot <dir> [--examples <examples.json>]`: renders every view to PNG, light and dark, from
/// the real compiler outputs in design/examples/examples.json. For design review and CI artifacts; it touches
/// no permissions, microphone or daemon.
@MainActor
enum Snapshot {
    static func run(to dir: URL, examples examplesURL: URL?) -> Int32 {
        let url = examplesURL ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("design/examples/examples.json")
        guard let examples = try? DesignExample.load(from: url),
              let pool = examples.first(where: { $0.compiled(for: .claudeCode) != nil }),
              let prompt = pool.compiled(for: .claudeCode) else {
            FileHandle.standardError.write(Data("Snapshot needs design/examples/examples.json (pass --examples <path>).\n".utf8))
            return 1
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // <repo>/design/examples/examples.json → <repo>/lexicons, read the way `lexicon.list` answers.
        let lexiconsDir = url.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("lexicons")
        let files = (try? LexiconLibrary.load(from: lexiconsDir)) ?? []
        let all = files.flatMap(\.entries).map { LexiconTermInfo(id: $0.id, term: $0.term, field: $0.field, definition: $0.definition, settles: $0.settles) }
        let lexicon = RPC.LexiconList.Result(fields: files.map { .init(field: $0.field, title: $0.title, count: $0.entries.count) },
                                             entries: Array(all.prefix(50)), total: all.count,
                                             user: [UserTerm(term: "Sotto", definition: "This app"), UserTerm(term: "pool-hall")],
                                             suggestions: ["SottoKit", "apps/mac"])

        var failures = 0
        for dark in [false, true] {
            let suffix = dark ? "dark" : "light"
            for (name, phase, configure) in overlayStates(pool: pool, prompt: prompt, examples: examples) where !dark {
                // The overlay is black in both appearances, so one set of overlay images.
                let model = OverlayModel()
                model.instant = true
                model.appIcon = OverlayDemo.terminalIcon
                model.repoName = pool.repo?.name
                model.agent = pool.agent
                configure(model)
                model.phase = phase
                if !render(OverlayRoot(model: model), size: OverlayRoot.size, dark: true,
                           to: dir.appendingPathComponent("overlay-\(name).png")) {
                    failures += 1
                }
            }
            // The corner icon on a stand-in desktop corner: every corner at rest, each state bottom left, and the chip
            // mid-drag. Black in both appearances, so one set.
            if !dark {
                var corners: [(String, ScreenCorner, CornerBadgeState, Bool)] = ScreenCorner.allCases.map { ($0.rawValue, $0, .idle, false) }
                corners += [("listening", .bottomLeft, .listening, false), ("working", .bottomLeft, .working, false),
                            ("setup", .bottomLeft, .setup("Turn on Accessibility so Sotto can type."), false),
                            ("error", .bottomLeft, .failed("Sotto didn't hear anything"), false),
                            ("dragging", .bottomLeft, .idle, true)]
                for (name, corner, state, dragging) in corners {
                    let badge = CornerBadgeModel()
                    badge.corner = corner
                    badge.state = state
                    badge.dragging = dragging
                    badge.level = 0.6
                    if !render(CornerSnapshot(model: badge), size: CornerSnapshot.size, dark: true,
                               to: dir.appendingPathComponent("corner-\(name).png")) { failures += 1 }
                }
            }
            // The prompt coach in every corner: the thinking pill, the liquify mid-way, the panel streaming, ready with
            // upgrades marked, and swapped. Black in both appearances, so one set.
            if !dark {
                for corner in ScreenCorner.allCases {
                    for (name, phase, configure) in coachStates(pool: pool, prompt: prompt) {
                        let coach = CoachModel()
                        coach.instant = true
                        coach.corner = corner
                        coach.maxSize = CoachSnapshot.panel
                        coach.show(phase, exit: .quiet)
                        configure(coach)
                        if !render(CoachSnapshot(model: coach), size: CoachSnapshot.size, dark: true,
                                   to: dir.appendingPathComponent("coach-\(corner.rawValue)-\(name).png")) { failures += 1 }
                    }
                }
            }
            let pages = AppModel.Section.allCases.map { ($0.rawValue, $0, AppModel.SettingsPane?.none) }
                + AppModel.SettingsPane.allCases.map { ("settings-\($0.rawValue)", AppModel.Section.home, Optional($0)) }
            for (name, section, pane) in pages {
                let model = windowModel(examples: examples, lexicon: lexicon)
                model.section = section
                model.settingsPane = pane
                if !render(MainWindowView(model: model), size: MainWindowView.size, dark: dark,
                           to: dir.appendingPathComponent("window-\(name)-\(suffix).png")) { failures += 1 }
            }
            // Usage before any agent has run: the plans unread, the empty state where the chart goes.
            let fresh = windowModel(examples: examples, lexicon: lexicon)
            fresh.section = .usage
            fresh.tokenUsage = .ready(SampleUsage(now: Date()).empty())
            if !render(MainWindowView(model: fresh), size: MainWindowView.size, dark: dark,
                       to: dir.appendingPathComponent("window-usage-empty-\(suffix).png")) { failures += 1 }
            for (name, configure) in onboardingStates(pool: pool, prompt: prompt) {
                let model = windowModel(examples: examples, lexicon: lexicon)
                model.instant = true
                model.demo = pool
                configure(model)
                if !render(OnboardingView(model: model), size: OnboardingView.size, dark: dark,
                           to: dir.appendingPathComponent("onboarding-\(name)-\(suffix).png")) { failures += 1 }
            }
        }
        return failures == 0 ? 0 : 1
    }

    private typealias State = (String, DictationSession.Phase, (OverlayModel) -> Void)

    /// Every onboarding step, and each state of the ones that change (ONBOARDING.md §3), at rest.
    private static func onboardingStates(pool: DesignExample, prompt: CompiledPrompt) -> [(String, (AppModel) -> Void)] {
        let ollama = ProviderInfo(kind: .ollama, label: "Ollama", local: true, available: true,
                                  models: [ModelInfo(id: "llama3.2:3b"), ModelInfo(id: "qwen3-coder:30b")])
        func at(_ step: OnboardingStep, _ more: @escaping (AppModel) -> Void = { _ in }) -> (AppModel) -> Void {
            { m in
                m.microphone = .notRequested
                m.speech = .notRequested
                m.accessibility = .notRequested
                m.onboardingStep = step
                more(m)
            }
        }
        return [
            ("1-welcome", at(.welcome)),
            ("2-microphone", at(.microphone)),
            ("2-microphone-allowed", at(.microphone) { m in
                m.microphone = .allowed
                m.onboardingHeard = true
            }),
            ("2-microphone-denied", at(.microphone) { $0.microphone = .waiting }),
            ("2b-speech", at(.speech) { $0.microphone = .allowed }),
            ("3-accessibility", at(.accessibility) { $0.microphone = .allowed }),
            ("3-accessibility-waiting", at(.accessibility) { m in
                m.microphone = .allowed
                m.accessibility = .waiting
            }),
            ("3-accessibility-stale", at(.accessibility) { m in
                m.microphone = .allowed
                m.accessibility = .waiting
                m.accessibilityStuck = true
            }),
            ("3-accessibility-allowed", at(.accessibility) { m in
                m.microphone = .allowed
                m.accessibility = .allowed
            }),
            ("4-model", at(.model) { $0.onboardingLocals = [ollama] }),
            ("4-model-none", at(.model) { $0.onboardingLocals = [] }),
            ("5-try", at(.tryIt)),
            ("5-try-card", at(.tryIt) { m in
                m.onboardingPractice = ""
                m.onboardingTry = AppModel.OnboardingTry(utterance: pool.utterance, result: prompt, agent: .claudeCode)
            }),
            ("6-done", at(.done) { m in
                m.microphone = .allowed
                m.accessibility = .allowed
            }),
            ("6-done-skipped", at(.done) { m in
                m.microphone = .allowed
                m.providers = []
            }),
        ]
    }

    private static func overlayStates(pool: DesignExample, prompt: CompiledPrompt, examples: [DesignExample]) -> [State] {
        let target = Target(agent: .claudeCode)
        let ready = DictationSession.Ready(utterance: pool.utterance, requestId: "snapshot", target: target, result: prompt,
                                           edited: nil, editing: false, retargeting: nil)
        var editing = ready
        editing.editing = true
        var upgraded = ready
        upgraded.result.upgrades = upgrades(prompt)
        let speak: (OverlayModel) -> Void = { m in for i in 0..<40 { m.push(level: OverlayDemo.voice(i)) } }
        let listening = DictationSession.Phase.listening(.init(mode: .hold, partial: pool.utterance, answering: nil))
        var states: [State] = [
            ("pill-start", listening, { m in m.phase = listening; m.pose(.pillStart) }),
            ("listening", listening, speak),
            ("compiling", .compiling(.init(utterance: pool.utterance, requestId: "snapshot", target: target, mode: .compile,
                                           stage: .lexicon, answers: [:])), { m in
                m.stageStarted(.lexicon, detail: "\(prompt.terms.count) terms found")
            }),
            // The first `compile.partial`: the card is up on the prompt so far, Confirm waiting for the result.
            ("card-preview", .compiling(.init(utterance: pool.utterance, requestId: "snapshot", target: target, mode: .compile,
                                              stage: .intent, answers: [:],
                                              preview: String(prompt.prompt.prefix(prompt.prompt.count / 2)))), { _ in }),
            ("ready", .ready(ready), { _ in }),
            // Vocabulary upgrades marked in the prompt; hovering one reads "you said ‘…’ · why".
            ("ready-upgrades", .ready(upgraded), { _ in }),
            ("card-dismiss-mid", .ready(ready), { m in m.phase = .ready(ready); m.pose(.cardFolding) }),
            ("edit", .ready(editing), { m in m.draft = prompt.prompt }),
            ("error", .failed(.init(error: RPCFailure(.init(code: -32001, message: "",
                                                            data: ["kind": "unreachable", "provider": "openrouter"])).userFacing(hasWords: true),
                                    words: pool.utterance, text: nil)), { _ in }),
            ("error-nothing-heard", .failed(.init(error: .nothingHeard, words: nil, text: nil)), { m in
                for i in 0..<90 { m.push(level: i % 7 == 0 ? 0.08 : 0.02) }
                m.play = {}
            }),
        ]
        if let codex = pool.compiled(for: .codex) {
            var r = ready
            r.result = codex
            r.target = Target(agent: .codex)
            states.append(("ready-codex", .ready(r), { _ in }))
        }
        if let q = examples.first(where: { $0.question != nil }), let question = q.clarifyingQuestion {
            states.append(("question", .question(.init(utterance: q.utterance, requestId: "snapshot", target: Target(agent: q.agent),
                                                       question: question, answers: [:])), { _ in }))
        }
        return states
    }

    /// The example's upgrades, else ones made from the terms that replace the speaker's words (older examples carry
    /// no upgrades), else the first two terms against a stand-in phrase.
    private static func upgrades(_ prompt: CompiledPrompt) -> [VocabularyUpgrade] {
        if !prompt.upgrades.isEmpty { return prompt.upgrades }
        let replacing = prompt.terms.compactMap { t in t.replaces.map { VocabularyUpgrade(said: $0, term: t.term, why: t.settles) } }
        if !replacing.isEmpty { return Array(replacing.prefix(3)) }
        return prompt.terms.prefix(2).map { VocabularyUpgrade(said: "the way it should work", term: $0.term, why: $0.settles) }
    }

    /// The coach's states, each at rest except the liquify, posed 240 ms in.
    private static func coachStates(pool: DesignExample, prompt: CompiledPrompt) -> [(String, PromptCoach.Phase, (CoachModel) -> Void)] {
        let request = PromptCoach.Request(id: "snapshot", text: pool.utterance, target: Target(agent: pool.agent))
        let suggestion = PromptSuggestion(worth: true, prompt: prompt.prompt, upgrades: upgrades(prompt),
                                          gist: "Names the exact behaviour, the files, and what done looks like.",
                                          timings: Timings(totalMs: 900))
        return [
            ("thinking", .thinking(request), { _ in }),
            ("mid-expand", .ready(request, suggestion), { m in
                m.contentHeight = CoachSnapshot.panel.height * 0.8
                m.pose(.liquifying(at: 0.24))
            }),
            ("streaming", .streaming(request, preview: String(prompt.prompt.prefix(prompt.prompt.count / 2))), { _ in }),
            ("ready-upgrades", .ready(request, suggestion), { _ in }),
            ("swapped", .swapped(request, suggestion), { _ in }),
        ]
    }

    private static func windowModel(examples: [DesignExample], lexicon: RPC.LexiconList.Result) -> AppModel {
        let model = AppModel()
        let now = Date()
        model.history = examples.enumerated().compactMap { i, e in
            guard let p = e.compiled(for: e.agent) else { return nil }
            let agent = e.agent
            return HistoryEntry(date: now.addingTimeInterval(Double(-i) * 3_000), utterance: e.utterance, text: p.prompt, kind: .prompt,
                                app: AppContext(name: agent.productName, agent: agent), cwd: e.repo.map { "/Users/you/code/\($0.name)" },
                                target: Target(agent: agent), outcome: p.intent.outcome, terms: p.terms, profile: p.profile,
                                specifics: p.intent.specifics.count, fidelityOK: p.fidelity.isClean)
        }
        model.history.insert(contentsOf: (0..<3).map { i in
            HistoryEntry(date: now.addingTimeInterval(Double(-i) * 40 - 60), utterance: "", text: "", kind: .silent)
        }, at: min(2, model.history.count))
        model.history.insert(HistoryEntry(date: now.addingTimeInterval(-30), utterance: "remind me to send the deck to Priya before standup",
                                          text: "Send the deck to Priya before standup.", kind: .dictation,
                                          app: AppContext(bundleId: "com.apple.Notes", name: "Notes")), at: 0)
        model.settings.routeOverrides = ["com.apple.Notes": .alwaysDictate, "com.apple.Terminal": .alwaysPrompt]
        model.expanded = model.history.first { $0.kind == .prompt }?.id
        model.lexicon = lexicon
        model.lexiconRepo = "sotto"
        model.usage = AccountUsage(kind: .cloud, compilesUsed: 37, compilesLimit: 200, transcriptionsUsed: 12, transcriptionsLimit: 200,
                                   resetsAt: ISO8601DateFormatter().string(from: now.addingTimeInterval(4 * 86_400)))
        model.tokenUsage = .ready(SampleUsage(now: now).report(days: model.usagePeriod))
        model.userName = "Sam Rivera"
        model.installedHarnesses = ["claude-code", "codex", "gemini-cli"].compactMap(TargetCatalog.entry(id:))
        model.microphone = .allowed
        model.accessibility = .waiting
        model.speech = .allowed
        return model
    }

    /// Renders through an offscreen window so AppKit-backed views (the prompt text) draw too.
    private static func render<V: View>(_ view: V, size: CGSize? = nil, dark: Bool, to url: URL) -> Bool {
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size ?? CGSize(width: 640, height: 400)),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.backgroundColor = Tokens.Colors.bgBase.nsColor
        window.contentView = host
        if size == nil { window.setContentSize(host.fittingSize) }
        host.layoutSubtreeIfNeeded()
        // Let SwiftUI finish layout and the text views draw.
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return false }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        do {
            try png.write(to: url)
            return true
        } catch {
            return false
        }
    }
}

/// The Usage mockup's numbers (design/app/v4/mockups.cjs: LIMITS, DAYS, SPLIT, PROJECTS), served through the same
/// seam as the daemon so the snapshots show Usage filled in. Deterministic apart from dates, which follow `now`.
struct SampleUsage: TokenUsageSource {
    let now: Date

    func tokenUsage(days: Int) async throws -> TokenUsage.Report { report(days: days) }

    func report(days: Int = 30) -> TokenUsage.Report {
        let millions = (0..<days).map { i -> Double in
            let date = day(i, of: days)
            let weekday = Calendar(identifier: .gregorian).component(.weekday, from: date)
            let base = weekday == 1 || weekday == 7 ? 0.45 : 1.55
            let x = Double(i)
            let wave = 1 + 0.32 * sin(x * 1.7) + 0.18 * cos(x * 0.9)
            let v: Double = i == days - 1 ? 0.92 : base * wave
            return (v * 100).rounded() / 100
        }
        let total = millions.reduce(0, +)
        let split: [(AgentKind, Double, Double)] = [(.claudeCode, 0.68, 1.39), (.codex, 0.238, 1.29), (.geminiCLI, 0.0746, 0.94)]
        let sotto = 0.0074
        let cost = split.reduce(0) { $0 + $1.1 * total * $1.2 } + sotto * total * 1.35
        let rate = cost / total
        let daily = millions.enumerated().map { i, m in
            TokenUsage.Day(date: stamp(day(i, of: days)), tokens: Int(m * 1_000_000), cost: m * rate, topSpender: .agent(.claudeCode))
        }
        var agents = split.map { TokenUsage.Share(spender: .agent($0.0), tokens: Int($0.1 * total * 1_000_000), cost: $0.1 * total * $0.2) }
        agents.append(TokenUsage.Share(spender: .sotto, tokens: Int(sotto * total * 1_000_000), cost: sotto * total * 1.35))
        let projects: [(String, Double, [AgentKind])] = [
            ("pool-hall", 0.34, [.claudeCode, .codex]), ("moss-runner", 0.24, [.claudeCode, .geminiCLI]),
            ("sotto", 0.19, [.claudeCode, .codex]), ("site", 0.11, [.codex]), ("dotfiles", 0.05, [.claudeCode]),
        ]
        return TokenUsage.Report(plans: plans(), daily: daily, agents: agents,
                                 projects: projects.map { TokenUsage.Project(name: $0.0, agents: $0.2, tokens: Int($0.1 * total * 1_000_000)) },
                                 withoutLogs: [.cursor])
    }

    /// A Mac no agent has run on: Claude's status line not routed yet, no Codex sessions, nothing logged.
    func empty(days: Int = 30) -> TokenUsage.Report {
        TokenUsage.Report(plans: [TokenUsage.Plan(service: .claude, name: nil, windows: nil, status: .unavailable, reason: "statusline-not-captured"),
                                  TokenUsage.Plan(service: .chatgpt, name: nil, windows: nil, status: .unavailable, reason: "no-codex-sessions")],
                          daily: (0..<days).map { TokenUsage.Day(date: stamp(day($0, of: days)), tokens: 0, cost: nil, topSpender: nil) },
                          agents: [], projects: [])
    }

    private func plans() -> [TokenUsage.Plan] {
        func window(_ kind: TokenUsage.Window.Kind, _ used: Double, _ reset: Date) -> TokenUsage.Window {
            TokenUsage.Window(kind: kind, used: used, resetsAt: ISO8601DateFormatter().string(from: reset))
        }
        return [
            TokenUsage.Plan(service: .claude, name: "Max 5×", windows: [window(.session, 0.62, now.addingTimeInterval(108 * 60)),
                                                                     window(.week, 0.41, next(weekday: 2, hour: 9))], status: .available),
            TokenUsage.Plan(service: .chatgpt, name: "Pro", windows: [window(.session, 0.18, now.addingTimeInterval(185 * 60)),
                                                                   window(.week, 0.92, next(weekday: 5, hour: 14))], status: .available),
        ]
    }

    private func day(_ i: Int, of days: Int) -> Date { now.addingTimeInterval(Double(i - (days - 1)) * 86_400) }

    private func stamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    private func next(weekday: Int, hour: Int) -> Date {
        Calendar.current.nextDate(after: now, matching: DateComponents(hour: hour, minute: 0, weekday: weekday),
                                  matchingPolicy: .nextTime) ?? now
    }
}

/// A 200 × 140 piece of desktop with the corner icon docked in its corner (or floating mid-drag).
/// The coach on a stand-in desktop corner, its window inset from the edges as on screen.
private struct CoachSnapshot: View {
    static let panel = CGSize(width: CoachMotion.panelWidth, height: CoachMotion.panelMaxHeight)
    static let size = CGSize(width: panel.width + CoachMotion.inset * 2, height: panel.height + CoachMotion.inset * 2)
    let model: CoachModel

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.55), Color(white: 0.32)], startPoint: .top, endPoint: .bottom)
            CoachRoot(model: model)
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }
}

private struct CornerSnapshot: View {
    static let size = CGSize(width: 200, height: 140)
    let model: CornerBadgeModel

    var body: some View {
        ZStack(alignment: alignment) {
            LinearGradient(colors: [Color(white: 0.55), Color(white: 0.32)], startPoint: .top, endPoint: .bottom)
            CornerBadge(model: model)
                .padding(model.dragging ? 40 : 0)
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    private var alignment: Alignment {
        switch model.corner {
        case .bottomLeft: .bottomLeading
        case .bottomRight: .bottomTrailing
        case .topLeft: .topLeading
        case .topRight: .topTrailing
        }
    }
}
