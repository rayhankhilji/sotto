import Foundation

/// What the agents on this Mac used (SPEC §4.8): tokens and API-price cost per day, agent and project, read by
/// the engine from each agent's own local logs, and the Claude and ChatGPT plan windows. Nothing here is sent
/// anywhere. The engine builds a `Report` from `usage.summary` and `usage.limits` (apps/usage/RPC.md, "Mapping
/// to the app's TokenUsage.Report"); `TokenUsageSource` is the seam the app reads it through, and the functions
/// below turn it into the page's, the Home pill's and the menu's text.
public enum TokenUsage {
    /// The page's period segment.
    public static let periods = [7, 30, 90]
    public static let defaultPeriod = 30
    /// Read on launch and this often while the window or the menu is open.
    public static let refreshInterval: Duration = .seconds(60)
    /// From this share of a window, its meter and reset turn `danger` and read "Near limit".
    public static let nearLimit = 0.9

    public struct Report: Codable, Sendable, Equatable {
        /// Claude and ChatGPT, connected or not.
        public var plans: [Plan]
        /// One entry per day of the period, oldest first; the last is today so far.
        public var daily: [Day]
        /// One entry per agent and one for Sotto's own compiles, in any order.
        public var agents: [Share]
        public var projects: [Project]
        /// Agents whose logs carry no token counts (Cursor): shown greyed with "No local logs", never estimated,
        /// and left out of the totals and the project stacks.
        public var withoutLogs: [AgentKind]

        public init(plans: [Plan], daily: [Day], agents: [Share], projects: [Project], withoutLogs: [AgentKind] = []) {
            self.plans = plans
            self.daily = daily
            self.agents = agents
            self.projects = projects
            self.withoutLogs = withoutLogs
        }

        /// No tokens logged in the period by any agent or by Sotto: the page shows its empty state under the plans.
        public var isEmpty: Bool { daily.allSatisfy { $0.tokens == 0 } && agents.allSatisfy { $0.tokens == 0 } }

