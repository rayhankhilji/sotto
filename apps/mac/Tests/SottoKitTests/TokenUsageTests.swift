import Foundation
import Testing
@testable import SottoKit

@Suite struct TokenUsageTests {
    typealias U = TokenUsage
    static let now = U.parseInstant("2026-12-16T09:41:00Z")!
    static var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    /// The mockup's numbers (design/app/png/v4/usage-light.png), as a fake engine would serve them.
    static let report = U.Report(
        plans: [
            U.Plan(service: .claude, name: "Max 5×", windows: [
                U.Window(kind: .session, used: 0.62, resetsAt: "2026-12-16T11:29:00Z"),
                U.Window(kind: .week, used: 0.41, resetsAt: "2026-12-21T09:00:00Z"),
            ]),
            U.Plan(service: .chatgpt, name: "Pro", windows: [
                U.Window(kind: .session, used: 0.18, resetsAt: "2026-12-16T12:46:00.000Z"),
                U.Window(kind: .week, used: 0.92, resetsAt: "2026-12-17T14:00:00Z"),
            ]),
        ],
        daily: [
            U.Day(date: "2026-11-17", tokens: 1_800_000, cost: 2.3, topSpender: .agent(.claudeCode)),
            U.Day(date: "2026-11-18", tokens: 2_200_000, cost: 2.9, topSpender: .agent(.codex)),
            U.Day(date: "2026-12-16", tokens: 920_400, cost: nil, topSpender: .agent(.cursor)),
        ],
        agents: [
            U.Share(spender: .sotto, tokens: 281_000, cost: 0.38),
            U.Share(spender: .agent(.codex), tokens: 8_700_000, cost: 11.29),
            U.Share(spender: .agent(.cursor), tokens: 1_300_000, cost: nil),
            U.Share(spender: .agent(.claudeCode), tokens: 24_900_000, cost: 34.63),
        ],
        projects: [U.Project(name: "pool-hall", agents: [.claudeCode, .codex], tokens: 12_000_000)])

    @Test func tokensAbbreviate() {
        #expect(U.tokens(0) == "0")
        #expect(U.tokens(999) == "999")
        #expect(U.tokens(920_400) == "920k")
        #expect(U.tokens(999_600) == "1.0M")
        #expect(U.tokens(2_250_000) == "2.3M" || U.tokens(2_250_000) == "2.2M")
        #expect(U.tokens(38_012_000) == "38.0M")
        #expect(U.tokens(281_000) == "281k")
    }

    @Test func costsAndPercents() {
        #expect(U.cost(48.574) == "$48.57")
        #expect(U.cost(1204.1) == "$1,204.10")
        #expect(U.cost(0) == "$0.00")
        #expect(U.percent(0.62) == "62%")
        #expect(U.percent(1.4) == "100%")
        #expect(U.percent(-1) == "0%")
    }

    @Test func resetLinesReadLikeTheMockup() throws {
        let claude = try #require(Self.report.plans[0].windows)
        let chatgpt = try #require(Self.report.plans[1].windows)
        #expect(U.resetLine(claude[0], now: Self.now, calendar: Self.utc) == "Resets in 1 h 48 min")
        #expect(U.resetLine(chatgpt[0], now: Self.now, calendar: Self.utc) == "Resets in 3 h 05 min")
        #expect(U.resetLine(claude[1], now: Self.now, calendar: Self.utc) == "Resets Mon 09:00")
        #expect(U.resetLine(chatgpt[1], now: Self.now, calendar: Self.utc) == "Near limit · Resets Thu 14:00")
        #expect(U.isNearLimit(chatgpt[1]) && !U.isNearLimit(claude[0]))
        let soon = U.Window(kind: .session, used: 0.5, resetsAt: "2026-12-16T09:53:00Z")
        #expect(U.resetTime(soon, now: Self.now, calendar: Self.utc) == "12 min")
        let broken = U.Window(kind: .week, used: 0.95, resetsAt: "next week")
        #expect(U.resetLine(broken, now: Self.now) == "Near limit")
        #expect(U.label(.session) == "Session, 5 hours" && U.label(.week) == "This week")
        // Shorter forms for a narrow card, longest first.
        #expect(U.resetLines(chatgpt[1], now: Self.now, calendar: Self.utc) == ["Near limit · Resets Thu 14:00", "Near limit · Thu 14:00", "Near limit"])
        #expect(U.resetLines(claude[0], now: Self.now, calendar: Self.utc) == ["Resets in 1 h 48 min", "In 1 h 48 min"])
        #expect(U.resetLines(claude[1], now: Self.now, calendar: Self.utc) == ["Resets Mon 09:00", "Mon 09:00"])
        #expect(U.resetLines(broken, now: Self.now) == ["Near limit"])
    }

