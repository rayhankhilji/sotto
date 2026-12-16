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

    /// "1 hr 20 min", "12 min", "under a minute".
    public static func duration(_ seconds: Double) -> (value: String, unit: String)? {
        let minutes = Int(seconds / 60)
        guard minutes > 0 else { return nil }
        if minutes < 60 { return ("\(minutes)", "min") }
        return ("\(minutes / 60)", minutes % 60 == 0 ? "hr" : "hr \(minutes % 60) min")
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
