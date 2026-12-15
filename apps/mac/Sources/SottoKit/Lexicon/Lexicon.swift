import Foundation

/// One curated term (`lexicons/<field>.json`, schema in `lexicons/lexicon.schema.json`).
public struct LexiconEntry: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var term: String
    public var field: String
    public var aliases: [String]
    public var definition: String
    public var settles: String
    public var implies: String
    public var stackHints: [String]
    public var sources: [String]
}

public struct Lexicon: Codable, Sendable, Hashable, Identifiable {
    public var field: String
    public var title: String
    public var version: Int
    public var entries: [LexiconEntry]
    public var id: String { field }
}

/// The lexicons bundled with the app (Contents/Resources/Lexicons), the same files the daemon is built with.
/// Read-only in v1: the Lexicon window browses them.
public enum LexiconLibrary {
    public static func load(from directory: URL) throws -> [Lexicon] {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" && !$0.lastPathComponent.hasSuffix(".schema.json") }
        return try files.map { try JSONDecoder().decode(Lexicon.self, from: Data(contentsOf: $0)) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    /// Entries whose term or any alias contains the query, terms first.
    public static func search(_ query: String, in entries: [LexiconEntry]) -> [LexiconEntry] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return entries }
        let byTerm = entries.filter { $0.term.lowercased().contains(q) }
        let byAlias = entries.filter { e in !byTerm.contains(e) && e.aliases.contains { $0.lowercased().contains(q) } }
        return byTerm + byAlias
    }
}