    @Test func closestWindowFeedsTheHomePill() throws {
        let closest = try #require(U.closest(Self.report.plans))
        #expect(closest.plan.service == .chatgpt && closest.window.kind == .week)
        #expect(U.closest([U.Plan(service: .claude, name: nil, windows: nil)]) == nil)
        #expect(U.Service.chatgpt.agent == .codex && U.Service.claude.title == "Claude")
    }

    @Test func splitPutsSottoLastAndSharesSumToOne() {
        let rows = U.split(Self.report.agents)
        #expect(rows.map(\.spender) == [.agent(.claudeCode), .agent(.codex), .agent(.cursor), .sotto])
        let sum = rows.reduce(0) { $0 + U.fraction($1, of: rows) }
        #expect(abs(sum - 1) < 1e-9)
        #expect(U.fraction(rows[0], of: []) == 0)
    }

    @Test func totalsAndPeak() {
        #expect(U.totals(Self.report) == "4.9M tokens · $5.20 at API prices")
        #expect(U.peak(Self.report.daily) == "Peak 2.2M on 18 Nov")
        #expect(U.peak([]) == nil)
        let unpriced = U.Report(plans: [], daily: [U.Day(date: "2026-12-16", tokens: 5000, cost: nil, topSpender: nil)], agents: [], projects: [])
        #expect(U.totals(unpriced) == "5k tokens")
        #expect(U.dayLabel("2026-12-01") == "1 Dec")
        #expect(U.dayLabel("bad") == "bad")
    }

    @Test func emptyMeansNothingLogged() {
        #expect(!Self.report.isEmpty)
        let zeros = U.Report(plans: [], daily: [U.Day(date: "2026-12-16", tokens: 0, cost: nil, topSpender: nil)], agents: [], projects: [])
        #expect(zeros.isEmpty)
        let sottoOnly = U.Report(plans: [], daily: zeros.daily, agents: [U.Share(spender: .sotto, tokens: 900, cost: nil)], projects: [])
        #expect(!sottoOnly.isEmpty)
    }

    @Test func axisLabelsDropTheDecimalOnWholeMillions() {
        #expect(U.axis(0) == "0")
        #expect(U.axis(3_000_000) == "3M")
        #expect(U.axis(1_500_000) == "1.5M")
        #expect(U.axis(500_000) == "500k")
    }

    @Test func chartScaleAndTicks() {
        #expect(U.gridlines(max: 2_900_000) == [0, 1_000_000, 2_000_000, 3_000_000])
        #expect(U.gridlines(max: 5_000_000) == [0, 2_000_000, 4_000_000, 6_000_000])
        #expect(U.gridlines(max: 0) == [0, 1, 2, 3])
        #expect(U.gridlines(max: 7_000) == [0, 2_500, 5_000, 7_500])
        #expect(U.ticks(count: 30) == [0, 7, 15, 22, 29])
        #expect(U.ticks(count: 3) == [0, 1, 2])
        #expect(U.ticks(count: 1) == [0])
        #expect(U.ticks(count: 0).isEmpty)
    }

    @Test func reportRoundTripsTheWireShape() throws {
        let json = """
        {"plans":[{"service":"claude","name":"Max 5×","windows":[{"kind":"session","used":0.62,"resetsAt":"2026-12-16T11:29:00Z"}]},
                  {"service":"chatgpt"}],
         "daily":[{"date":"2026-12-16","tokens":920400,"topSpender":"sotto"}],
         "agents":[{"spender":"gemini-cli","tokens":2800000,"cost":2.65}],
         "projects":[{"name":"pool-hall","agents":["claude-code"],"tokens":12}]}
        """
        let report = try JSONDecoder().decode(U.Report.self, from: Data(json.utf8))
        #expect(report.plans[1].windows == nil)
        #expect(report.daily[0].topSpender == .sotto && report.daily[0].cost == nil)
        #expect(report.agents[0].spender == .agent(.geminiCLI))
        let again = try JSONDecoder().decode(U.Report.self, from: JSONEncoder().encode(report))
        #expect(again == report)
        #expect(try JSONDecoder().decode(U.Spender.self, from: Data("\"robot\"".utf8)) == .agent(AgentKind(rawValue: "robot")))
    }

    @Test func cursorReadsNoLocalLogsAndLeavesTheStacks() {
        let report = U.Report(
            plans: [], daily: [],
            agents: [U.Share(spender: .agent(.claudeCode), tokens: 10, cost: 1), U.Share(spender: .agent(.codex), tokens: 5, cost: nil)],
            projects: [U.Project(name: "pool-hall", agents: [.claudeCode, .cursor], tokens: 10)],
            withoutLogs: [.cursor, .codex])
        #expect(U.unlogged(report) == [.cursor])
        #expect(U.stack(report.projects[0], in: report) == [.claudeCode])
        #expect(U.split(report.agents).allSatisfy { $0.spender != .agent(.cursor) })
    }

