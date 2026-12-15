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

/// The pill's mono label (DIRECTION-v2): lowercase, a few words, what Sotto is doing right now.
public enum PillLabel {
    /// Listening: the repo, else the agent, else nothing.
    public static func listening(repo: String?, agent: AgentKind?) -> String? {
        if let repo, !repo.isEmpty { return repo }
        return agent.map { $0.productName.lowercased() }
    }

    /// Compiling: one line per stage, "pool-hall · 4 terms" once the lexicon has spoken.
    public static func compiling(stage: CompileStage?, detail: String?, repo: String?, agent: AgentKind, dictating: Bool) -> String {
        if dictating { return "cleaning up" }
        let place = repo ?? "context"
        switch stage {
        case nil, .context: return "reading \(place)"
        case .lexicon:
            // The daemon's detail is "4 terms found".
            guard let n = detail.flatMap({ $0.split(separator: " ").first }).flatMap({ Int($0) }) else { return "finding terms" }
            let terms = n == 0 ? "no terms" : n == 1 ? "1 term" : "\(n) terms"
            return repo.map { "\($0) · \(terms)" } ?? terms
        case .intent: return "working out what you mean"
        case .render: return "writing for \(agent.shortName.lowercased())"
        case .fidelity: return "checking your words"
        case .question: return "one question"
        case .done: return "done"
        }
    }

    /// After a paste: "inserted · 2 terms".
    public static func inserted(terms: Int) -> String {
        switch terms {
        case 0: "inserted"
        case 1: "inserted · 1 term"
        default: "inserted · \(terms) terms"
        }
    }

    /// A stage label only changes once its stage has run this long, so fast stages never flicker.
    public static let showAfter: Duration = .milliseconds(120)
}
