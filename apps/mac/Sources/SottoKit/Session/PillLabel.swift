import Foundation

extension AgentKind {
    /// Tab label.
    public var shortName: String {
        switch self {
        case .claudeCode: "Claude"
        case .codex: "Codex"
        case .cursor: "Cursor"
        case .geminiCLI: "Gemini"
        case .other: "Agent"
        }
    }

    /// Full product name.
    public var productName: String {
        switch self {
        case .claudeCode: "Claude Code"
        case .codex: "Codex"
        case .cursor: "Cursor"
        case .geminiCLI: "Gemini CLI"
        case .other: "your agent"
        }
    }
}

/// The pill's mono label: a few words, sentence case, saying what Sotto is doing right now. Copy matches
/// `design/app/prototype/instrument.js` (`stageLabel`).
public enum PillLabel {
    /// Listening: the repo, else the agent, else nothing.
    public static func listening(repo: String?, agent: AgentKind?) -> String? {
        if let repo, !repo.isEmpty { return repo }
        return agent?.productName
    }

    /// Compiling, one line per stage. `place` is the context line ("pool-hall · three.js"); `terms` is the
    /// lexicon's count once it has spoken, shown while checking.
    public static func compiling(stage: CompileStage?, place: String?, terms: Int?, agent: AgentKind, dictating: Bool) -> String {
        if dictating { return "Cleaning up" }
        switch stage {
        case nil, .context: return place.map { "Reading \($0)" } ?? "Reading context"
        case .lexicon: return "Finding terms"
        case .intent: return "Working out what you mean"
        case .render: return "Writing for \(agent.productName)"
        case .fidelity:
            guard let terms, terms > 0 else { return "Checking your words" }
            return "Checking your words · \(count(terms))"
        case .question: return "One question"
        case .done: return "Done"
        }
    }

    /// The lexicon stage's detail is "4 terms found".
    public static func terms(fromDetail detail: String?) -> Int? {
        detail.flatMap { $0.split(separator: " ").first }.flatMap { Int($0) }
    }

    /// After a paste: "Inserted · 2 terms".
    public static func inserted(terms: Int) -> String {
        terms == 0 ? "Inserted" : "Inserted · \(count(terms))"
    }

    static func count(_ n: Int) -> String { n == 1 ? "1 term" : "\(n) terms" }

    /// A stage label only changes once its stage has run this long, so fast stages never flicker.
    public static let showAfter: Duration = .milliseconds(120)
}