    @Test func claudeAsksForTheStatusLineUntilItIsCaptured() {
        #expect(U.Plan(service: .claude, name: nil, windows: nil).needsStatusLine)
        #expect(U.Plan(service: .claude, name: nil, windows: nil, status: .unavailable, reason: "statusline-not-captured").needsStatusLine)
        #expect(!U.Plan(service: .claude, name: nil, windows: nil, status: .error, reason: "oauth-error").needsStatusLine)
        #expect(!U.Plan(service: .chatgpt, name: nil, windows: nil, reason: "no-codex-sessions").needsStatusLine)
        #expect(!Self.report.plans[0].needsStatusLine)
    }

    @Test func staleReadingsSayWhenTheyWereRead() {
        let stale = U.Plan(service: .chatgpt, name: "Pro", windows: [], status: .stale, observedAt: "2026-12-16T13:40:00Z")
        #expect(U.observed(stale, calendar: Self.utc) == "Last read 13:40")
        var fresh = stale
        fresh.status = .available
        #expect(U.observed(fresh, calendar: Self.utc) == nil)
    }

    @Test func onlyAMissingMethodMeansTheEngineCannotReadUsage() {
        let missing = JSONRPC.ErrorObject(code: JSONRPC.ErrorObject.methodNotFound, message: "Method not found")
        #expect(U.isUnsupported(DaemonError.rpc(missing)))
        #expect(U.isUnsupported(missing))
        #expect(!U.isUnsupported(DaemonError.rpc(JSONRPC.ErrorObject(code: -32603, message: "boom"))))
        #expect(!U.isUnsupported(CancellationError()))
    }

    @Test func limitsStatusAndWithoutLogsDecode() throws {
        let json = """
        {"plans":[{"service":"claude","status":"unavailable","reason":"statusline-not-captured","message":"Not captured yet"},
                  {"service":"chatgpt","name":"Pro","status":"stale","observedAt":"2026-12-16T13:40:00Z","windows":[]}],
         "daily":[],"agents":[],"projects":[],"withoutLogs":["cursor"]}
        """
        let report = try JSONDecoder().decode(U.Report.self, from: Data(json.utf8))
        #expect(report.withoutLogs == [.cursor])
        #expect(report.plans[0].status == .unavailable && report.plans[0].reason == "statusline-not-captured")
        #expect(report.plans[1].observedAt == "2026-12-16T13:40:00Z")
        #expect(try JSONDecoder().decode(U.Report.self, from: JSONEncoder().encode(report)) == report)
    }

    /// The engine's report as it ships (apps/engine, usage.report): unknown agents, services, windows and statuses
    /// never fail the page; a window that reset since the reading and an unpriced day read right.
    @Test func reportFromANewerEngineStillReads() throws {
        let json = """
        {"plans":[{"service":"claude","name":"Max 5×","status":"stale","observedAt":"2026-12-16T09:00:00Z",
                   "windows":[{"kind":"session","used":0,"resetsAt":""},{"kind":"month","used":0.2,"resetsAt":"x"},
                              {"kind":"week","used":0.4,"resetsAt":null}]},
                  {"service":"gemini","windows":[]},
                  {"service":"chatgpt","status":"throttled","windows":null,"reason":"no-codex-sessions","message":"No Codex sessions yet."}],
         "daily":[{"date":"2026-12-15","tokens":0,"cost":null,"topSpender":null},
                  {"date":"2026-12-16","tokens":900,"cost":null,"topSpender":"opencode"}, 42],
         "agents":[{"spender":"opencode","tokens":900,"cost":null},{"spender":"sotto","tokens":10,"cost":0.01},{"spender":7}],
         "projects":[{"name":"pool-hall","agents":["amp","cursor"],"tokens":900}],
         "withoutLogs":["cursor"]}
        """
        let report = try JSONDecoder().decode(U.Report.self, from: Data(json.utf8))
        #expect(report.plans.map(\.service) == [.claude, .chatgpt])
        let claude = report.plans[0]
        #expect(claude.windows?.map(\.kind) == [.session, .week])
        #expect(claude.windows?.allSatisfy(\.hasResetSinceReading) == true)
        #expect(U.resetLine(claude.windows![0], now: Self.now) == "Reset since last read")
        #expect(report.plans[1].status == nil && report.plans[1].message == "No Codex sessions yet.")
        #expect(report.daily.count == 2 && report.daily[1].topSpender == .agent(AgentKind(rawValue: "opencode")))
        #expect(U.totals(report) == "900 tokens")
        #expect(report.agents.count == 2 && report.agents[0].cost == nil)
        #expect(U.stack(report.projects[0], in: report) == [AgentKind(rawValue: "amp")])
        #expect(U.unlogged(report) == [.cursor])
    }
}
