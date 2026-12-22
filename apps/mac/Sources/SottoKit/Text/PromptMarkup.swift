import Foundation

/// The prompt as the card shows it: the compiler writes Markdown (`## Goal`, `- ` bullets, `` `code` ``, fenced
/// blocks, `**bold**`) or, for Claude Code, XML sections (`<goal>`…`</goal>`). Inserted, the agent reads that text
/// exactly; on the card, raw markers read as broken syntax and split the added terms' underlines. This turns the
/// text into styled runs: markers drop (backticks, asterisks, `#`s, fence lines) or become a bullet, and every run
/// shown is the prompt's own text, so the terms' ranges still line up with what's drawn.
public enum PromptMarkup {
    public struct Style: OptionSet, Sendable, Hashable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let bold = Style(rawValue: 1)
        public static let code = Style(rawValue: 2)
        public static let heading = Style(rawValue: 4)
        /// A line inside a fenced block.
        public static let codeBlock = Style(rawValue: 8)
        /// An XML section tag on its own line (`<goal>`), kept but quiet.
        public static let tag = Style(rawValue: 16)
        /// A list bullet drawn in place of `- ` or `* `.
        public static let marker = Style(rawValue: 32)
    }

    public struct Run: Sendable, Equatable {
        public var text: String
        public var style: Style
        /// The added term this run is (its first occurrence), numbered in prompt order.
        public var term: Int?
        /// The vocabulary upgrade this run is (its first occurrence): an index into the upgrades passed in.
        public var upgrade: Int?

        public init(text: String, style: Style = [], term: Int? = nil, upgrade: Int? = nil) {
            self.text = text
            self.style = style
            self.term = term
            self.upgrade = upgrade
        }

        /// Drawn with a mark: an added term or an upgrade.
        public var marked: Bool { term != nil || upgrade != nil }
    }

    /// A stretch of the prompt to mark: an added term (numbered in prompt order), an upgrade (by its index in the
    /// list passed in), or both when the upgrade's term is one Sotto added.
    struct Mark {
        var range: Range<String.Index>
        var term: Int?
        var upgrade: Int?
    }

    /// A stretch of the prompt and how to draw it. `shown` nil draws the prompt's own text for `range`.
    private struct Piece {
        var range: Range<String.Index>
        var shown: String?
        var style: Style
    }

    public static func runs(_ text: String, terms: [TermUse], upgrades: [VocabularyUpgrade] = []) -> [Run] {
        let pieces = parse(text)
        let matches = marks(text, terms: terms, upgrades: upgrades)
        var runs: [Run] = []
        for piece in pieces {
            if let shown = piece.shown {
                append(Run(text: shown, style: piece.style), to: &runs)
                continue
            }
            // Split the piece where marks start and end.
            var cursor = piece.range.lowerBound
            for m in matches where m.range.overlaps(piece.range) {
                let lo = max(m.range.lowerBound, piece.range.lowerBound), hi = min(m.range.upperBound, piece.range.upperBound)
                guard lo >= cursor else { continue }
                if cursor < lo { append(Run(text: String(text[cursor..<lo]), style: piece.style), to: &runs) }
                append(Run(text: String(text[lo..<hi]), style: piece.style, term: m.term, upgrade: m.upgrade), to: &runs)
                cursor = hi
            }
            if cursor < piece.range.upperBound {
                append(Run(text: String(text[cursor..<piece.range.upperBound]), style: piece.style), to: &runs)
            }
        }
        return runs
    }

    /// The first occurrence of each added term and each upgrade's term, in prompt order. An upgrade whose term is
    /// an added term's word rides on that term's mark; one that overlaps a term otherwise is left unmarked.
    static func marks(_ text: String, terms: [TermUse], upgrades: [VocabularyUpgrade]) -> [Mark] {
        var marks = PromptHighlights.firstOccurrences(in: text, terms: terms)
            .sorted { $0.range.lowerBound < $1.range.lowerBound }
            .enumerated().map { Mark(range: $1.range, term: $0, upgrade: nil) }
        // Upgrades as terms keyed by their index, so the highlighter's word-boundary matching finds them.
        let asTerms = upgrades.enumerated().map { TermUse(term: $1.term, entryId: "upgrade:\($0)", settles: $1.why) }
        for match in PromptHighlights.firstOccurrences(in: text, terms: asTerms) {
            guard let i = Int(match.term.entryId.dropFirst("upgrade:".count)) else { continue }
            if let j = marks.firstIndex(where: { $0.range == match.range }) {
                if marks[j].upgrade == nil { marks[j].upgrade = i }
            } else if !marks.contains(where: { $0.range.overlaps(match.range) }) {
                marks.append(Mark(range: match.range, term: nil, upgrade: i))
            }
        }
        return marks.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    /// What hovering an upgrade's mark says: "you said ‘make it not jump’ · Content moving after it first appears."
    /// `verb` is "said" on the voice card and "wrote" in the coach.
    public static func upgradeNote(_ upgrade: VocabularyUpgrade, verb: String = "said") -> String {
        let why = upgrade.why.trimmingCharacters(in: .whitespacesAndNewlines)
        let said = "you \(verb) \u{2018}\(upgrade.said)\u{2019}"
        return why.isEmpty ? said : "\(said) \u{00B7} \(why)"
    }

    /// The text as shown, for VoiceOver and tests.
    public static func shownText(_ text: String) -> String {
        runs(text, terms: []).map(\.text).joined()
    }

    /// Adjacent runs with the same style and no term merge, so the card draws as few runs as it can.
    private static func append(_ run: Run, to runs: inout [Run]) {
        guard !run.text.isEmpty else { return }
        if let last = runs.last, last.style == run.style, !last.marked, !run.marked {
            runs[runs.count - 1].text += run.text
        } else {
            runs.append(run)
        }
    }

    // MARK: Parsing

    private static func parse(_ text: String) -> [Piece] {
        var pieces: [Piece] = []
        var fence: Substring?
        var lineStart = text.startIndex
        while lineStart < text.endIndex || (lineStart == text.endIndex && pieces.isEmpty && !text.isEmpty) {
            let lineEnd = text[lineStart...].firstIndex(of: "\n") ?? text.endIndex
            let line = text[lineStart..<lineEnd]
            let trimmed = line.drop { $0 == " " || $0 == "\t" }
            let newline: Piece? = lineEnd < text.endIndex ? Piece(range: lineEnd..<text.index(after: lineEnd), shown: nil, style: []) : nil
            if let open = fence {
                if trimmed.hasPrefix(open) && trimmed.drop { $0 == open.first }.allSatisfy(\.isWhitespace) {
                    fence = nil // the closing fence line isn't drawn, nor its line break
                } else {
                    if !line.isEmpty { pieces.append(Piece(range: lineStart..<lineEnd, shown: nil, style: .codeBlock)) }
                    if let newline { pieces.append(newline) }
                }
            } else if let marker = fenceMarker(trimmed) {
                fence = marker // the opening fence line (and any language name) isn't drawn
            } else if isTagLine(trimmed) {
                pieces.append(Piece(range: lineStart..<lineEnd, shown: nil, style: .tag))
                if let newline { pieces.append(newline) }
            } else if let body = headingBody(line) {
                pieces += inline(text, body, base: .heading)
                if let newline { pieces.append(newline) }
            } else if let (indent, body) = bullet(line) {
                if indent > line.startIndex { pieces.append(Piece(range: line.startIndex..<indent, shown: nil, style: [])) }
                pieces.append(Piece(range: indent..<body.lowerBound, shown: "• ", style: .marker))
                pieces += inline(text, body, base: [])
                if let newline { pieces.append(newline) }
            } else {
                pieces += inline(text, lineStart..<lineEnd, base: [])
                if let newline { pieces.append(newline) }
            }
            if lineEnd == text.endIndex { break }
            lineStart = text.index(after: lineEnd)
        }
        return pieces
    }

    /// "```" or "~~~~" (three or more), with an optional language after it.
    private static func fenceMarker(_ line: Substring) -> Substring? {
        guard let first = line.first, first == "`" || first == "~" else { return nil }
        let run = line.prefix { $0 == first }
        guard run.count >= 3 else { return nil }
        // An info string never holds the fence character (CommonMark), so "```a```" is inline code, not a fence.
        guard !line.dropFirst(run.count).contains(first) else { return nil }
        return run
    }

    /// `<goal>`, `</done_when>`: a lone XML-style tag on its line.
    private static func isTagLine(_ line: Substring) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.hasPrefix("<"), t.hasSuffix(">"), t.count >= 3 else { return false }
        let name = t.dropFirst(t.hasPrefix("</") ? 2 : 1).dropLast()
        return !name.isEmpty && name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
    }

    /// The text after "## " (one to six #s and a space).
    private static func headingBody(_ line: Substring) -> Range<String.Index>? {
        let hashes = line.prefix { $0 == "#" }
        guard (1...6).contains(hashes.count) else { return nil }
        let rest = line[hashes.endIndex...]
        guard rest.first == " " else { return nil }
        return rest.index(after: rest.startIndex)..<line.endIndex
    }

    /// "- item" or "* item" (after any indent): where the marker starts and the item's text.
    private static func bullet(_ line: Substring) -> (String.Index, Range<String.Index>)? {
        let indent = line.firstIndex { $0 != " " && $0 != "\t" } ?? line.endIndex
        let rest = line[indent...]
        guard let c = rest.first, c == "-" || c == "*" else { return nil }
        let after = rest.index(after: rest.startIndex)
        guard after < line.endIndex, line[after] == " " else { return nil }
        return (indent, line.index(after: after)..<line.endIndex)
    }

    /// `code` and **bold** within one line. An unclosed marker stays as text.
    private static func inline(_ text: String, _ range: Range<String.Index>, base: Style) -> [Piece] {
        var pieces: [Piece] = []
        var plainStart = range.lowerBound
        var i = range.lowerBound
        func flush(to end: String.Index) {
            if plainStart < end { pieces.append(Piece(range: plainStart..<end, shown: nil, style: base)) }
        }
        while i < range.upperBound {
            let c = text[i]
            if c == "`" {
                let open = text[i...].prefix { $0 == "`" }
                let ticks = String(open)
                let contentStart = open.endIndex
                if contentStart < range.upperBound,
                   let close = text[contentStart..<range.upperBound].range(of: ticks), close.lowerBound > contentStart {
                    flush(to: i)
                    pieces.append(Piece(range: i..<contentStart, shown: "", style: base))
                    pieces.append(Piece(range: contentStart..<close.lowerBound, shown: nil, style: base.union(.code)))
                    pieces.append(Piece(range: close, shown: "", style: base))
                    i = close.upperBound
                    plainStart = i
                    continue
                }
                i = contentStart
                continue
            }
            if c == "*", text[i...].hasPrefix("**") {
                let contentStart = text.index(i, offsetBy: 2)
                if contentStart < range.upperBound,
                   let close = text[contentStart..<range.upperBound].range(of: "**"), close.lowerBound > contentStart,
                   !text[contentStart].isWhitespace {
                    flush(to: i)
                    pieces.append(Piece(range: i..<contentStart, shown: "", style: base))
                    // Code inside bold keeps working.
                    pieces += inline(text, contentStart..<close.lowerBound, base: base.union(.bold))
                    pieces.append(Piece(range: close, shown: "", style: base))
                    i = close.upperBound
                    plainStart = i
                    continue
                }
            }
            i = text.index(after: i)
        }
        flush(to: range.upperBound)
        return pieces
    }
}
