import Foundation

/// The prompt as the sheet draws it: plain text, section labels ("Done when", `<task>`, "## Goal") in a
/// quieter ink, and the terms Sotto added, numbered in prompt order (first occurrence only).
public enum PromptSegments {
    public enum Kind: Sendable, Equatable { case plain, label, term(Int) }

    public struct Segment: Sendable, Equatable {
        public var kind: Kind
        public var text: String
    }

    public static func split(_ text: String, terms: [TermUse]) -> [Segment] {
        let termRanges = PromptHighlights.firstOccurrences(in: text, terms: terms).enumerated().map { ($1.range, Kind.term($0)) }
        let labels = labelRanges(in: text).filter { r in !termRanges.contains { $0.0.overlaps(r) } }.map { ($0, Kind.label) }
        var out: [Segment] = []
        var cursor = text.startIndex
        for (range, kind) in (termRanges + labels).sorted(by: { $0.0.lowerBound < $1.0.lowerBound }) {
            if cursor < range.lowerBound { out.append(Segment(kind: .plain, text: String(text[cursor..<range.lowerBound]))) }
            out.append(Segment(kind: kind, text: String(text[range])))
            cursor = range.upperBound
        }
        if cursor < text.endIndex { out.append(Segment(kind: .plain, text: String(text[cursor...]))) }
        return out
    }

    /// XML tags anywhere (`<task>`, `</context>`), Markdown headings, and short "Done when:" lines.
    static func labelRanges(in text: String) -> [Range<String.Index>] {
        var out: [Range<String.Index>] = []
        var search = text.startIndex
        while let open = text[search...].firstIndex(of: "<"), let close = text[open...].firstIndex(of: ">") {
            let inner = text[text.index(after: open)..<close]
            let name = inner.hasPrefix("/") ? inner.dropFirst() : inner[...]
            if !name.isEmpty, name.count <= 32, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }) {
                out.append(open..<text.index(after: close))
            }
            search = text.index(after: open)
        }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let heading = trimmed.hasPrefix("#") && trimmed.drop(while: { $0 == "#" }).hasPrefix(" ")
            let colonLine = trimmed.hasSuffix(":") && trimmed.count <= 32 && trimmed.first?.isUppercase == true
                && !trimmed.dropLast().contains(where: { ".:".contains($0) })
            if (heading || colonLine), !line.isEmpty { out.append(line.startIndex..<line.endIndex) }
        }
        return out.reduce(into: []) { acc, r in if !acc.contains(where: { $0.overlaps(r) }) { acc.append(r) } }
    }
}

/// When the added-term underlines draw in (DIRECTION-v3 §2): after the card's content has blurred in,
/// each term's 1.5 pt underline draws left to right, one after another. `elapsed` is seconds since the
/// card appeared; the prompt's `TextRenderer` reads it every frame.
public enum PromptLanding {
    /// The card's content finishes blurring in about here (morph, then an 80 ms staggered blur-in).
    public static let start = 0.42
    public static let underline = 0.22
    public static let underlineGap = 0.05

    /// 0…1 for term `j`'s underline.
    public static func underline(_ j: Int, at elapsed: Double) -> Double {
        let begin = start + Double(j) * (underline + underlineGap)
        return CubicBezier.value(x1: 0.22, y1: 1, x2: 0.36, y2: 1, at: (elapsed - begin) / underline)
    }

    public static func duration(terms: Int) -> Double {
        start + Double(terms) * (underline + underlineGap)
    }
}
