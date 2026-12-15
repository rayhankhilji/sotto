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
        // <repo>/design/examples/examples.json → <repo>/lexicons
        let lexiconsDir = url.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("lexicons")
        let bundled = Bundle.main.resourceURL?.appendingPathComponent("Lexicons")
        let lexicons = (try? LexiconLibrary.load(from: bundled ?? lexiconsDir)).flatMap { $0.isEmpty ? nil : $0 }
            ?? (try? LexiconLibrary.load(from: lexiconsDir)) ?? []

        var failures = 0
        for dark in [false, true] {
            let suffix = dark ? "dark" : "light"
            for (name, phase, configure) in overlayStates(pool: pool, prompt: prompt, examples: examples) {
                let model = OverlayModel()
                model.contextLine = pool.contextLine
                model.repoLine = pool.repoLine
                model.repoName = pool.repo?.name
                model.destinationName = pool.agent.productName
                configure(model)
                model.phase = phase
                if !render(OverlayRoot(model: model), dark: dark, to: dir.appendingPathComponent("overlay-\(name)-\(suffix).png")) {
                    failures += 1
                }
            }
            for section in AppModel.Section.allCases {
                let model = windowModel(examples: examples, lexicons: lexicons)
                model.section = section
                if !render(MainWindowView(model: model), size: CGSize(width: 1040, height: 660), dark: dark,
                           to: dir.appendingPathComponent("window-\(section.rawValue)-\(suffix).png")) { failures += 1 }
            }
            for step in 0..<OnboardingView.steps {
                let model = windowModel(examples: examples, lexicons: lexicons)
                model.onboardingStep = step
                if step == 4 {
                    model.onboardingTry = AppModel.OnboardingTry(utterance: pool.utterance, result: prompt, agent: .claudeCode)
                }
                if !render(OnboardingView(model: model), size: OnboardingView.size(step: step), dark: dark,
                           to: dir.appendingPathComponent("onboarding-\(step + 1)-\(suffix).png")) { failures += 1 }
            }
        }
        return failures == 0 ? 0 : 1
    }

    private typealias State = (String, DictationSession.Phase, (OverlayModel) -> Void)

    private static func overlayStates(pool: DesignExample, prompt: CompiledPrompt, examples: [DesignExample]) -> [State] {
        let target = Target(agent: .claudeCode)
        let ready = DictationSession.Ready(utterance: pool.utterance, requestId: "snapshot", target: target, result: prompt,
                                           edited: nil, editing: false, retargeting: nil)
        var editing = ready
        editing.editing = true
        let words = pool.utterance.split(separator: " ")
        let settled = words.dropLast(2).joined(separator: " ")
        let tail = words.suffix(2).joined(separator: " ")
        var states: [State] = [
            ("listening", .listening(.init(mode: .hold, partial: pool.utterance, answering: nil)), { m in
                m.spoken = settled
                m.volatileTail = tail
                m.level = 0.5
            }),
            ("compiling", .compiling(.init(utterance: pool.utterance, requestId: "snapshot", target: target, mode: .compile,
                                           stage: .render, answers: [:])), { m in
                // Stages as the daemon reported them for this example, each long enough to be shown.
                let start = Date().addingTimeInterval(-0.9)
                m.compileStarted(at: start)
                for (i, stage) in pool.compileStages.enumerated() where stage != .fidelity {
                    m.stageStarted(stage, at: start.addingTimeInterval(Double(i) * 0.25))
                }
                m.spoken = pool.utterance
            }),
            ("ready", .ready(ready), { _ in }),
            ("edit", .ready(editing), { m in m.draft = prompt.prompt }),
            ("inserted", .inserted(.init(text: prompt.prompt, submitted: false, plainCleanup: false)), { _ in }),
            ("error", .failed(.init(error: RPCFailure(.init(code: -32001, message: "",
                                                            data: ["kind": "unreachable", "provider": "openrouter"])).userFacing(hasWords: true),
                                    words: pool.utterance, text: nil)), { _ in }),
        ]
        if let codex = pool.compiled(for: .codex) {
            var r = ready
            r.result = codex
            r.target = Target(agent: .codex)
            states.append(("ready-codex", .ready(r), { _ in }))
        }
        if let q = examples.first(where: { $0.question != nil }), let question = q.clarifyingQuestion {
            states.append(("question", .question(.init(utterance: q.utterance, requestId: "snapshot", target: Target(agent: q.agent),
                                                       question: question, answers: [:])), { m in
                m.contextLine = q.contextLine
            }))
        }
        return states
    }

    private static func windowModel(examples: [DesignExample], lexicons: [Lexicon]) -> AppModel {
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
        model.selection = model.history.first?.id
        model.lexicons = lexicons
        model.microphone = .allowed
        model.accessibility = .waiting
        return model
    }

    /// Renders through an offscreen window so AppKit-backed views (the prompt text) draw too.
    private static func render<V: View>(_ view: V, size: CGSize? = nil, dark: Bool, to url: URL) -> Bool {
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size ?? CGSize(width: 640, height: 400)),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.backgroundColor = SottoTokens.Colors.bg.nsColor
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
