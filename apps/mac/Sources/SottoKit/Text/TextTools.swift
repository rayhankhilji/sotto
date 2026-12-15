import Foundation

/// Clean dictation for regular text fields: the words as said, minus speech noise.
/// Deterministic and local, so plain dictation is instant and works with no model configured.
public enum DictationCleaner {
    private static let fillers: Set<String> = ["um", "umm", "uh", "uhh", "uhm", "erm", "er", "hmm", "mm"]

    public static func clean(_ text: String) -> String {
        var words: [String] = []
        for raw in text.split(whereSeparator: \.isWhitespace) {
            let token = String(raw)
            let bare = token.lowercased().trimmingCharacters(in: .punctuationCharacters)
            if fillers.contains(bare) {
                // Keep sentence-ending punctuation the filler carried ("so, um." → "so.").
                if let last = token.last, ".?!".contains(last), !words.isEmpty, let prev = words.popLast() {
                    words.append(prev.trimmingCharacters(in: CharacterSet(charactersIn: ",;")) + String(last))
                }
                continue
            }
            words.append(token)
        }
        var out = words.joined(separator: " ")
        for p in [",", ".", "?", "!", ";", ":"] { out = out.replacingOccurrences(of: " \(p)", with: p) }
        out = out.replacingOccurrences(of: ",,", with: ",")
        if out.hasPrefix(",") { out = String(out.dropFirst()).trimmingCharacters(in: .whitespaces) }
        if let first = out.first, first.isLowercase { out = first.uppercased() + out.dropFirst() }
        return out
    }
}

/// Matches a spoken answer to one of a clarifying question's options.
public enum AnswerMatcher {
    private static let ordinals: [String: Int] = [
        "1": 0, "one": 0, "first": 0, "2": 1, "two": 1, "second": 1, "3": 2, "three": 2, "third": 2,
    ]
    private static let filler: Set<String> = [
        "the", "option", "number", "please", "go", "with", "pick", "choose", "i", "want", "lets", "let's", "lets'",
        "do", "use", "that", "a", "an", "it", "ok", "okay", "yeah", "yes", "uh", "um",
    ]

    /// Index of the option the user chose, or nil when the answer is something else (it is then sent as said).
    public static func match(_ answer: String, options: [String]) -> Int? {
        let tokens = words(answer)
        guard !tokens.isEmpty, !options.isEmpty else { return nil }

        // "the second one", "option 2", "last": only ordinals and filler words.
        let ordinalTokens = tokens.filter { ordinals[$0] != nil || $0 == "last" }
        let rest = tokens.filter { ordinals[$0] == nil && $0 != "last" && !filler.contains($0) }
        if rest.isEmpty, let token = ordinalTokens.last(where: { $0 != "one" }) ?? ordinalTokens.last {
            let pick = token == "last" ? options.count - 1 : ordinals[token] ?? 0
            return pick < options.count ? pick : nil
        }

        // Otherwise, the option whose distinctive words the answer covers best.
        let answerSet = Set(tokens.filter { !filler.contains($0) })
        let scores = options.map { option -> Double in
            let optionWords = Set(words(option).filter { !filler.contains($0) })
            guard !optionWords.isEmpty else { return 0 }
            return Double(optionWords.intersection(answerSet).count) / Double(min(optionWords.count, max(answerSet.count, 1)))
        }
        guard let best = scores.indices.max(by: { scores[$0] < scores[$1] }), scores[best] >= 0.5 else { return nil }
        let runnerUp = scores.enumerated().filter { $0.offset != best }.map(\.element).max() ?? 0
        return scores[best] > runnerUp ? best : nil
    }

    static func words(_ s: String) -> [String] {
        s.lowercased().split { !($0.isLetter || $0.isNumber || $0 == "'") }.map(String.init)
    }
}

/// A lexicon term found in the compiled prompt, for highlighting.
public struct TermMatch: Sendable, Equatable {
    public var range: Range<String.Index>
    public var term: TermUse
}

public enum TermHighlighter {
    /// Every occurrence of each added term in `prompt`, case-insensitive, on word boundaries,
    /// longest term first so "global illumination" wins over "illumination". Sorted by position.
    public static func matches(in prompt: String, terms: [TermUse]) -> [TermMatch] {
        var found: [TermMatch] = []
        for term in terms.sorted(by: { $0.term.count > $1.term.count }) where !term.term.isEmpty {
            var searchStart = prompt.startIndex
            while let r = prompt.range(of: term.term, options: [.caseInsensitive], range: searchStart..<prompt.endIndex) {
                searchStart = r.upperBound
                guard isBoundary(prompt, before: r.lowerBound), isBoundary(prompt, after: r.upperBound) else { continue }
                guard !found.contains(where: { $0.range.overlaps(r) }) else { continue }
                found.append(TermMatch(range: r, term: term))
            }
        }
        return found.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    private static func isBoundary(_ s: String, before i: String.Index) -> Bool {
        guard i > s.startIndex else { return true }
        let c = s[s.index(before: i)]
        return !(c.isLetter || c.isNumber)
    }

    private static func isBoundary(_ s: String, after i: String.Index) -> Bool {
        guard i < s.endIndex else { return true }
        let c = s[i]
        return !(c.isLetter || c.isNumber)
    }
}

/// The card's fidelity line (SPEC §1.5): "1 term added · 4 phrases kept", or the warning.
/// Short briefs weave the user's words into the prose and keep no separate phrases; the fidelity check
/// still ran, so the second half says so: "2 terms added · your words checked".
public enum FidelitySummary {
    public static func line(terms: Int, specifics: Int) -> String {
        let added = terms == 0 ? "No terms added" : terms == 1 ? "1 term added" : "\(terms) terms added"
        let words = specifics == 0 ? "your words checked" : specifics == 1 ? "1 phrase kept" : "\(specifics) phrases kept"
        return "\(added) · \(words)"
    }

    public static let warning = "One of your phrases changed. Check before sending."
}

public enum Format {
    /// "640 ms" under a second, "1.2 s" above (SPEC §2.2 provider status).
    public static func latency(ms: Double) -> String {
        ms < 1000 ? "\(Int(ms.rounded())) ms" : String(format: "%.1f s", ms / 1000)
    }

    /// "localhost:11434" from a base URL, for provider detail lines.
    public static func host(_ baseURL: String?) -> String? {
        guard let baseURL, let url = URL(string: baseURL), let host = url.host else { return nil }
        return url.port.map { "\(host):\($0)" } ?? host
    }
}

public enum PromptHighlights {
    /// The first occurrence of each added term (SPEC §1.5 highlights only the first), in prompt order.
    public static func firstOccurrences(in text: String, terms: [TermUse]) -> [TermMatch] {
        var seen = Set<String>()
        return TermHighlighter.matches(in: text, terms: terms).filter { seen.insert($0.term.entryId).inserted }
    }
}
