import Foundation

/// One thing the user said and what Sotto put into their app.
public struct HistoryEntry: Codable, Sendable, Hashable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        /// Compiled for an agent.
        case prompt
        /// Clean dictation into a regular field.
        case dictation
        /// A recording with nothing in it. History shows a run of these as one row.
        case silent
    }

    public var id: UUID
    public var date: Date
    /// What the user said, as transcribed.
    public var utterance: String
    /// What was inserted.
    public var text: String
    public var kind: Kind
    public var app: AppContext?
    public var cwd: String?
    public var target: Target?
    /// `intent.outcome`: the one-line summary shown in the history list.
    public var outcome: String?
    public var terms: [TermUse]
    public var profile: String?
    /// The daemon request this came from, for `compile.retarget` while the daemon still holds its intent.
    public var requestId: String?
    /// How many of the user's phrases the intent kept (`intent.specifics.length`).
    public var specifics: Int
    public var fidelityOK: Bool
    public var edited: Bool
    public var submitted: Bool
    /// False when the card was dismissed without inserting; the prompt is kept so it can be copied or sent later.
    public var inserted: Bool
    /// The request and result exactly as sent to and received from compile.run, so the prompt can be
    /// retargeted after the daemon has forgotten it. Kept on this Mac like the rest of history.
    public var restore: RetargetRestore?
    /// The user's verdict from the card's good and bad buttons, kept on this Mac with the entry. Never sent.
    public var rating: Rating?

    public enum Rating: String, Codable, Sendable {
        case good, bad
    }

    public init(id: UUID = UUID(), date: Date, utterance: String, text: String, kind: Kind, app: AppContext? = nil,
                cwd: String? = nil, target: Target? = nil, outcome: String? = nil, terms: [TermUse] = [], profile: String? = nil,
                requestId: String? = nil, specifics: Int = 0, fidelityOK: Bool = true, edited: Bool = false, submitted: Bool = false,
                inserted: Bool = true, restore: RetargetRestore? = nil, rating: Rating? = nil) {
        self.id = id
        self.date = date
        self.utterance = utterance
        self.text = text
        self.kind = kind
        self.app = app
        self.cwd = cwd
        self.target = target
        self.outcome = outcome
        self.terms = terms
        self.profile = profile
        self.requestId = requestId
        self.specifics = specifics
        self.fidelityOK = fidelityOK
        self.edited = edited
        self.submitted = submitted
        self.inserted = inserted
        self.restore = restore
        self.rating = rating
    }

    /// The entry after `compile.retarget` answered `result` for `target`: the new prompt replaces the old
    /// (and any edit), and `restore` follows what the daemon now holds for this request.
    public func retargeted(to target: Target, result: CompiledPrompt) -> HistoryEntry {
        var e = self
        e.text = result.prompt
        e.target = target
        e.outcome = result.intent.outcome
        e.terms = result.terms
        e.profile = result.profile
        e.specifics = result.intent.specifics.count
        e.fidelityOK = result.fidelity.isClean
        e.edited = false
        e.restore = restore?.retargeted(to: target, result: result)
        return e
    }

    /// Name of the repo folder, for the history row ("sotto").
    public var repoName: String? {
        guard let cwd, !cwd.isEmpty else { return nil }
        return (cwd as NSString).lastPathComponent
    }

}

