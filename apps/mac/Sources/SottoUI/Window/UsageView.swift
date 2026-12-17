import SottoKit
import SwiftUI

/// Usage (SPEC §4.8): what the agents on this Mac used, read by the engine from their own logs. Plan limits for
/// Claude and ChatGPT, the period's daily tokens beside the per-agent split, then the projects. Figures are
/// tabular; meters move once per refresh on the morph spring.
struct UsageView: View {
    @Bindable var model: AppModel

    var body: some View {
        Page {
            head
            switch model.tokenUsage {
            case .ready(let report):
                PlanLimits(plans: report.plans, model: model).padding(.top, Theme.Layout.sectionGap)
                if report.isEmpty {
                    empty.padding(.top, Theme.Layout.sectionGap)
                } else {
                    period(report).padding(.top, Theme.Layout.sectionGap)
                    if !report.projects.isEmpty { projects(report).padding(.top, Theme.Layout.sectionGap) }
                }
            case .loading:
                ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.top, Theme.Layout.sectionGap)
            case .unavailable:
                note("This version of the engine doesn't read agent usage yet.")
            case .failed(let message):
                note(message)
            }
        }
    }

    private var head: some View {
        HStack(alignment: .top, spacing: Theme.Space.pt16) {
            VStack(alignment: .leading, spacing: Theme.Space.pt4) {
                Text("Usage").textStyle(.headline).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
                Text("What your agents used on this Mac, read from their own logs.")
                    .textStyle(.label)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Theme.Space.pt16)
            PeriodSegment(period: $model.usagePeriod)
        }
    }

    private func period(_ report: TokenUsage.Report) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.pt16) {
            SectionHead(title: "Last \(model.usagePeriod) days", aside: TokenUsage.totals(report))
            HStack(alignment: .top, spacing: Theme.Space.pt24) {
                DailyChart(days: report.daily)
                SplitCard(shares: TokenUsage.split(report.agents), unlogged: TokenUsage.unlogged(report))
                    .frame(width: Theme.Layout.usageSplit)
            }
        }
    }

    private func projects(_ report: TokenUsage.Report) -> some View {
        let projects = report.projects
        return VStack(alignment: .leading, spacing: Theme.Space.pt16) {
            SectionHead(title: "By project", aside: nil)
            CardGroup {
                ForEach(Array(projects.enumerated()), id: \.offset) { i, project in
                    HStack(spacing: Theme.Space.pt12) {
                        Text(project.name).textStyle(.body).foregroundStyle(Theme.text).lineLimit(1)
                        HStack(spacing: -Theme.Space.pt4) {
                            ForEach(TokenUsage.stack(project, in: report), id: \.self) {
                                BrandIcon(agent: $0, size: Theme.Layout.iconSmall, edged: true)
                            }
                        }
                        Spacer(minLength: Theme.Space.pt12)
                        Text(TokenUsage.tokens(project.tokens)).textStyle(.label).foregroundStyle(Theme.textSecondary)
                    }
                    .padding(.horizontal, Theme.Layout.cardPaddingList)
                    .frame(height: Theme.Layout.rowHeight)
                    .divider(.bottom, leading: Theme.Layout.cardPaddingList, shown: i < projects.count - 1)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    /// Nothing logged yet: a title and one line in a card, where the chart would be.
    private var empty: some View {
        VStack(spacing: Theme.Space.pt4) {
            Text("No usage yet").textStyle(.title).foregroundStyle(Theme.text)
            Text("Tokens show here once an agent has run on this Mac.")
                .textStyle(.label)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(Theme.Space.pt24)
        .surface(Theme.panel, edge: Theme.line)
        .accessibilityElement(children: .combine)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .textStyle(.body)
            .foregroundStyle(Theme.textSecondary)
            .padding(.top, Theme.Layout.sectionGap)
    }
}

/// 7 · 30 · 90 days.
private struct PeriodSegment: View {
    @Binding var period: Int
    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Theme.Space.pt2) {
            ForEach(TokenUsage.periods, id: \.self) { days in
                let on = days == period
                Button { withAnimation(Motion.morph(reduceMotion)) { period = days } } label: {
                    Text("\(days) days")
                        .font(Theme.font(.label, weight: .medium))
                        .foregroundStyle(on ? Theme.text : Theme.textSecondary)
                        .padding(.horizontal, Theme.Space.pt12)
                        .frame(height: Theme.Layout.control - 2 * Theme.Space.pt4)
                        .background {
                            if on {
                                Theme.shape(Theme.Radius.nested(in: Theme.Radius.sm, inset: Theme.Space.pt4))
                                    .fill(Theme.selected)
                                    .matchedGeometryEffect(id: "period", in: selection)
                            }
                        }
                        .contentShape(Theme.shape(Theme.Radius.xs))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(Theme.Space.pt4)
        .background(Theme.control, in: Theme.shape(Theme.Radius.sm))
    }
}

/// A section's title with a one-line note on the right.
private struct SectionHead: View {
    let title: String
    let aside: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.pt12) {
            Text(title).textStyle(.title).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
            Spacer(minLength: Theme.Space.pt12)
            if let aside { Text(aside).textStyle(.label).foregroundStyle(Theme.textSecondary).lineLimit(1) }
        }
    }
}

/// The plan cards, two to a row. Countdowns redraw each minute.
private struct PlanLimits: View {
    let plans: [TokenUsage.Plan]
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.pt16) {
            SectionHead(title: "Plan limits", aside: "Shared with the web apps in Chrome and Safari")
            TimelineView(.periodic(from: .now, by: 60)) { context in
                // Side by side at the taller card's height.
                HStack(alignment: .top, spacing: Theme.Space.pt24) {
                    ForEach(plans, id: \.service) { plan in card(plan, now: context.date) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func card(_ plan: TokenUsage.Plan, now: Date) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.pt16) {
            HStack(spacing: Theme.Space.pt12) {
                BrandIcon(agent: plan.service.agent, size: Theme.Layout.icon)
                Text(plan.service.title).textStyle(.title).foregroundStyle(Theme.text).lineLimit(1)
                Spacer(minLength: Theme.Space.pt8)
                if let name = plan.name { Tag(text: name) }
            }
            if let windows = plan.windows {
                ForEach(Array(windows.enumerated()), id: \.offset) { _, window in UsageMeter(window: window, now: now, inline: true) }
                if let observed = TokenUsage.observed(plan) {
                    Text("\(observed). Use since then may not be counted yet.")
                        .textStyle(.meta)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if plan.needsStatusLine {
                ClaudeLimitsSetup(model: model)
            } else {
                Text(plan.message ?? "Not connected")
                    .textStyle(.label)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Theme.Layout.cardPaddingSmall + Theme.Space.pt4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .surface(Theme.panel, edge: Theme.line)
        .accessibilityElement(children: .contain)
    }
}

/// A small `control` tag: the plan's name.
private struct Tag: View {
    let text: String

    var body: some View {
        Text(text)
            .textStyle(.caption)
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, Theme.Space.pt8)
            .frame(height: Theme.Layout.keycapSmall)
            .background(Theme.control, in: Theme.shape(Theme.Radius.xs))
    }
}

/// One plan window: its label, the reset and the percent, over a 4 pt meter. `inline` sets the reset beside the
/// label (the page); otherwise it sits under the meter (the menu). From 90% the meter and the reset turn
/// `danger` and the reset leads with a warning icon, so the state never rests on colour alone.
struct UsageMeter: View {
    let window: TokenUsage.Window
    let now: Date
    var inline = true

    var body: some View {
        let near = TokenUsage.isNearLimit(window)
        VStack(alignment: .leading, spacing: Theme.Space.pt8) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.pt8) {
                Text(TokenUsage.label(window.kind)).textStyle(.body).foregroundStyle(Theme.text)
                if inline { reset(near: near) }
                Spacer(minLength: Theme.Space.pt8)
                Text(TokenUsage.percent(window.used)).textStyle(.label).foregroundStyle(Theme.text)
            }
            .lineLimit(1)
            LimitBar(fraction: window.used, danger: near)
            if !inline { reset(near: near).lineLimit(1) }
        }
        .accessibilityElement(children: .combine)
    }

    private func reset(near: Bool) -> some View {
        HStack(spacing: Theme.Space.pt4) {
            if near {
                SottoIconImage(icon: .warning, size: Theme.Space.pt12).foregroundStyle(Theme.danger)
            }
            // The whole line where it fits, else a shorter form: never an ellipsis.
            ViewThatFits(in: .horizontal) {
                ForEach(TokenUsage.resetLines(window, now: now), id: \.self) { line in
                    Text(line).textStyle(.meta).foregroundStyle(near ? Theme.danger : Theme.textSecondary).fixedSize()
                }
            }
        }
    }
}

/// A 4 pt meter: `accent` on `control`, `danger` near the limit.
struct LimitBar: View {
    let fraction: Double
    let danger: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.control)
                Capsule()
                    .fill(danger ? Theme.danger : Theme.accent)
                    .frame(width: max(Theme.Layout.progress, geo.size.width * min(max(fraction, 0), 1)))
            }
        }
        .frame(height: Theme.Layout.progress)
        .animation(Motion.morph(reduceMotion), value: fraction)
        .accessibilityHidden(true)
    }
}

/// The period's daily tokens: one series, so one colour and no legend. Days in `textTertiary`, today in
/// `accent`, 2 pt rounded tops on the baseline, four recessive gridlines and five date ticks. Hovering a column
/// draws a rule on its bar and a card with the date, tokens, cost and the top agent.
private struct DailyChart: View {
    let days: [TokenUsage.Day]
    @State private var hovered: Int?

    var body: some View {
        let top = days.map(\.tokens).max() ?? 0
        let grid = TokenUsage.gridlines(max: top)
        let ceiling = Double(max(grid.last ?? 1, 1))
        VStack(alignment: .leading, spacing: Theme.Space.pt16) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.pt8) {
                Text(TokenUsage.tokens(days.last?.tokens ?? 0)).textStyle(.value).foregroundStyle(Theme.text)
                Text("today, so far").textStyle(.label).foregroundStyle(Theme.textSecondary)
                Spacer(minLength: Theme.Space.pt8)
                if let peak = TokenUsage.peak(days) { Text(peak).textStyle(.meta).foregroundStyle(Theme.textSecondary) }
            }
            .lineLimit(1)
            HStack(alignment: .top, spacing: Theme.Space.pt8) {
                VStack(alignment: .trailing, spacing: 0) {
                    ForEach(Array(grid.reversed().enumerated()), id: \.offset) { i, value in
                        Text(TokenUsage.axis(value)).textStyle(.caption).foregroundStyle(Theme.textTertiary)
                        if i < grid.count - 1 { Spacer(minLength: 0) }
                    }
                }
                .frame(height: Theme.Layout.chartHeight)
                VStack(spacing: Theme.Space.pt8) {
                    plot(ceiling: ceiling, lines: grid.count)
                        .frame(height: Theme.Layout.chartHeight)
                    ticks
                }
            }
        }
        .padding(Theme.Space.pt24)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .surface(Theme.panel, edge: Theme.line)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tokens per day. \(TokenUsage.peak(days) ?? "No tokens yet").")
    }

    private func plot(ceiling: Double, lines: Int) -> some View {
        GeometryReader { geo in
            let n = max(days.count, 1)
            let gap = min(Theme.Space.pt4, geo.size.width / CGFloat(n) * 0.3)
            let bar = max((geo.size.width - gap * CGFloat(n - 1)) / CGFloat(n), 1)
            ZStack(alignment: .bottomLeading) {
                VStack(spacing: 0) {
                    ForEach(0..<lines, id: \.self) { i in
                        Rectangle().fill(Theme.line).frame(height: Theme.hairline)
                        if i < lines - 1 { Spacer(minLength: 0) }
                    }
                }
                HStack(alignment: .bottom, spacing: gap) {
                    ForEach(Array(days.enumerated()), id: \.offset) { i, day in
                        let height = geo.size.height * CGFloat(Double(day.tokens) / ceiling)
                        ZStack(alignment: .bottom) {
                            Rectangle().fill(Color.clear)
                            UnevenRoundedRectangle(topLeadingRadius: Theme.Space.pt2, bottomLeadingRadius: 0,
                                                   bottomTrailingRadius: 0, topTrailingRadius: Theme.Space.pt2, style: .continuous)
                                .fill(i == days.count - 1 ? Theme.accent : Theme.textTertiary)
                                .frame(height: max(height, day.tokens > 0 ? Theme.Space.pt2 : 0))
                            if hovered == i {
                                Rectangle().fill(Theme.textSecondary).frame(width: Theme.hairline * 2)
                            }
                        }
                        .frame(width: bar)
                        .contentShape(Rectangle())
                        .onHover { inside in
                            if inside { hovered = i } else if hovered == i { hovered = nil }
                        }
                    }
                }
            }
            .overlay(alignment: .topLeading) {
                if let i = hovered, days.indices.contains(i) {
                    let x = (bar + gap) * CGFloat(i)
                    tooltip(days[i])
                        .fixedSize()
                        .offset(x: min(x, max(geo.size.width - 160, 0)))
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private var ticks: some View {
        HStack(spacing: 0) {
            let marks = TokenUsage.ticks(count: days.count)
            ForEach(Array(marks.enumerated()), id: \.offset) { i, index in
                Text(TokenUsage.dayLabel(days[index].date)).textStyle(.caption).foregroundStyle(Theme.textTertiary)
                if i < marks.count - 1 { Spacer(minLength: 0) }
            }
        }
        .lineLimit(1)
    }

    private func tooltip(_ day: TokenUsage.Day) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.pt4) {
            Text(TokenUsage.dayLabel(day.date)).textStyle(.caption).foregroundStyle(Theme.textTertiary)
            Text("\(TokenUsage.tokens(day.tokens)) tokens\(day.cost.map { " · \(TokenUsage.cost($0))" } ?? "")")
                .textStyle(.label)
                .foregroundStyle(Theme.text)
            if let top = day.topSpender { SpenderLabel(spender: top).foregroundStyle(Theme.textSecondary) }
        }
        .padding(Theme.Space.pt12)
        .surface(Theme.raised, radius: Theme.Radius.md)
    }
}

/// One row per agent by tokens, then agents without logs, then Sotto's compiles: icon, name over a bar of the
/// period's share, tokens over cost. An agent without logs is greyed (icon at 50%, name tertiary) with no bar
/// and "No local logs" where the figures go (SPEC §4.8). No categorical palette: the icon and name carry
/// identity.
private struct SplitCard: View {
    let shares: [TokenUsage.Share]
    let unlogged: [AgentKind]

    var body: some View {
        let agents = shares.filter { $0.spender != .sotto }
        let sotto = shares.filter { $0.spender == .sotto }
        VStack(alignment: .leading, spacing: Theme.Space.pt16) {
            ForEach(Array(agents.enumerated()), id: \.offset) { _, share in row(share) }
            ForEach(unlogged, id: \.self) { agent in
                HStack(alignment: .firstTextBaseline, spacing: Theme.Space.pt12) {
                    BrandIcon(agent: agent, size: Theme.Layout.iconSmall).opacity(0.5)
                    Text(agent.productName).textStyle(.body).foregroundStyle(Theme.textTertiary)
                    Spacer(minLength: Theme.Space.pt8)
                    Text("No local logs").textStyle(.label).foregroundStyle(Theme.textTertiary)
                }
                .lineLimit(1)
                .accessibilityElement(children: .combine)
            }
            ForEach(Array(sotto.enumerated()), id: \.offset) { _, share in row(share) }
        }
        .padding(Theme.Space.pt24)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .surface(Theme.panel, edge: Theme.line)
    }

    private func row(_ share: TokenUsage.Share) -> some View {
        HStack(alignment: .top, spacing: Theme.Space.pt12) {
            SpenderIcon(spender: share.spender)
            VStack(alignment: .leading, spacing: Theme.Space.pt8) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Space.pt8) {
                    ViewThatFits(in: .horizontal) {
                        Text(SpenderLabel.name(share.spender)).fixedSize()
                        Text(SpenderLabel.shortName(share.spender)).fixedSize()
                    }
                    .textStyle(.body)
                    .foregroundStyle(Theme.text)
                    Spacer(minLength: Theme.Space.pt8)
                    Text(TokenUsage.tokens(share.tokens)).textStyle(.body).foregroundStyle(Theme.text)
                }
                HStack(alignment: .center, spacing: Theme.Space.pt8) {
                    ShareBar(fraction: TokenUsage.fraction(share, of: shares))
                    // No cost when nothing could be priced: never "$0.00".
                    if let cost = share.cost {
                        Text(TokenUsage.cost(cost)).textStyle(.label).foregroundStyle(Theme.textSecondary)
                    }
                }
            }
            .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A share of the period: `textSecondary` on `control`, 4 pt.
private struct ShareBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.control)
                Capsule().fill(Theme.textSecondary).frame(width: max(Theme.Layout.progress, geo.size.width * fraction))
            }
        }
        .frame(height: Theme.Layout.progress)
    }
}