        private enum CodingKeys: String, CodingKey { case plans, daily, agents, projects, withoutLogs }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            // An entry a newer engine shapes differently (a third service, a new window) is dropped, not the page.
            plans = try c.decode(Lossy<Plan>.self, forKey: .plans).values
            daily = try c.decode(Lossy<Day>.self, forKey: .daily).values
            agents = try c.decode(Lossy<Share>.self, forKey: .agents).values
            projects = try c.decode(Lossy<Project>.self, forKey: .projects).values
            withoutLogs = try c.decodeIfPresent([AgentKind].self, forKey: .withoutLogs) ?? []
        }
    }

    public enum Service: String, Codable, Sendable, CaseIterable {
        case claude, chatgpt

        public var title: String { self == .claude ? "Claude" : "ChatGPT" }
        /// The agent whose icon stands for the service.
        public var agent: AgentKind { self == .claude ? .claudeCode : .codex }
    }

    public struct Plan: Codable, Sendable, Equatable {
        /// `usage.limits` provider status: fresh, older than 30 minutes, no reading, or the opt-in check failed.
        public enum Status: String, Codable, Sendable { case available, stale, unavailable, error }

        public var service: Service
        /// The plan's own name as the service gives it ("Max 5×", "Pro").
        public var name: String?
        /// The session and weekly windows; nil when the plan can't be read, never a guess.
        public var windows: [Window]?
        public var status: Status?
        /// Why there's no reading (`statusline-not-captured`, `no-codex-sessions`, …) and the engine's own line.
        public var reason: String?
        public var message: String?
        /// When the reading was taken, RFC 3339 (shown when stale).
        public var observedAt: String?

        private enum CodingKeys: String, CodingKey { case service, name, windows, status, reason, message, observedAt }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            service = try c.decode(Service.self, forKey: .service)
            name = try c.decodeIfPresent(String.self, forKey: .name)
            windows = try c.decodeIfPresent(Lossy<Window>.self, forKey: .windows)?.values
            // A status this build doesn't know reads as none: the windows, if any, still show.
            status = (try? c.decodeIfPresent(Status.self, forKey: .status)) ?? nil
            reason = try c.decodeIfPresent(String.self, forKey: .reason)
            message = try c.decodeIfPresent(String.self, forKey: .message)
            observedAt = try c.decodeIfPresent(String.self, forKey: .observedAt)
        }

        public init(service: Service, name: String?, windows: [Window]?, status: Status? = nil, reason: String? = nil,
                    message: String? = nil, observedAt: String? = nil) {
            self.service = service
            self.name = name
            self.windows = windows
            self.status = status
            self.reason = reason
            self.message = message
            self.observedAt = observedAt
        }

        /// Claude's meters come from its status line once the user routes it through Sotto (RPC.md).
        public var needsStatusLine: Bool { service == .claude && windows == nil && (reason == nil || reason == "statusline-not-captured") }
    }

    public struct Window: Codable, Sendable, Equatable {
        public enum Kind: String, Codable, Sendable { case session, week }
        public var kind: Kind
        /// The share used, 0…1.
        public var used: Double
        /// When the window resets, ISO 8601; empty when it has reset since the reading (`used` is then 0).
        public var resetsAt: String

        private enum CodingKeys: String, CodingKey { case kind, used, resetsAt }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            kind = try c.decode(Kind.self, forKey: .kind)
            used = try c.decode(Double.self, forKey: .used)
            resetsAt = try c.decodeIfPresent(String.self, forKey: .resetsAt) ?? ""
        }

        public init(kind: Kind, used: Double, resetsAt: String) {
            self.kind = kind
            self.used = used
            self.resetsAt = resetsAt
        }

        public var resetDate: Date? { TokenUsage.parseInstant(resetsAt) }
        public var hasResetSinceReading: Bool { resetsAt.isEmpty }
    }

    /// Who spent the tokens: an agent, or Sotto compiling prompts. On the wire, the agent's id (any id) or "sotto".
    public enum Spender: Codable, Sendable, Hashable {
        case agent(AgentKind)
        case sotto

        public init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            // Any other id is an agent, known to this build or not: a newer engine's agents still count.
            self = raw == "sotto" ? .sotto : .agent(AgentKind(rawValue: raw))
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.singleValueContainer()
            switch self {
            case .agent(let a): try c.encode(a.rawValue)
            case .sotto: try c.encode("sotto")
            }
        }
    }

    public struct Day: Codable, Sendable, Equatable {
        /// The local calendar day, "2026-12-16".
        public var date: String
        public var tokens: Int
        /// At API prices; nil when none of the day's tokens can be priced.
        public var cost: Double?
        public var topSpender: Spender?

        public init(date: String, tokens: Int, cost: Double?, topSpender: Spender?) {
            self.date = date
            self.tokens = tokens
            self.cost = cost
            self.topSpender = topSpender
        }
    }

    public struct Share: Codable, Sendable, Equatable {
        public var spender: Spender
        public var tokens: Int
        /// At API prices; nil when none of the agent's requests could be priced: the row shows no cost, not $0.00.
        public var cost: Double?

        public init(spender: Spender, tokens: Int, cost: Double?) {
            self.spender = spender
            self.tokens = tokens
            self.cost = cost
        }
    }

    public struct Project: Codable, Sendable, Equatable {
        public var name: String
        public var agents: [AgentKind]
        public var tokens: Int

        public init(name: String, agents: [AgentKind], tokens: Int) {
            self.name = name
            self.agents = agents
            self.tokens = tokens
        }
    }

    // MARK: Reading a report

    /// The window closest to its limit across connected plans, for the Home pill.
    public static func closest(_ plans: [Plan]) -> (plan: Plan, window: Window)? {
        plans.flatMap { plan in (plan.windows ?? []).map { (plan: plan, window: $0) } }
            .max { $0.window.used < $1.window.used }
    }

    /// The split's rows: agents by tokens, most first, then Sotto's compiles last.
    public static func split(_ shares: [Share]) -> [Share] {
        shares.filter { $0.spender != .sotto }.sorted { $0.tokens > $1.tokens } + shares.filter { $0.spender == .sotto }
    }

    /// The agents to show as "No local logs": those the report names, less any that did log tokens.
    public static func unlogged(_ report: Report) -> [AgentKind] {
        let logged = Set(report.agents.map(\.spender))
        return report.withoutLogs.filter { !logged.contains(.agent($0)) }
    }

    /// A project's agent stack, without agents that keep no logs.
    public static func stack(_ project: Project, in report: Report) -> [AgentKind] {
        project.agents.filter { !report.withoutLogs.contains($0) }
    }

    /// "Last read 14:02": a stale reading's time, local.
    public static func observed(_ plan: Plan, calendar: Calendar = .current) -> String? {
        guard plan.status == .stale, let date = plan.observedAt.flatMap(parseInstant) else { return nil }
        let p = calendar.dateComponents([.hour, .minute], from: date)
        guard let h = p.hour, let m = p.minute else { return nil }
        return "Last read \(String(format: "%02d:%02d", h, m))"
    }

    /// A row's share of the period, 0…1, for its bar.
    public static func fraction(_ share: Share, of shares: [Share]) -> Double {
        let total = shares.reduce(0) { $0 + $1.tokens }
        return total > 0 ? Double(share.tokens) / Double(total) : 0
    }

    /// "38.0M tokens · $48.57 at API prices", or without the cost when nothing could be priced.
    public static func totals(_ report: Report) -> String {
        let tokens = report.daily.reduce(0) { $0 + $1.tokens }
        let costs = report.daily.compactMap(\.cost)
        let head = "\(Self.tokens(tokens)) tokens"
        return costs.isEmpty ? head : "\(head) · \(cost(costs.reduce(0, +))) at API prices"
    }

    /// "Peak 2.2M on 18 Nov": the busiest day, or nil before any tokens.
    public static func peak(_ days: [Day]) -> String? {
        guard let top = days.max(by: { $0.tokens < $1.tokens }), top.tokens > 0 else { return nil }
        return "Peak \(tokens(top.tokens)) on \(dayLabel(top.date))"
    }

    // MARK: Text

    /// 920 → "920", 920 400 → "920k", 38 012 000 → "38.0M": k with no decimal, M with one.
    public static func tokens(_ n: Int) -> String {
        if n < 1000 { return "\(max(n, 0))" }
        let k = (Double(n) / 1000).rounded()
        if k < 1000 { return "\(Int(k))k" }
        let m = (Double(n) / 100_000).rounded() / 10
        return String(format: "%.1fM", m)
    }

    /// "$48.57", "$1,204.10".
    public static func cost(_ dollars: Double) -> String {
        let cents = Int((max(dollars, 0) * 100).rounded())
        return "$\(HistoryStats.grouped(cents / 100)).\(String(format: "%02d", cents % 100))"
    }

    /// "62%".
    public static func percent(_ used: Double) -> String {
        "\(Int((min(max(used, 0), 1) * 100).rounded()))%"
    }

    public static func isNearLimit(_ window: Window) -> Bool { window.used >= nearLimit }

    /// "Session, 5 hours" or "This week".
    public static func label(_ kind: Window.Kind) -> String {
        kind == .session ? "Session, 5 hours" : "This week"
    }

    /// When a window resets: a countdown for the session ("1 h 48 min", "3 h 05 min", "12 min"), the weekday and
    /// time for the week ("Mon 09:00"). nil when the time can't be read.
    public static func resetTime(_ window: Window, now: Date, calendar: Calendar = .current) -> String? {
        guard let date = window.resetDate else { return nil }
        switch window.kind {
        case .session:
            let minutes = max(0, Int((date.timeIntervalSince(now) / 60).rounded(.up)))
            if minutes < 1 { return "under a minute" }
            if minutes < 60 { return "\(minutes) min" }
            return "\(minutes / 60) h \(String(format: "%02d", minutes % 60)) min"
        case .week:
            let parts = calendar.dateComponents([.weekday, .hour, .minute], from: date)
            let names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
            guard let weekday = parts.weekday, let hour = parts.hour, let minute = parts.minute else { return nil }
            return "\(names[(weekday - 1) % 7]) \(String(format: "%02d:%02d", hour, minute))"
        }
    }

    /// `resetLine` and then shorter forms of it, longest first, for a card too narrow for the whole line (no
    /// ellipses, SPEC §4.9): "Near limit · Resets Thu 14:00", "Near limit · Thu 14:00", "Near limit".
    public static func resetLines(_ window: Window, now: Date, calendar: Calendar = .current) -> [String] {
        let full = resetLine(window, now: now, calendar: calendar)
        guard !window.hasResetSinceReading, let time = resetTime(window, now: now, calendar: calendar) else { return [full] }
        let short = window.kind == .session ? "in \(time)" : time
        return isNearLimit(window) ? [full, "Near limit · \(short)", "Near limit"] : [full, short.prefix(1).uppercased() + short.dropFirst()]
    }

    /// The chart's gridline labels: whole millions without a decimal ("3M"), the rest as `tokens`.
    public static func axis(_ n: Int) -> String {
        guard n >= 1_000_000, n % 1_000_000 == 0 else { return tokens(n) }
        return "\(n / 1_000_000)M"
    }

    /// "Resets in 1 h 48 min", "Resets Mon 09:00", or "Near limit · Resets Thu 14:00" from 90%.
    public static func resetLine(_ window: Window, now: Date, calendar: Calendar = .current) -> String {
        if window.hasResetSinceReading { return "Reset since last read" }
        let time = resetTime(window, now: now, calendar: calendar)
        let resets = time.map { window.kind == .session ? "Resets in \($0)" : "Resets \($0)" }
        guard isNearLimit(window) else { return resets ?? "" }
        return resets.map { "Near limit · \($0)" } ?? "Near limit"
    }

    /// "2026-11-18" → "18 Nov".
    public static func dayLabel(_ date: String) -> String {
        let parts = date.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]) else { return date }
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        return "\(parts[2]) \(months[parts[1] - 1])"
    }

    // MARK: Chart

    /// The gridlines: 0 and three even steps of 1, 2, 2.5 or 5 × 10ⁿ that clear the busiest day (0, 1M, 2M, 3M).
    public static func gridlines(max: Int) -> [Int] {
        let target = Swift.max(Double(max) / 3, 1)
        let magnitude = pow(10, floor(log10(target)))
        let step = [1.0, 2, 2.5, 5, 10].map { $0 * magnitude }.first { $0 >= target } ?? 10 * magnitude
        let whole = Int(step.rounded(.up))
        return (0...3).map { $0 * whole }
    }

    /// Five date ticks spread over `count` days, first and last included.
    public static func ticks(count: Int) -> [Int] {
        guard count > 1 else { return count == 1 ? [0] : [] }
        let n = Swift.min(5, count)
        return (0..<n).map { Int((Double($0) * Double(count - 1) / Double(n - 1)).rounded()) }
    }

    // MARK: Parsing

    static func parseInstant(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }
}

