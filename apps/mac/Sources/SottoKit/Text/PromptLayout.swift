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

/// When each part of the prompt lands on the sheet (DIRECTION-v2 "Sheet content", "Term underline").
/// `elapsed` is seconds since the morph started; the sheet's `TextRenderer` reads it every frame.
public enum PromptLanding {
    /// Content starts fading in 90 ms after the morph starts.
    public static let start = 0.09
    public static let lineStagger = 0.014
    public static let maxStaggered = 12
    public static let underline = 0.18
    public static let underlineGap = 0.04

    /// 0…1 (springy) for visual line `i`.
    public static func line(_ i: Int, at elapsed: Double) -> Double {
        SpringCurve.snappy.value(at: elapsed - start - Double(min(i, maxStaggered)) * lineStagger)
    }

    /// When the lines have landed and the underlines begin. `lines` is the prompt's line count.
    public static func underlinesBegin(lines: Int) -> Double {
        start + Double(min(max(lines - 1, 0), maxStaggered)) * lineStagger + 0.2
    }

    /// 0…1 for term `j`'s underline: swept left to right, one after another.
    public static func underline(_ j: Int, lines: Int, at elapsed: Double) -> Double {
        let begin = underlinesBegin(lines: lines) + Double(j) * (underline + underlineGap)
        return CubicBezier.value(x1: 0.22, y1: 1, x2: 0.36, y2: 1, at: (elapsed - begin) / underline)
    }

    public static func duration(lines: Int, terms: Int) -> Double {
        max(underlinesBegin(lines: lines) + Double(terms) * (underline + underlineGap), start + SpringCurve.snappy.settleTime
            + Double(min(lines, maxStaggered)) * lineStagger)
    }
}

/// The live-words capsule: the last ~70 characters of what's been heard, as words with stable ids so new
/// ones can animate in. `clipped` says older words were dropped (the capsule fades its left edge).
public enum LiveWords {
    public struct Word: Sendable, Equatable, Identifiable {
        public var id: Int
        public var text: String
        /// Still being recognised: drawn quieter.
        public var volatile: Bool
    }

    public static func window(settled: String, tail: String, maxCharacters: Int = 70) -> (words: [Word], clipped: Bool) {
        let stable = settled.split(whereSeparator: \.isWhitespace).map { ($0, false) }
        let moving = tail.split(whereSeparator: \.isWhitespace).map { ($0, true) }
        let all = (stable + moving).enumerated().map { Word(id: $0, text: String($1.0), volatile: $1.1) }
        var kept: [Word] = []
        var length = 0
        for word in all.reversed() {
            let next = length + word.text.count + (kept.isEmpty ? 0 : 1)
            if next > maxCharacters, !kept.isEmpty { break }
            kept.insert(word, at: 0)
            length = next
        }
        return (kept, kept.count < all.count)
    }
}