/// Local history: JSON Lines in Application Support, one entry per line, newest last.
/// Append-only on the hot path; compacted to `limit` entries when it grows past 1.5×.
/// Nothing here leaves the Mac.
public actor HistoryStore {
    public let url: URL
    public let limit: Int
    private var entries: [HistoryEntry] = []
    private var loaded = false
    private var linesOnDisk = 0

    public init(url: URL, limit: Int = 2000) {
        self.url = url
        self.limit = limit
    }

    public static func defaultURL(fileManager: FileManager = .default) -> URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Sotto", isDirectory: true).appendingPathComponent("history.jsonl")
    }

    /// Newest first.
    public func all() throws -> [HistoryEntry] {
        try loadIfNeeded()
        return entries.reversed()
    }

    public func append(_ entry: HistoryEntry) throws {
        try loadIfNeeded()
        entries.append(entry)
        var line = try Self.encoder.encode(entry)
        line.append(UInt8(ascii: "\n"))
        try ensureDirectory()
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
        } else {
            try line.write(to: url, options: .atomic)
        }
        linesOnDisk += 1
        if entries.count > limit {
            entries.removeFirst(entries.count - limit)
        }
        if linesOnDisk > limit + limit / 2 { try rewrite() }
    }

    public func delete(id: UUID) throws {
        try loadIfNeeded()
        entries.removeAll { $0.id == id }
        try rewrite()
    }

    /// Replaces the entry with the same id (a retargeted prompt), or puts a removed entry back in date
    /// order (undo delete).
    public func upsert(_ entry: HistoryEntry) throws {
        try loadIfNeeded()
        if let i = entries.firstIndex(where: { $0.id == entry.id }) {
            entries[i] = entry
        } else {
            entries.insert(entry, at: entries.firstIndex { $0.date > entry.date } ?? entries.endIndex)
        }
        try rewrite()
    }

    public func clear() throws {
        entries = []
        linesOnDisk = 0
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    private func loadIfNeeded() throws {
        guard !loaded else { return }
        loaded = true
        guard let data = try? Data(contentsOf: url) else { return }
        var parsed: [HistoryEntry] = []
        var lines = 0
        for line in data.split(separator: UInt8(ascii: "\n")) where !line.isEmpty {
            lines += 1
            // A torn last line (crash mid-write) or an entry from a future format is skipped, not fatal.
            if let e = try? Self.decoder.decode(HistoryEntry.self, from: Data(line)) { parsed.append(e) }
        }
        entries = Array(parsed.suffix(limit))
        linesOnDisk = lines
    }

    private func rewrite() throws {
        try ensureDirectory()
        var data = Data()
        for e in entries {
            data.append(try Self.encoder.encode(e))
            data.append(UInt8(ascii: "\n"))
        }
        try data.write(to: url, options: .atomic)
        linesOnDisk = entries.count
    }

    private func ensureDirectory() throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        // Seconds as a double round-trip exactly, unlike ISO 8601 strings.
        e.dateEncodingStrategy = .secondsSince1970
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }()
}

extension HistoryEntry {
    /// History search (SPEC §2.1): every word of the query appears in what was said or the prompt.
    public func matches(_ query: String) -> Bool {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return true }
        let haystack = (utterance + "\n" + text + "\n" + (outcome ?? "")).lowercased()
        return words.allSatisfy { haystack.contains($0) }
    }

    /// The list row's meta line: "Claude Code · pool-hall · 14:32".
    public func meta(calendar: Calendar = .current, locale: Locale = .current) -> String {
        var parts: [String] = []
        if let target, target.agent != .other || target.harness != nil { parts.append(target.displayName) } else if let name = app?.name { parts.append(name) }
        if let repo = repoName { parts.append(repo) }
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = locale
        f.setLocalizedDateFormatFromTemplate("jj:mm")
        parts.append(f.string(from: date))
        return parts.joined(separator: " · ")
    }
}

/// Day groups for the history list: "Today", "Yesterday", then "Mon 14 Dec". Entries keep their order.
public enum HistoryGrouping {
    public struct Group: Sendable, Equatable, Identifiable {
        public var title: String
        public var entries: [HistoryEntry]
        public var id: String { title }
    }

    public static func groups(_ entries: [HistoryEntry], now: Date = Date(), calendar: Calendar = .current,
                              locale: Locale = Locale(identifier: "en_GB")) -> [Group] {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = locale
        f.setLocalizedDateFormatFromTemplate("EEE d MMM")
        let year = DateFormatter()
        year.calendar = calendar
        year.timeZone = calendar.timeZone
        year.locale = locale
        year.setLocalizedDateFormatFromTemplate("EEE d MMM yyyy")
        var out: [Group] = []
        for e in entries {
            let title: String
            if calendar.isDate(e.date, inSameDayAs: now) {
                title = "Today"
            } else if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(e.date, inSameDayAs: y) {
                title = "Yesterday"
            } else if calendar.isDate(e.date, equalTo: now, toGranularity: .year) {
                title = f.string(from: e.date).replacingOccurrences(of: ",", with: "")
            } else {
                title = year.string(from: e.date).replacingOccurrences(of: ",", with: "")
            }
            if out.last?.title == title { out[out.count - 1].entries.append(e) } else { out.append(Group(title: title, entries: [e])) }
        }
        return out
    }
}
