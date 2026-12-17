import SottoKit
import SwiftUI

/// Home (DIRECTION-v3 §8, v4 §4): the talk key and the agents Sotto found, the stats, set-up until it's done,
/// and history grouped by day. Sections are 40 apart.
struct HomeView: View {
    @Bindable var model: AppModel

    var body: some View {
        Page {
            headline
            StatsCard(totals: HistoryStats.totals(model.history), empty: model.history.isEmpty)
                .padding(.top, Theme.Layout.sectionGap)
            let setup = model.setup
            if !setup.complete {
                SetupCards(model: model, progress: setup).padding(.top, Theme.Layout.sectionGap)
            }
            HistorySection(model: model).padding(.top, Theme.Layout.sectionGap)
        }
    }

    private var headline: some View {
        VStack(alignment: .leading, spacing: Theme.Space.pt4) {
            HStack(spacing: Theme.Space.pt16) {
                talkKey
                Spacer(minLength: 0)
                LimitPill(plans: model.tokenUsage.report?.plans ?? []) { model.section = .usage }
            }
            Text("Anywhere else, it types what you say.")
                .textStyle(.label)
                .foregroundStyle(Theme.textSecondary)
        }
    }

    private var talkKey: some View {
        HStack(spacing: Theme.Space.pt8) {
            Text("Hold")
            Text(model.settings.hotkey.label)
                .font(Theme.font(.body, weight: .medium))
                .padding(.horizontal, Theme.Space.pt12)
                .frame(minWidth: Theme.Layout.keycap)
                .frame(height: Theme.Layout.keycap)
                .surface(Theme.control, radius: Theme.Radius.xs, edge: Theme.line)
            Text("to prompt")
            // 8 of spacing plus 4: the stack sits 12 after the text.
            AgentIcons(agents: model.installedHarnesses).padding(.leading, Theme.Space.pt4)
        }
        .textStyle(.headline)
        .foregroundStyle(Theme.text)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Hold \(model.settings.hotkey.spokenLabel) to prompt")
    }
}

/// The detected agents' real app icons as an avatar stack (SPEC §4.3, v4.1): tiles the headline's size (20 pt),
/// each overlapping the one before by 6, ringed 2 pt in `panel` with the tile's own hairline inside, centred on
/// the headline's line box, 12 pt after the text.
struct AgentIcons: View {
    let agents: [TargetCatalog.Entry]
    /// The headline holds a short stack; the Agents page lists them all.
    static let shown = 5

    var body: some View {
        let side = Theme.Layout.agentStack
        HStack(spacing: -Theme.Layout.agentOverlap) {
            ForEach(agents.prefix(Self.shown), id: \.id) { agent in
                HarnessIcon(entry: agent, size: side, edged: true)
                    .padding(Theme.Layout.agentRing)
                    .background(Theme.panel, in: Theme.shape(Theme.appIconRadius(side) + Theme.Layout.agentRing))
                    .help(agent.shortName)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(agents.isEmpty ? "" : "Found " + agents.map(\.shortName).joined(separator: ", "))
    }
}

/// The stats (§4): one flat card, 24 padding, four equal columns; each a label, 8 pt, then each number in the
/// value style with its unit in label on the number's baseline ("3 h 40 min"); "–" before any history.
/// Numbers just appear (no count-up, v4 §9).
struct StatsCard: View {
    let totals: HistoryStats.Totals
    let empty: Bool

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.pt24) {
            column("Prompts written", HistoryStats.count(totals.prompts, "prompt"))
            column("Terms added", HistoryStats.count(totals.terms, "term"))
            column("Words said", HistoryStats.count(totals.wordsSaid, "word"))
            column("Time saved", HistoryStats.duration(totals.secondsSaved))
        }
        .padding(Theme.Space.pt24)
        .surface(Theme.panel, edge: Theme.line)
    }

    private func column(_ label: String, _ measures: [HistoryStats.Measure]) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.pt8) {
            Text(label).textStyle(.label).foregroundStyle(Theme.textSecondary).lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.pt4) {
                if empty {
                    Text("–").textStyle(.value).foregroundStyle(Theme.textTertiary)
                } else {
                    ForEach(Array(measures.enumerated()), id: \.offset) { _, m in
                        Text(m.value).textStyle(.value).foregroundStyle(Theme.text)
                        Text(m.unit).textStyle(.label).foregroundStyle(Theme.textSecondary)
                    }
                }
            }
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Set-up (§4, §6): a section header ("Set up", how many are done, the next task as the primary action) over
/// a recessed `base` well (radius `lg`, 6 inset) whose four raised cards share its width, 6 apart, 192 tall,
/// radius `md` (`lg` − 6), with the photograph as the top 96 pt. Each card's state: the accent check (done),
/// an accent ring (next), or a hairline ring (to do).
struct SetupCards: View {
    let model: AppModel
    let progress: SetupProgress
    /// The card under the pointer: its cover dissolves into the painting (TEXTURES.md §3).
    @State private var hovered: SetupProgress.Task?

