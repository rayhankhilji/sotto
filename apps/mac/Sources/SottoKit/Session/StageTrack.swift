import Foundation

extension AgentKind {
    /// Chip label.
    public var shortName: String {
        switch self {
        case .claudeCode: "Claude"
        case .codex: "Codex"
        case .cursor: "Cursor"
        case .geminiCLI: "Gemini"
        case .other: "Agent"
        }
    }

    /// Full product name, for confirmations ("Inserted into Claude Code").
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

/// The compiling overlay's stage row (SPEC §1.3): only stages that really started, in order; a stage
/// appears only once it has run for 120 ms (so fast stages don't flicker), and only the latest two
/// completed stages stay.
public struct StageTrack: Sendable, Equatable {
    public struct Row: Sendable, Equatable, Identifiable {
        public var stage: CompileStage
        public var detail: String?
        public var startedAt: Date
        public var finishedAt: Date?
        public var id: CompileStage { stage }
        public var isDone: Bool { finishedAt != nil }
    }

    public static let showAfter: TimeInterval = 0.12
    public private(set) var rows: [Row] = []
    public private(set) var startedAt: Date?

    public init() {}

    public mutating func reset(at date: Date) {
        rows = []
        startedAt = date
    }

    /// A `compile.progress` notification: the previous stage finishes as the next one starts.
    public mutating func start(_ stage: CompileStage, detail: String? = nil, at date: Date) {
        if let i = rows.indices.last, rows[i].finishedAt == nil { rows[i].finishedAt = date }
        guard stage != .done, stage != .question else { return }
        rows.removeAll { $0.stage == stage }
        rows.append(Row(stage: stage, detail: detail, startedAt: date))
    }

    public func visible(at now: Date) -> [Row] {
        let done = rows.filter { r in r.finishedAt.map { $0.timeIntervalSince(r.startedAt) >= Self.showAfter } ?? false }
        let running = rows.filter { $0.finishedAt == nil && now.timeIntervalSince($0.startedAt) >= Self.showAfter }
        return Array(done.suffix(2)) + running
    }

    public func elapsed(at now: Date) -> String {
        String(format: "%.1f s", max(0, now.timeIntervalSince(startedAt ?? now)))
    }
}

extension StageTrack.Row {
    /// SPEC §1.3 copy. `repo` is the repo name when known.
    public func label(repo: String?, agent: AgentKind) -> String {
        let place = repo ?? "the repo"
        switch stage {
        case .context: return isDone ? "Read \(place)" : "Reading \(place)"
        case .lexicon:
            guard isDone else { return "Finding terms" }
            // The daemon sends "4 terms found"; the spec's copy is "4 terms to consider".
            let count = detail.flatMap { $0.split(separator: " ").first }.flatMap { Int($0) }
            guard let n = count else { return detail.flatMap { $0.isEmpty ? nil : $0.prefix(1).uppercased() + $0.dropFirst() } ?? "Terms found" }
            return n == 0 ? "No terms needed" : n == 1 ? "1 term to consider" : "\(n) terms to consider"
        case .intent: return isDone ? "Understood" : "Working out what you mean"
        case .question: return "One question"
        case .render: return isDone ? "Written" : "Writing for \(agent.shortName)"
        case .fidelity: return isDone ? "Checked" : "Checking your words are kept"
        case .done: return "Done"
        }
    }
}
