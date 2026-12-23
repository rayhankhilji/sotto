import Foundation

/// The prompt as the card draws it (SPEC §3.5): the string exactly as returned, with the terms Sotto added
/// numbered in prompt order (first occurrence only) so each can carry its underline.
public enum PromptSegments {
    public enum Kind: Sendable, Equatable { case plain, term(Int) }

    public struct Segment: Sendable, Equatable {
        public var kind: Kind
        public var text: String
    }

    public static func split(_ text: String, terms: [TermUse]) -> [Segment] {
        var out: [Segment] = []
        var cursor = text.startIndex
        for (i, match) in PromptHighlights.firstOccurrences(in: text, terms: terms).sorted(by: { $0.range.lowerBound < $1.range.lowerBound }).enumerated() {
            guard match.range.lowerBound >= cursor else { continue }
            if cursor < match.range.lowerBound { out.append(Segment(kind: .plain, text: String(text[cursor..<match.range.lowerBound]))) }
            out.append(Segment(kind: .term(i), text: String(text[match.range])))
            cursor = match.range.upperBound
        }
        if cursor < text.endIndex { out.append(Segment(kind: .plain, text: String(text[cursor...]))) }
        return out
    }
}

/// When the added-term underlines draw in (SPEC §3.5): from 620 ms after the morph begins, each term's
/// 1.5 pt underline sweeps left to right over 240 ms on `Easing.out`, 80 ms after the one before.
/// `elapsed` is seconds since the card appeared; the prompt's `TextRenderer` reads it every frame.
public enum PromptLanding {
    public static let start = 0.62
    public static let underline = 0.24
    public static let underlineGap = 0.08

    /// 0…1 for term `j`'s underline.
    public static func underline(_ j: Int, at elapsed: Double) -> Double {
        let begin = start + Double(j) * (underline + underlineGap)
        return CubicBezier.value(x1: 0.22, y1: 1, x2: 0.36, y2: 1, at: (elapsed - begin) / underline)
    }

    public static func duration(terms: Int) -> Double {
        start + Double(terms) * (underline + underlineGap)
    }
}