    private var next: SetupProgress.Task? {
        SetupProgress.Task.allCases.first { !progress.done.contains($0) && $0 != .talkToAgent }
    }

    var body: some View {
        let inset = Theme.Layout.wellInset
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Theme.Space.pt8) {
                Text("Set up").textStyle(.title).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
                Spacer(minLength: Theme.Space.pt8)
                Text("\(progress.done.count) of \(SetupProgress.Task.allCases.count) done")
                    .textStyle(.label)
                    .foregroundStyle(Theme.textSecondary)
                if let next {
                    Button(title(next)) { open(next) }.buttonStyle(SottoButtonStyle(.primary))
                }
            }
            .frame(height: Theme.Layout.sectionHeader)
            .padding(.bottom, Theme.Space.pt16)
            HStack(spacing: inset) {
                ForEach(SetupProgress.Task.allCases, id: \.self) { task in card(task) }
            }
            .padding(inset)
            .background(Theme.base, in: Theme.shape(Theme.Radius.lg))
        }
    }

    private func card(_ task: SetupProgress.Task) -> some View {
        let done = progress.done.contains(task)
        let radius = Theme.Radius.nested(in: Theme.Radius.lg, inset: Theme.Layout.wellInset)
        return Button { open(task) } label: {
            VStack(alignment: .leading, spacing: 0) {
                ImageSlot(cover: cover(task), radius: radius, inputs: .init(hovered: hovered == task, done: done))
                    .frame(height: Theme.Layout.setupCover)
                VStack(alignment: .leading, spacing: Theme.Space.pt8) {
                    HStack {
                        Text(String(format: "%02d", task.rawValue))
                            .textStyle(.caption)
                            .foregroundStyle(Theme.textTertiary)
                        Spacer()
                        state(done: done, next: task == next)
                    }
                    .frame(height: Theme.Space.pt16)
                    VStack(alignment: .leading, spacing: Theme.Space.pt4) {
                        // Done keeps full-strength text: the check says it's done (design AUDIT §1).
                        Text(title(task))
                            .textStyle(.title)
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                        // Two lines of meta (the card is 208 tall), so the copy never truncates.
                        Text(detail(task))
                            .textStyle(.meta)
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(height: 32, alignment: .topLeading)
                    }
                }
                .padding(Theme.Layout.cardPaddingSmall)
            }
            .frame(minWidth: Theme.Layout.setupCardMin, maxWidth: .infinity, alignment: .topLeading)
            .frame(height: Theme.Layout.setupCardHeight, alignment: .top)
            .surface(Theme.raised, radius: radius)
            .contentShape(Theme.shape(radius))
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hovered = task } else if hovered == task { hovered = nil }
        }
        // Talking to an agent has nothing to open; not disabled, which would dim the card's text.
        .allowsHitTesting(task != .talkToAgent)
        .accessibilityLabel("\(title(task)), \(detail(task))\(done ? ", done" : task == next ? ", next" : "")")
    }

    @ViewBuilder private func state(done: Bool, next: Bool) -> some View {
        let side = Theme.Space.pt16
        if done {
            ZStack {
                Circle().fill(Theme.accent)
                CheckMark(color: Theme.onAccent, lineWidth: Tokens.Stroke.focus)
                    .frame(width: Theme.Space.pt8, height: Theme.Space.pt6)
            }
            .frame(width: side, height: side)
        } else {
            Circle()
                .strokeBorder(next ? Theme.accent : Theme.lineRaised, lineWidth: Tokens.Stroke.icon)
                .frame(width: side, height: side)
        }
    }

    private func cover(_ task: SetupProgress.Task) -> ImageCatalog.Slot {
        switch task {
        case .talkToAgent: .setupFirstPrompt
        case .chooseModel: .setupModel
        case .connectGitHub: .setupGitHub
        case .pickAgent: .setupDefaultAgent
        }
    }

    private func title(_ task: SetupProgress.Task) -> String {
        switch task {
        case .talkToAgent: "Talk to an agent"
        case .chooseModel: "Choose a model"
        case .connectGitHub: "Connect GitHub"
        case .pickAgent: "Set a default"
        }
    }

    /// The card's meta, up to two lines at 128 pt (design AUDIT §1).
    private func detail(_ task: SetupProgress.Task) -> String {
        switch task {
        case .talkToAgent: "Hold \(model.settings.hotkey.label) in Claude Code"
        case .chooseModel: "Yours, or Sotto Cloud"
        case .connectGitHub: "Repo names in prompts"
        case .pickAgent: "Where prompts go first"
        }
    }

    private func open(_ task: SetupProgress.Task) {
        switch task {
        case .talkToAgent: break
        case .chooseModel: model.settingsPane = .models
        case .connectGitHub: model.settingsPane = .privacy
        case .pickAgent: model.section = .agents
        }
    }
}