/// An array decoded entry by entry: entries that don't decode are skipped, so one unknown shape never fails the
/// payload around it.
struct Lossy<Element: Decodable>: Decodable {
    var values: [Element]

    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        var values: [Element] = []
        while !c.isAtEnd {
            if let value = try? c.decode(Element.self) {
                values.append(value)
            } else if (try? c.decode(JSONValue.self)) == nil {
                break // not JSON the container can step over; keep what decoded
            }
        }
        self.values = values
    }
}

/// Where the app reads usage from: the engine's `usage.report`.
public protocol TokenUsageSource: Sendable {
    func tokenUsage(days: Int) async throws -> TokenUsage.Report
}

extension TokenUsage {
    /// Whether a failed read means the engine doesn't serve usage at all (an older or partly ported daemon).
    public static func isUnsupported(_ error: Error) -> Bool {
        if case DaemonError.rpc(let e) = error { return e.code == JSONRPC.ErrorObject.methodNotFound }
        if let e = error as? JSONRPC.ErrorObject { return e.code == JSONRPC.ErrorObject.methodNotFound }
        return false
    }
}

/// Claude Code's status line as the engine reports it (`usage.statusline.*`, apps/usage/RPC.md): whether it runs
/// through Sotto, which settings file holds it, and whether the last call changed that file.
public struct ClaudeStatusLine: Codable, Sendable, Equatable {
    public var installed: Bool
    public var settingsPath: String
    public var changed: Bool?

    public init(installed: Bool, settingsPath: String, changed: Bool? = nil) {
        self.installed = installed
        self.settingsPath = settingsPath
        self.changed = changed
    }

    /// The switch's label, the same in the Usage popover and Settings › Privacy.
    public static let switchLabel = "Read Claude's plan limits from its status line"

    /// "~/.claude/settings.json": the path with the home folder shortened.
    public func displayPath(home: String = NSHomeDirectory()) -> String {
        let home = home.hasSuffix("/") ? String(home.dropLast()) : home
        guard !home.isEmpty, settingsPath.hasPrefix(home + "/") else { return settingsPath }
        return "~" + settingsPath.dropFirst(home.count)
    }

    /// Exactly what turning it on changes, and that it's reversible.
    public func whatChanges(home: String = NSHomeDirectory()) -> String {
        "Sotto sets the status line in \(displayPath(home: home)) to run Sotto, then your own status line command, "
            + "so yours keeps showing. After each answer it keeps only your 5-hour and weekly percentages and when "
            + "they reset: no session, path, model or text. Turning it off puts your status line back as it was."
    }
}
