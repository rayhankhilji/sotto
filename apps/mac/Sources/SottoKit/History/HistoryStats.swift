import Foundation

/// History's top line (DIRECTION-v2): what was said against what was sent, because the compression is the
/// product. "142 prompts · 3,980 words said → 2,114 sent · 318 terms added". Counts compiled prompts only.
public enum HistoryStats {
    public static func line(_ entries: [HistoryEntry]) -> String? {
        let prompts = entries.filter { $0.kind == .prompt }
        guard !prompts.isEmpty else { return nil }
        let said = prompts.reduce(0) { $0 + words($1.utterance) }
        let sent = prompts.reduce(0) { $0 + words($1.text) }
        let terms = prompts.reduce(0) { $0 + $1.terms.count }
        let n = prompts.count
        return "\(grouped(n)) \(n == 1 ? "prompt" : "prompts") · \(grouped(said)) words said → \(grouped(sent)) sent · "
            + "\(grouped(terms)) \(terms == 1 ? "term" : "terms") added"
    }

    static func words(_ s: String) -> Int { s.split(whereSeparator: \.isWhitespace).count }

    /// 3980 → "3,980", the same on every locale so the line reads like the spec.
    static func grouped(_ n: Int) -> String {
        let digits = Array(String(n))
        var out = ""
        for (i, d) in digits.enumerated() {
            if i > 0, (digits.count - i) % 3 == 0 { out.append(",") }
            out.append(d)
        }
        return out
    }
}
