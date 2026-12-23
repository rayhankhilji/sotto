import Foundation
import Testing

/// DIRECTION-v4 acceptance: every colour, radius and type size in the window comes from the tokens through
/// `Theme`. This reads SottoUI's sources (everything outside `Theme/`, where the tokens are mapped) and fails
/// on a literal colour, a numeric corner radius or a font size that bypasses the type scale.
@Suite struct TokenLintTests {
    struct Rule {
        let name: String
        let pattern: String
    }

    static let rules = [
        Rule(name: "a literal colour", pattern: #"\bColor\s*\("#),
        Rule(name: "a named colour", pattern: #"\bColor\.(?!clear\b)[a-z]\w*"#),
        Rule(name: "a named colour", pattern: #"(?<![\w.])\.(white|black|gray|grey|red|orange|yellow|green|mint|teal|cyan|blue|indigo|purple|pink|brown)\b(?!\s*:)"#),
        Rule(name: "a hex colour", pattern: #"(#|0x)[0-9A-Fa-f]{6}\b"#),
        Rule(name: "a numeric corner radius", pattern: #"[rR]adius:\s*[1-9]"#),
        Rule(name: "a font size outside the type scale", pattern: #"\.system\s*\(\s*size:"#),
        Rule(name: "a custom font", pattern: #"\.custom\s*\("#),
        Rule(name: "a system text style outside the type scale",
             pattern: #"(?<!Theme)\.font\(\s*\.(largeTitle|title|title2|title3|headline|subheadline|body|callout|footnote|caption|caption2)\b"#),
    ]

    static let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../Sources/SottoUI").standardized

    /// Code without its comments: whole-line comments go, and a trailing `//` comment after code.
    static func code(_ line: String) -> String {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("//") || trimmed.hasPrefix("*") || trimmed.hasPrefix("/*") { return "" }
        if let range = line.range(of: " // ") { return String(line[..<range.lowerBound]) }
        return line
    }

    static func violations(in text: String, file: String) -> [String] {
        var found: [String] = []
        for (n, line) in text.components(separatedBy: "\n").enumerated() {
            let code = code(line)
            guard !code.isEmpty else { continue }
            for rule in rules where code.range(of: rule.pattern, options: .regularExpression) != nil {
                found.append("\(file):\(n + 1): \(rule.name): \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
        return found
    }

    @Test func sottoUIUsesOnlyTokens() throws {
        let files = try #require(FileManager.default.enumerator(at: Self.sources, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" && !$0.pathComponents.contains("Theme") }
        #expect(files.count > 10, "found SottoUI's sources")
        var found: [String] = []
        for url in files {
            let name = url.path.replacingOccurrences(of: Self.sources.path + "/", with: "")
            found += Self.violations(in: try String(contentsOf: url, encoding: .utf8), file: name)
        }
        #expect(found.isEmpty, "Use Theme (from Tokens) instead:\n\(found.sorted().joined(separator: "\n"))")
    }

    @Test func theLintCatchesEachKind() {
        let bad = """
            .foregroundStyle(Color(red: 1, green: 0, blue: 0))
            .fill(Color.orange)
            .background(.white)
            let hex = 0xFF8800
            RoundedRectangle(cornerRadius: 12, style: .continuous)
            .font(.system(size: 13, weight: .medium))
            .font(.custom("Syne", size: 30))
            .font(.headline)
            """
        #expect(Self.violations(in: bad, file: "Bad.swift").count == 8)
        let good = """
            .foregroundStyle(Theme.textSecondary)
            .background(Color.clear)
            .background(Theme.control, in: Theme.shape(Theme.Radius.md))
            .font(Theme.font(.label, weight: .medium))
            // A comment may say Color(red:) or #FF8800.
            .frame(width: Theme.Layout.sidebarWidth)
            """
        #expect(Self.violations(in: good, file: "Good.swift").isEmpty)
    }
}
