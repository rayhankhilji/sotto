import Foundation

/// Clean dictation for regular text fields: the words as said, minus speech noise. Parakeet and Apple's
/// recogniser already punctuate, so this only takes things out and tidies: fillers ("um", "uh"),
/// comma-bounded "you know" and "like", stutters ("the the", "I want I want"), cut-off words ("wh-"),
/// spacing around punctuation, "i" on its own, and sentence capitals. It never rewords.
///
/// Deterministic, local and fast (a 120-word paragraph takes well under a millisecond), so dictation lands
/// the moment the recogniser finishes, with no model and no network.
public enum DictationCleaner {
    static let fillers: Set<String> = ["um", "umm", "uh", "uhh", "uhm", "erm", "er", "hmm", "hm", "mm", "mmm"]

    /// Words people really do say twice ("that that", "had had", "very very", "no no"); numbers are never
    /// collapsed either (phone numbers, "one one two").
    static let doubles: Set<String> = [
        "that", "had", "is", "do", "very", "really", "so", "no", "yes", "yeah", "bye", "ha", "haha", "hey", "please", "go",
        "now", "well", "wait", "tick", "tock", "knock", "blah", "la", "na", "boo",
    ]

    static let numberWords: Set<String> = [
        "zero", "oh", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "hundred", "thousand",
    ]

    /// Abbreviations a sentence doesn't end on, so the next word keeps its case.
    static let abbreviations: Set<String> = ["e.g.", "i.e.", "vs.", "mr.", "mrs.", "ms.", "dr.", "st.", "approx.", "cf.", "no."]

    public static func clean(_ text: String) -> String {
        var words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        words = dropFillers(words)
        words = dropCommaFillers(words)
        words = dropCutOffs(words)
        words = collapseRepeats(words)
        return finish(words)
    }

    /// The bare word: lowercased, without surrounding punctuation.
    static func core(_ token: String) -> String {
        token.lowercased().trimmingCharacters(in: .punctuationCharacters)
    }

    private static func endsSentence(_ token: String) -> Bool {
        guard let last = token.last, ".?!".contains(last), !token.hasSuffix("...") else { return false }
        return !abbreviations.contains(token.lowercased())
    }

    /// "so, um, we" → "so, we"; "ship it um." → "ship it."
    private static func dropFillers(_ words: [String]) -> [String] {
        var out: [String] = []
        for token in words {
            guard fillers.contains(core(token)) else {
                out.append(token)
                continue
            }
            // Keep sentence-ending punctuation the filler carried, on the word before it.
            if let last = token.last, ".?!".contains(last), let prev = out.popLast() {
                out.append(prev.trimmingCharacters(in: CharacterSet(charactersIn: ",;:")) + String(last))
            }
        }
        return out
    }

    /// ", you know," and ", like," are fillers only when commas fence them off: "it's, like, huge" loses
    /// it, "I like it" and "you know the answer" don't.
    private static func dropCommaFillers(_ words: [String]) -> [String] {
        var out: [String] = []
        var i = 0
        while i < words.count {
            let fenced = out.isEmpty || out.last?.hasSuffix(",") == true
            let length = if fenced, i + 1 < words.count, core(words[i]) == "you", words[i + 1].lowercased() == "know," { 2 }
                else if fenced, !out.isEmpty, words[i].lowercased() == "like," { 1 }
                else { 0 }
            guard length > 0 else {
                out.append(words[i])
                i += 1
                continue
            }
            // The commas fenced the filler, so they go with it: "it's, like, huge" → "it's huge".
            if let prev = out.popLast() { out.append(String(prev.dropLast())) }
            i += length
        }
        return out
    }

    /// A word cut off mid-way ("wh- what", "go- going") is a false start.
    private static func dropCutOffs(_ words: [String]) -> [String] {
        words.enumerated().filter { i, token in
            !(i + 1 < words.count && token.count > 1 && token.hasSuffix("-") && !token.hasSuffix("--"))
        }.map(\.element)
    }

    /// "the the cat" → "the cat", "I want I want to" → "I want to". The later copy is kept: it carries the
    /// punctuation that follows. A copy ending a sentence is a repeat on purpose ("Go. Go.").
    private static func collapseRepeats(_ words: [String]) -> [String] {
        var out = words
        var bare = words.map(core)
        for n in stride(from: 3, through: 1, by: -1) {
            var i = 0
            while i + 2 * n <= out.count {
                var same = true
                for k in 0..<n where bare[i + k].isEmpty || bare[i + k] != bare[i + n + k] {
                    same = false
                    break
                }
                guard same else {
                    i += 1
                    continue
                }
                // "we, we should" is a stutter; "red, green, red, green" repeats a phrase on purpose.
                let deliberate = (i..<(i + n)).contains { endsSentence(out[$0]) || (n > 1 && out[$0].hasSuffix(",")) }
                    || (i..<(i + n)).allSatisfy { doubles.contains(bare[$0]) || numberWords.contains(bare[$0]) || bare[$0].allSatisfy(\.isNumber) }
                if deliberate {
                    i += 1
                } else {
                    out.removeSubrange(i..<(i + n))
                    bare.removeSubrange(i..<(i + n))
                }
            }
        }
        return out
    }

    /// Joins the words and fixes spacing, punctuation left behind, "i", and sentence capitals.
    private static func finish(_ words: [String]) -> String {
        var tokens = words
        // Punctuation that lost its word (", so" after a dropped filler) or doubled up.
        while let first = tokens.first, first.allSatisfy({ ",;:".contains($0) }) { tokens.removeFirst() }
        if let first = tokens.first, let c = first.first, ",;:".contains(c) { tokens[0] = String(first.drop { ",;:".contains($0) }) }

        var sentenceStart = true
        for i in tokens.indices {
            var token = tokens[i]
            switch token.lowercased() {
            case "i": token = "I"
            case "i'm", "i've", "i'll", "i'd", "i’m", "i’ve", "i’ll", "i’d": token = "I" + token.dropFirst()
            default: break
            }
            if sentenceStart { token = capitalized(token) }
            tokens[i] = token
            sentenceStart = endsSentence(token)
        }

        var out = tokens.joined(separator: " ")
        for p in [",", ".", "?", "!", ";", ":"] { out = out.replacingOccurrences(of: " \(p)", with: p) }
        for (bad, good) in [(",,", ","), (",.", "."), (",?", "?"), (",!", "!"), (";.", ".")] {
            out = out.replacingOccurrences(of: bad, with: good)
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    /// Upper-cases the first letter of a plain word. Words with their own casing ("iPhone", "macOS"),
    /// numbers, paths, addresses and code stay as they are.
    private static func capitalized(_ token: String) -> String {
        guard let first = token.first, first.isLowercase else { return token }
        let body = token.dropFirst().reversed().drop { ".,?!;:".contains($0) }
        guard !body.contains(where: { $0.isUppercase || $0.isNumber || "./@_\\=(:#".contains($0) }) else { return token }
        return first.uppercased() + token.dropFirst()
    }
}
