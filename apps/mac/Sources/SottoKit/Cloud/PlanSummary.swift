import Foundation

/// The sidebar's plan card, worded from `account.usage`: Sotto Cloud with this week's numbers, or which kind
/// of model compiles. `model` is the model Auto picks ("Ollama, qwen3:8b"), shown for own keys and local models.
public struct PlanSummary: Equatable, Sendable {
    public var title: String
    public var lines: [String]
    /// Prompts used of the limit, 0...1, for the bar; nil without a limit.
    public var fraction: Double?

    public init(_ usage: AccountUsage?, model: String?, calendar: Calendar = .current, locale: Locale = .current) {
        guard let usage else {
            self.init(title: "No model yet", lines: ["Add one in Settings."], fraction: nil)
            return
        }
        switch usage.kind {
        case .ownKey:
            self.init(title: "Your own key", lines: model.map { [$0] } ?? [], fraction: nil)
        case .local:
            self.init(title: "Local model", lines: model.map { [$0] } ?? [], fraction: nil)
        case .cloud:
            var lines = [Self.count(usage.compilesUsed ?? 0, of: usage.compilesLimit, "prompt")]
            if usage.transcriptionsUsed != nil || usage.transcriptionsLimit != nil {
                lines.append(Self.count(usage.transcriptionsUsed ?? 0, of: usage.transcriptionsLimit, "transcription"))
            }
            if let reset = usage.resetDate {
                let f = DateFormatter()
                f.calendar = calendar
                f.timeZone = calendar.timeZone
                f.locale = locale
                f.setLocalizedDateFormatFromTemplate("EEE d MMM")
                lines.append("Resets \(f.string(from: reset).replacingOccurrences(of: ",", with: ""))")
            }
            let fraction = usage.compilesLimit.flatMap { $0 > 0 ? min(1, Double(usage.compilesUsed ?? 0) / Double($0)) : nil }
            self.init(title: "Sotto Cloud", lines: lines, fraction: fraction)
        }
    }

    public init(title: String, lines: [String], fraction: Double?) {
        self.title = title
        self.lines = lines
        self.fraction = fraction
    }

    /// "12 of 200 prompts", or "12 prompts this week" when there is no limit.
    static func count(_ used: Int, of limit: Int?, _ noun: String) -> String {
        guard let limit else { return "\(HistoryStats.grouped(used)) \(used == 1 ? noun : noun + "s") this week" }
        return "\(HistoryStats.grouped(used)) of \(HistoryStats.grouped(limit)) \(limit == 1 ? noun : noun + "s")"
    }
}