/// An agent's icon, or the mark for Sotto's compiles, at 16 pt.
private struct SpenderIcon: View {
    let spender: TokenUsage.Spender

    var body: some View {
        switch spender {
        case .agent(let agent): BrandIcon(agent: agent, size: Theme.Layout.iconSmall)
        case .sotto: SottoMark(color: Theme.text, small: true).frame(width: Theme.Layout.iconSmall, height: Theme.Layout.iconSmall)
        }
    }
}

/// An agent's icon and name, or Sotto's.
private struct SpenderLabel: View {
    let spender: TokenUsage.Spender

    static func name(_ spender: TokenUsage.Spender) -> String {
        switch spender {
        case .agent(let agent): agent.productName
        case .sotto: "Sotto's compiles"
        }
    }

    /// For the split card at the window's narrowest.
    static func shortName(_ spender: TokenUsage.Spender) -> String {
        if case .sotto = spender { return "Sotto" }
        return name(spender)
    }

    var body: some View {
        HStack(spacing: Theme.Space.pt4) {
            SpenderIcon(spender: spender)
            Text(Self.name(spender)).textStyle(.meta)
        }
    }
}

/// Home's plan-limit pill (SPEC §4.3): the window closest to its limit as its agent's icon, a 48 × 4 meter, the
/// percent and the reset countdown. From 90% the meter and countdown turn `danger` behind a warning icon. Opens
/// Usage; absent when no plan is connected.
struct LimitPill: View {
    let plans: [TokenUsage.Plan]
    let open: () -> Void

