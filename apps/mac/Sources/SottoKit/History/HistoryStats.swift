import Foundation

/// Home's numbers (DIRECTION-v3 §8). Counts compiled prompts for prompts and terms, every recording with
/// words in it for words said and time saved.
public enum HistoryStats {
    /// The Home stats card (DIRECTION-v3 §8): prompts written, lexicon terms added, words said, and the time
    /// saved: typing what was sent at 40 wpm, less speaking what was said at 150 wpm.
    public struct Totals: Equatable, Sendable {
        public var prompts = 0
        public var terms = 0
        public var wordsSaid = 0
        public var secondsSaved = 0.0
    }

    public static let typingWPM = 40.0
    public static let speakingWPM = 150.0

    public static func totals(_ entries: [HistoryEntry]) -> Totals {
        var t = Totals()
        for e in entries where e.kind != .silent {
            let said = words(e.utterance)
            if e.kind == .prompt {
                t.prompts += 1
                t.terms += e.terms.count
            }
            t.wordsSaid += said
            t.secondsSaved += max(0, Double(words(e.text)) / typingWPM - Double(said) / speakingWPM) * 60
        }
        return t
    }

    /// A stat as numbers each followed by its unit, so every number sets in the value style on one baseline
    /// with its unit (SPEC §4.8): 12 min → 12 "min"; 80 min → 1 "h" 20 "min"; 2 h → 2 "h".
    public struct Measure: Equatable, Sendable {
        public var value: String
        public var unit: String
    }

    /// The time saved in whole minutes, hours past the first hour.
    public static func duration(_ seconds: Double) -> [Measure] {
        let minutes = max(0, Int(seconds / 60))
        if minutes < 60 { return [Measure(value: "\(minutes)", unit: "min")] }
        let hours = Measure(value: grouped(minutes / 60), unit: "h")
        return minutes % 60 == 0 ? [hours] : [hours, Measure(value: "\(minutes % 60)", unit: "min")]
    }

    /// A count with its noun: 1 "prompt", 3,980 "prompts".
    public static func count(_ n: Int, _ noun: String) -> [Measure] {
        [Measure(value: grouped(n), unit: n == 1 ? noun : noun + "s")]
    }

    static func words(_ s: String) -> Int { s.split(whereSeparator: \.isWhitespace).count }

    /// 3980 → "3,980", the same on every locale so the line reads like the spec.
    public static func grouped(_ n: Int) -> String {
        let digits = Array(String(n))
        var out = ""
        for (i, d) in digits.enumerated() {
            if i > 0, (digits.count - i) % 3 == 0 { out.append(",") }
            out.append(d)
        }
        return out
    }
}

/// History's rows: a run of silent recordings becomes one "Nothing heard" row instead of repeating.
public enum HistoryRow: Identifiable, Equatable, Sendable {
    case entry(HistoryEntry)
    case silent(first: HistoryEntry, count: Int)

    public var id: UUID {
        switch self {
        case .entry(let e): e.id
        case .silent(let e, _): e.id
        }
    }

    public static func rows(_ entries: [HistoryEntry]) -> [HistoryRow] {
        var out: [HistoryRow] = []
        for e in entries {
            if e.kind == .silent, case .silent(let first, let n)? = out.last {
                out[out.count - 1] = .silent(first: first, count: n + 1)
            } else {
                out.append(e.kind == .silent ? .silent(first: e, count: 1) : .entry(e))
            }
        }
        return out
    }
}

/// Home's "Set up" cards (DIRECTION-v3 §8), shown until the required ones are done. GitHub is optional.
public struct SetupProgress: Equatable, Sendable {
    public enum Task: Int, CaseIterable, Sendable {
        case talkToAgent = 1, chooseModel, connectGitHub, pickAgent
        public var optional: Bool { self == .connectGitHub }
    }

    public var done: Set<Task>

    public init(prompted: Bool, hasModel: Bool, readsGitHub: Bool, choseAgent: Bool) {
        done = Set([prompted ? Task.talkToAgent : nil, hasModel ? .chooseModel : nil, readsGitHub ? .connectGitHub : nil,
                    choseAgent ? .pickAgent : nil].compactMap { $0 })
    }

    /// Every required task is done: the section goes.
    public var complete: Bool { Task.allCases.allSatisfy { $0.optional || done.contains($0) } }
    /// The highlighted card: the first task not done.
    public var next: Task? { Task.allCases.first { !done.contains($0) } }
}

extension HistoryEntry {
    /// "Typed in Notes": where a dictation landed, when the app is known.
    public var typedIn: String? {
        guard kind == .dictation, let name = app?.name?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return nil }
        return "Typed in \(name)"
    }
}

extension HistoryEntry {
    public var wordsIn: Int { HistoryStats.words(utterance) }
    public var wordsOut: Int { HistoryStats.words(text) }

    /// What happened to it: sent (inserted and submitted), inserted, or kept without inserting.
    public var result: String { inserted ? (submitted ? "sent" : "inserted") : "not inserted" }

    /// The repo it was spoken in: the last component of `cwd`.
    public var repo: String? {
        guard let cwd, !cwd.isEmpty else { return nil }
        let name = URL(fileURLWithPath: cwd).lastPathComponent
        return name.isEmpty || name == "/" ? nil : name
    }

    /// A prompt card's meta line (DIRECTION-v3 §14): "42 → 118 words · inserted · Claude Code in pool-hall".
    public var metaLine: String {
        var parts = ["\(HistoryStats.grouped(wordsIn)) → \(HistoryStats.grouped(wordsOut)) words", result]
        let agent = target?.agent ?? app?.agent
        switch (agent.map(\.productName), repo) {
        case let (name?, repo?): parts.append("\(name) in \(repo)")
        case let (name?, nil): parts.append(name)
        case let (nil, repo?): parts.append("in \(repo)")
        case (nil, nil): break
        }
        return parts.joined(separator: " · ")
    }
}

/// History's filter chips (DIRECTION-v3 §14): All, Prompts, Dictation, then one per agent that has prompts.
public enum HistoryFilter: Hashable, Sendable {
    case all, prompts, dictation
    case agent(AgentKind)

    public var title: String {
        switch self {
        case .all: "All"
        case .prompts: "Prompts"
        case .dictation: "Dictation"
        case .agent(let a): a == .geminiCLI ? "Gemini" : a.productName
        }
    }

    public func matches(_ e: HistoryEntry) -> Bool {
        switch self {
        case .all: true
        case .prompts: e.kind == .prompt
        case .dictation: e.kind == .dictation
        case .agent(let a): e.kind == .prompt && e.target?.agent == a
        }
    }

    /// The chips to show for `entries`: the fixed three and each agent prompted for, in `AgentKind` order.
    public static func chips(for entries: [HistoryEntry]) -> [HistoryFilter] {
        let agents = Set(entries.compactMap { $0.kind == .prompt ? $0.target?.agent : nil })
        return [.all, .prompts, .dictation] + AgentKind.allCases.filter { agents.contains($0) && $0 != .other }.map { .agent($0) }
    }
}
