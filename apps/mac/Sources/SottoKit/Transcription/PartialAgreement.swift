import Foundation

/// Turns successive whole-recording guesses into live words. A word is confirmed once two guesses in a
/// row agree on it and on everything before it (local agreement, as in streaming Whisper). Confirmed
/// words never change afterwards; the rest of the newest guess is volatile.
public struct PartialAgreement: Sendable, Equatable {
    public private(set) var confirmed: [String] = []
    private var previous: [String] = []

    public init() {}

    public mutating func update(with hypothesis: String) -> Transcript {
        let words = hypothesis.split(whereSeparator: \.isWhitespace).map(String.init)
        var agreed = 0
        while agreed < min(words.count, previous.count), Self.same(words[agreed], previous[agreed]) { agreed += 1 }
        // The last word of a guess is often cut off mid-word, so the newest word stays volatile until
        // a longer recording carries it.
        agreed = min(agreed, max(words.count - 1, 0))
        if agreed > confirmed.count { confirmed += words[confirmed.count..<agreed] }
        previous = words
        let tail = words.count > confirmed.count ? words[confirmed.count...].joined(separator: " ") : ""
        return Transcript(confirmed: confirmed.joined(separator: " "), volatile: tail)
    }

    /// Words match when they differ only in case or surrounding punctuation ("today" and "Today.").
    static func same(_ a: String, _ b: String) -> Bool {
        a.lowercased().trimmingCharacters(in: .punctuationCharacters) == b.lowercased().trimmingCharacters(in: .punctuationCharacters)
    }
}
