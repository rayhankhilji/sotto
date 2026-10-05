import Foundation

/// Deterministic, instant cleanup applied to every transcript (no model needed).
enum Cleanup {
    private static let artifactPattern = #"\[[^\]]*\]|\((?:music|applause|laughs?|silence|inaudible|blank_audio)[^)]*\)|\*[^*]+\*"#
    private static let fillerPattern = #"(?i)(?<![\w'])(?:um+|uh+|erm+|uhm+|hmm+|mhm|ah+)(?![\w'])[,.]?\s*"#

    static func apply(_ input: String) -> String {
        var s = input
        s = s.replacingOccurrences(of: artifactPattern, with: " ", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: fillerPattern, with: "", options: .regularExpression)
        s = applyVoiceCommands(s)
        // Whitespace & punctuation spacing.
        s = s.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #" +([,.!?;:])"#, with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: #"([,;:])(?=[^\s\d])"#, with: "$1 ", options: .regularExpression)
        s = s.replacingOccurrences(of: #",{2,}"#, with: ",", options: .regularExpression)
        s = s.replacingOccurrences(of: #"^[\s,.…]+"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #" *\n *"#, with: "\n", options: .regularExpression)
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        s = s.replacingOccurrences(of: #"\.{3,}$"#, with: ".", options: .regularExpression)
        return capitalizeSentences(s)
    }

    /// "new line", "new paragraph", spoken bullet lists.
    static func applyVoiceCommands(_ input: String) -> String {
        var s = input
        s = s.replacingOccurrences(of: #"(?i)[,.]?\s*\bnew paragraph\b[,.]?\s*"#, with: "\n\n", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?i)[,.]?\s*\bnew line\b[,.]?\s*"#, with: "\n", options: .regularExpression)
        return s
    }

    static func capitalizeSentences(_ s: String) -> String {
        guard !s.isEmpty else { return s }
        var out = ""
        var capNext = true
        for ch in s {
            if capNext, ch.isLetter {
                out.append(contentsOf: ch.uppercased())
                capNext = false
            } else {
                out.append(ch)
                if ".!?\n".contains(ch) { capNext = true }
                else if !ch.isWhitespace { capNext = false }
            }
        }
        return out
    }
}

/// Applies the user's dictionary: misspelling → correct phrase, and canonical casing for known words.
enum DictionaryApplier {
    struct Entry { let word: String; let misspelling: String? }

    static func apply(_ text: String, entries: [Entry]) -> String {
        var s = text
        // Longest phrases first so "machine learning" wins over "machine".
        for e in entries.sorted(by: { ($0.misspelling ?? $0.word).count > ($1.misspelling ?? $1.word).count }) {
            let needle = e.misspelling ?? e.word
            guard !needle.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            let pattern = #"(?i)(?<![\p{L}\p{N}])"# + NSRegularExpression.escapedPattern(for: needle) + #"(?![\p{L}\p{N}])"#
            s = s.replacingOccurrences(of: pattern, with: NSRegularExpression.escapedTemplate(for: e.word), options: .regularExpression)
        }
        return s
    }

    /// Vocabulary hint for whisper's initial prompt (proper nouns spelled right).
    static func prompt(for entries: [Entry]) -> String? {
        let words = entries.map(\.word).filter { !$0.isEmpty }.prefix(60)
        return words.isEmpty ? nil : words.joined(separator: ", ") + "."
    }
}

/// Replaces spoken snippet triggers with their expansions.
enum SnippetExpander {
    struct Item { let trigger: String; let expansion: String }

    static func apply(_ text: String, snippets: [Item]) -> String {
        var s = text
        for item in snippets.sorted(by: { $0.trigger.count > $1.trigger.count }) {
            let trigger = item.trigger.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trigger.isEmpty else { continue }
            // Whole transcript is just the trigger (with whisper's punctuation): replace it all.
            if normalize(s) == normalize(trigger) { return item.expansion }
            let words = trigger.split(separator: " ").map { NSRegularExpression.escapedPattern(for: String($0)) }
            let pattern = #"(?i)(?<![\p{L}\p{N}])"# + words.joined(separator: #"[\s,]+"#) + #"(?![\p{L}\p{N}])[.!]?"#
            s = s.replacingOccurrences(of: pattern, with: NSRegularExpression.escapedTemplate(for: item.expansion), options: .regularExpression)
        }
        return s
    }

    static func normalize(_ s: String) -> String {
        s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }
}

// MARK: - Style

enum StyleCategory: String, CaseIterable, Identifiable, Codable {
    case personal, work, email, other
    var id: String { rawValue }

    var title: String {
        switch self {
        case .personal: "Personal messages"
        case .work: "Work messages"
        case .email: "Email"
        case .other: "Other"
        }
    }
    var apps: String {
        switch self {
        case .personal: "Messages, WhatsApp, Telegram, Signal"
        case .work: "Slack, Teams, Discord, Linear"
        case .email: "Mail, Outlook, Superhuman, Spark"
        case .other: "Notes, docs and everything else"
        }
    }
}

enum StyleTone: String, CaseIterable, Identifiable, Codable {
    case formal, casual, veryCasual, excited
    var id: String { rawValue }

    var title: String {
        switch self {
        case .formal: "Formal"
        case .casual: "Casual"
        case .veryCasual: "Very casual"
        case .excited: "Excited"
        }
    }
    var detail: String {
        switch self {
        case .formal: "Polished, full punctuation"
        case .casual: "Relaxed, lighter punctuation"
        case .veryCasual: "all lowercase, minimal punctuation"
        case .excited: "Warm, more exclamation marks"
        }
    }

    func example(for category: StyleCategory) -> String {
        let base: String
        switch category {
        case .personal: base = "Hey, are you free for lunch tomorrow? Let's do 12 if that works for you."
        case .work: base = "Hey, if you're free, let's chat about the great results."
        case .email: base = "Hi Sam, it was great talking with you today. Looking forward to our next chat. Best, Alex"
        case .other: base = "So far, I am enjoying the new workout routine. I am excited for tomorrow's workout, especially after a full night of rest."
        }
        return ToneFormatter.apply(base, tone: self)
    }

    var llmInstruction: String {
        switch self {
        case .formal: "Use proper capitalization and complete punctuation. Keep a polished, professional register."
        case .casual: "Keep capitalization, use light punctuation, and drop the period at the very end. Keep it conversational."
        case .veryCasual: "Write all lowercase with minimal punctuation, like a quick text to a friend. No period at the end."
        case .excited: "Upbeat and warm. Use exclamation marks where they fit naturally, without overdoing it or adding words."
        }
    }
}

/// Rule-based tone formatting so style works instantly, even without the language model.
enum ToneFormatter {
    static func apply(_ text: String, tone: StyleTone) -> String {
        switch tone {
        case .formal:
            guard let last = text.last, !".!?…:".contains(last), text.count > 12 else { return text }
            return text + "."
        case .casual:
            return dropTrailingPeriod(text)
        case .veryCasual:
            var s = dropTrailingPeriod(text).lowercased()
            s = s.replacingOccurrences(of: #"\.\s+"#, with: " ", options: .regularExpression)
            return s
        case .excited:
            return text.hasSuffix(".") && !text.hasSuffix("..") ? String(text.dropLast()) + "!" : text
        }
    }

    private static func dropTrailingPeriod(_ s: String) -> String {
        s.hasSuffix(".") && !s.hasSuffix("..") ? String(s.dropLast()) : s
    }
}