    var body: some View {
        if let closest = TokenUsage.closest(plans) {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                let window = closest.window
                let near = TokenUsage.isNearLimit(window)
                Button(action: open) {
                    HStack(spacing: Theme.Space.pt8) {
                        BrandIcon(agent: closest.plan.service.agent, size: Theme.Layout.iconSmall)
                        LimitBar(fraction: window.used, danger: near).frame(width: Theme.Layout.miniMeter)
                        Text(TokenUsage.percent(window.used)).textStyle(.label).foregroundStyle(Theme.text)
                        if near { SottoIconImage(icon: .warning, size: Theme.Space.pt12).foregroundStyle(Theme.danger) }
                        if let time = TokenUsage.resetTime(window, now: context.date) {
                            Text(time).textStyle(.meta).foregroundStyle(near ? Theme.danger : Theme.textSecondary)
                        }
                    }
                    .lineLimit(1)
                    .padding(.horizontal, Theme.Space.pt12)
                    .frame(height: Theme.Layout.limitPill)
                    .background(Theme.control, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(closest.plan.service.title), \(TokenUsage.label(window.kind)), \(TokenUsage.percent(window.used)) used. \(TokenUsage.resetLine(window, now: context.date))")
                .accessibilityHint("Opens Usage")
            }
        }
    }
}

/// The menu bar dropdown's meters (SPEC §4.8): a section per connected plan, its two windows stacked with the
/// reset under each meter. Shown at the top of the status item's menu.
public struct UsageMenuMeters: View {
    let plans: [TokenUsage.Plan]

