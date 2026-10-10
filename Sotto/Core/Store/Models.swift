import Foundation
import SwiftData
import AVFoundation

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
    /// "ok", or "failed" when transcription didn't succeed (the audio is kept so it can be retried).
    var status: String = "ok"
    var errorMessage: String?
    /// File name in `Recordings.directory`, when the audio was kept.
    var audioFile: String?
    /// Stop-talking → text-in-place, in milliseconds (0 when unknown).
    var latencyMs: Int = 0

    enum Kind: String { case dictation, command, note }

    var failed: Bool { status == "failed" }
    var audioURL: URL? { audioFile.map { Recordings.directory.appendingPathComponent($0) }.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil } }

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

/// Audio of recent dictations (FLAC), so a failed one can be retried and any can be played back.
/// Kept for 14 days, at most 300 clips.
enum Recordings {
    static var directory: URL {
        let url = Persistence.supportDirectory.appendingPathComponent("Recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Writes in the background; returns the file name immediately.
    static func save(_ samples: [Float], id: UUID) -> String {
        let name = "\(id.uuidString).flac"
        let url = directory.appendingPathComponent(name)
        Task.detached(priority: .utility) {
            let data = AudioEncoder.flac(samples) ?? AudioEncoder.wav(samples)
            try? data.write(to: url, options: .atomic)
            prune()
        }
        return name
    }

    static func load(_ url: URL) -> [Float]? {
        guard let file = try? AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false),
              let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: buf)) != nil, let ch = buf.floatChannelData?[0] else { return nil }
        return Array(UnsafeBufferPointer(start: ch, count: Int(buf.frameLength)))
    }

    static func delete(_ name: String?) {
        guard let name else { return }
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
    }

    static func deleteAll() {
        try? FileManager.default.removeItem(at: directory)
    }

    static func prune() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let dated = files.map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
            .sorted { $0.1 > $1.1 }
        let cutoff = Date().addingTimeInterval(-14 * 86_400)
        for (i, (url, date)) in dated.enumerated() where i >= 300 || date < cutoff { try? fm.removeItem(at: url) }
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
