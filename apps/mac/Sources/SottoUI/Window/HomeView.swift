import SottoKit
import SwiftUI

/// Home (DIRECTION-v3 §8, v4 §4): the talk key and the agents Sotto found, the stats, set-up until it's done,
/// and history grouped by day. Sections are 40 apart.
struct HomeView: View {
    @Bindable var model: AppModel

    var body: some View {
        Page {
            headline
            StatsCard(totals: HistoryStats.totals(model.history)).padding(.top, Theme.Layout.sectionGap)
            let setup = model.setup
            if !setup.complete {
                SetupCards(model: model, progress: setup).padding(.top, Theme.Layout.sectionGap)
            }
            HistorySection(model: model).padding(.top, Theme.Layout.sectionGap)
        }
    }

    private var headline: some View {
        VStack(alignment: .leading, spacing: Theme.Space.pt4) {
            HStack(spacing: Theme.Space.pt8) {
                Text("Hold")
                Text(model.settings.hotkey.label)
                    .font(Theme.font(.body, weight: .medium))
                    .padding(.horizontal, Theme.Space.pt12)
                    .frame(minWidth: Theme.Layout.keycap)
                    .frame(height: Theme.Layout.keycap)
                    .surface(Theme.control, radius: Theme.Radius.xs, edge: Theme.line)
                Text("to prompt")
                AgentIcons(agents: model.detectedAgents).padding(.leading, Theme.Space.pt4)
            }
            .textStyle(.headline)
            .foregroundStyle(Theme.text)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Hold \(model.settings.hotkey.spokenLabel) to prompt")
            Text("Anywhere else, it types what you say.")
                .textStyle(.label)
                .foregroundStyle(Theme.textSecondary)
        }
    }
}

/// The detected agents' real app icons (§8): 28 pt, overlapping by 8, each in a 2 pt `panel` ring.
struct AgentIcons: View {
    let agents: [AppModel.DetectedAgent]

    var body: some View {
        HStack(spacing: -Theme.Layout.agentOverlap) {
            ForEach(agents) { agent in
                Image(nsImage: agent.icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: Theme.Layout.agentIcon, height: Theme.Layout.agentIcon)
                    .padding(Theme.Layout.agentRing)
                    .background(Theme.panel, in: Theme.shape(Theme.Radius.sm))
                    .help(agent.name)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(agents.isEmpty ? "" : "Found " + agents.map(\.name).joined(separator: ", "))
    }
}

/// The stats (§4): one flat card, 24 padding, four equal columns; each a label, 8 pt, then the value in the
/// value style with its unit in label on the same baseline. Numbers just appear (no count-up, v4 §9).
struct StatsCard: View {
    let totals: HistoryStats.Totals

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.pt24) {
            column("Prompts written", HistoryStats.grouped(totals.prompts), nil)
            column("Terms added", HistoryStats.grouped(totals.terms), nil)
            column("Words said", HistoryStats.grouped(totals.wordsSaid), nil)
            let saved = HistoryStats.duration(totals.secondsSaved)
            column("Time saved", saved?.value ?? "0", saved?.unit ?? "min")
        }
        .padding(Theme.Space.pt24)
        .surface(Theme.panel, edge: Theme.line)
    }

    private func column(_ label: String, _ value: String, _ unit: String?) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.pt8) {
            Text(label).textStyle(.label).foregroundStyle(Theme.textSecondary)
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.pt4) {
                Text(value).textStyle(.value).foregroundStyle(Theme.text)
                if let unit { Text(unit).textStyle(.label).foregroundStyle(Theme.textSecondary) }
            }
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
                ImageSlot(cover: cover(task), radius: radius).frame(height: Theme.Layout.setupCover)
                VStack(alignment: .leading, spacing: Theme.Space.pt8) {
                    HStack {
                        Text(String(format: "%02d", task.rawValue))
                            .textStyle(.caption)
                            .foregroundStyle(Theme.textTertiary)
                        Spacer()
                        state(done: done, next: task == next)
                    }
                    .frame(height: Theme.Space.pt16)
                    Text(title(task))
                        .textStyle(.title)
                        .foregroundStyle(done ? Theme.textSecondary : Theme.text)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(Theme.Layout.cardPaddingSmall)
            }
            .frame(minWidth: Theme.Layout.setupCardMin, maxWidth: .infinity, alignment: .topLeading)
            .frame(height: Theme.Layout.setupCardHeight, alignment: .top)
            .surface(Theme.raised, radius: radius)
            .contentShape(Theme.shape(radius))
        }
        .buttonStyle(.plain)
        .disabled(task == .talkToAgent)
        .accessibilityLabel("\(title(task))\(done ? ", done" : task == next ? ", next" : "")")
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
        case .talkToAgent: "Talk to your agent once"
        case .chooseModel: "Choose your model"
        case .connectGitHub: "Connect GitHub"
        case .pickAgent: "Pick your default agent"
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
