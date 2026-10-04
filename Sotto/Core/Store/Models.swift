import Foundation
import SwiftData

@Model
final class Dictation {
    var id: UUID = UUID()
    var createdAt: Date = Date()
    var text: String = ""
    var rawText: String = ""
    var appName: String?
    var appBundleID: String?
    var durationSeconds: Double = 0
    var wordCount: Int = 0
    var kind: String = Kind.dictation.rawValue

    enum Kind: String { case dictation, command, note }

    init(text: String, rawText: String, appName: String?, appBundleID: String?, duration: Double, kind: Kind = .dictation) {
        self.text = text
        self.rawText = rawText
        self.appName = appName
        self.appBundleID = appBundleID
        self.durationSeconds = duration
        self.wordCount = TextStats.wordCount(text)
        self.kind = kind.rawValue
    }
}

@Model
final class DictionaryEntry {
    var id: UUID = UUID()
    var createdAt: Date = Date()
    /// The word as it should be written ("Sotto", "Kubernetes").
    var word: String = ""
    /// When set, this spelling/phrase is replaced by `word` ("imo" → "in my opinion").
    var misspelling: String?
    /// Added automatically after the user corrected a dictated word.
    var learned: Bool = false

    init(word: String, misspelling: String? = nil, learned: Bool = false) {
        self.word = word
        self.learned = learned
        self.misspelling = misspelling?.isEmpty == true ? nil : misspelling
    }
}

@Model
final class Snippet {
    var id: UUID = UUID()
    var createdAt: Date = Date()
    /// Spoken cue, e.g. "my email address".
    var trigger: String = ""
    var expansion: String = ""

    init(trigger: String, expansion: String) {
        self.trigger = trigger
        self.expansion = expansion
    }
}

@Model
final class Note {
    var id: UUID = UUID()
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var body: String = ""

    init(body: String) { self.body = body }
}

enum TextStats {
    static func wordCount(_ s: String) -> Int {
        var n = 0
        s.enumerateSubstrings(in: s.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, _ in n += 1 }
        return n
    }
}

enum Persistence {
    static var supportDirectory: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Sotto", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func makeContainer() -> ModelContainer {
        let schema = Schema([Dictation.self, DictionaryEntry.self, Snippet.self, Note.self])
        let config = ModelConfiguration(schema: schema, url: supportDirectory.appendingPathComponent("Sotto.store"))
        do {
            return try ModelContainer(for: schema, configurations: [config])
        } catch {
            // A corrupt store should never keep the app from launching; start fresh in memory.
            return try! ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        }
    }
}