    public init(plans: [TokenUsage.Plan]) { self.plans = plans }

    public var body: some View {
        let connected = plans.filter { $0.windows != nil }
        TimelineView(.periodic(from: .now, by: 60)) { context in
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(connected.enumerated()), id: \.offset) { i, plan in
                    VStack(alignment: .leading, spacing: Theme.Space.pt12) {
                        HStack(spacing: Theme.Space.pt8) {
                            BrandIcon(agent: plan.service.agent, size: Theme.Layout.iconSmall)
                            Text([plan.service.title, plan.name].compactMap { $0 }.joined(separator: " "))
                                .textStyle(.body)
                                .foregroundStyle(Theme.text)
                                .lineLimit(1)
                        }
                        ForEach(Array((plan.windows ?? []).enumerated()), id: \.offset) { _, window in
                            UsageMeter(window: window, now: context.date, inline: false)
                        }
                    }
                    .padding(Theme.Space.pt16)
                    .divider(.bottom, shown: i < connected.count - 1)
                }
            }
        }
        .frame(width: Theme.Layout.menuWidth, alignment: .leading)
    }
}

/// Claude's plan windows reach Sotto only through Claude Code's status line (apps/usage/RPC.md): after each answer
/// Claude Code hands its status-line command the 5-hour and weekly percentages, and Sotto keeps only those once
/// the user routes the status line through it. The card says where that stands; the popover explains it and holds
/// the switch, which is the consent.
private struct ClaudeLimitsSetup: View {
    let model: AppModel
    @State private var explaining = false

    var body: some View {
        let on = model.claudeStatusLine?.installed == true
        HStack(spacing: Theme.Space.pt12) {
            Text(on ? "Fills after Claude Code's next answer" : "Not set up")
                .textStyle(.body)
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Theme.Space.pt8)
            Button(on ? "Status line" : "Set up Claude limits") { explaining = true }
                .buttonStyle(SottoButtonStyle(.secondary))
                .popover(isPresented: $explaining, arrowEdge: .bottom) { explanation }
        }
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: Theme.Space.pt12) {
            Text("Claude's limits come from its status line").textStyle(.title).foregroundStyle(Theme.text)
            Text("""
            After each answer, Claude Code gives its status-line command your 5-hour and weekly usage on Pro, Max \
            and Ultra plans. The windows are shared with claude.ai and the desktop app, but the meter only moves \
            when Claude Code next answers.
            """)
            .textStyle(.label)
            .foregroundStyle(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            StatusLineConsent(model: model)
        }
        .padding(Theme.Space.pt20)
        .frame(width: Theme.Layout.menuWidth + Theme.Space.pt40)
    }
}

/// The status-line switch with exactly what it changes under it: in the Usage popover and Settings › Privacy.
/// Absent switch, plain note, when the engine can't set the status line.
struct StatusLineConsent: View {
    let model: AppModel

    var body: some View {
        if let line = model.claudeStatusLine, let set = model.actions.setClaudeStatusLine {
            VStack(alignment: .leading, spacing: Theme.Space.pt8) {
                Toggle(ClaudeStatusLine.switchLabel, isOn: Binding(get: { line.installed }, set: { set($0) }))
                    .toggleStyle(.switch)
                    .tint(Theme.accent)
                    .textStyle(.body)
                    .foregroundStyle(Theme.text)
                    .disabled(model.statusLineBusy)
                Text(line.whatChanges())
                    .textStyle(.label)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let problem = model.statusLineProblem {
                    Text(problem)
                        .textStyle(.label)
                        .foregroundStyle(Theme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else {
            Text("This version of the engine can't set Claude Code's status line.")
                .textStyle(.meta)
                .foregroundStyle(Theme.textTertiary)
        }
    }
}
