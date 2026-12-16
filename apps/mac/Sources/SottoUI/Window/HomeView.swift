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
                    .padding(.horizontal, Theme.Space.pt8)
                    .frame(height: 26)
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

/// Set-up (§4, §6): a recessed `base` well (radius `lg`) with its intro column at 24 padding and the cards
/// 6 pt in from its edge, 6 apart. Each card is 220 × 264, raised, radius `md` (`lg` − 6), with its
/// photograph as the top 128 pt; done ones carry the accent check that draws itself.
struct SetupCards: View {
    let model: AppModel
    let progress: SetupProgress

    var body: some View {
        let inset = Theme.Space.pt6
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: Theme.Space.pt4) {
                Text("Set up").textStyle(.title).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
                Text("\(progress.done.count) of \(SetupProgress.Task.allCases.count) done")
                    .textStyle(.label)
                    .foregroundStyle(Theme.textSecondary)
                Spacer(minLength: 0)
            }
            .padding(Theme.Space.pt24)
            .frame(width: 168, alignment: .leading)
            ScrollView(.horizontal) {
                HStack(spacing: inset) {
                    ForEach(SetupProgress.Task.allCases, id: \.self) { task in card(task) }
                }
                .padding(inset)
            }
            .scrollIndicators(.never)
        }
        .background(Theme.base, in: Theme.shape(Theme.Radius.lg))
        .clipShape(Theme.shape(Theme.Radius.lg))
    }

    private func card(_ task: SetupProgress.Task) -> some View {
        let done = progress.done.contains(task)
        let radius = Theme.Radius.nested(in: Theme.Radius.lg, inset: Theme.Space.pt6)
        return Button { open(task) } label: {
            VStack(alignment: .leading, spacing: 0) {
                ImageSlot(cover: cover(task), radius: radius).frame(height: Theme.Layout.setupCover)
                VStack(alignment: .leading, spacing: Theme.Space.pt4) {
                    HStack {
                        Text(String(format: "%02d", task.rawValue))
                            .textStyle(.caption)
                            .foregroundStyle(Theme.textTertiary)
                        Spacer()
                        if done {
                            ZStack {
                                Circle().fill(Theme.accent)
                                CheckMark(color: Theme.onAccent, lineWidth: Tokens.Stroke.icon).frame(width: 8, height: 6)
                            }
                            .frame(width: 16, height: 16)
                        }
                    }
                    Spacer(minLength: 0)
                    Text(title(task))
                        .textStyle(.title)
                        .foregroundStyle(done ? Theme.textSecondary : Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(detail(task))
                        .textStyle(.label)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)
                }
                .padding(Theme.Space.pt16)
            }
            .frame(width: Theme.Layout.setupCardWidth, height: Theme.Layout.setupCardHeight, alignment: .topLeading)
            .surface(Theme.raised, radius: radius)
            .contentShape(Theme.shape(radius))
        }
        .buttonStyle(.plain)
        .disabled(task == .talkToAgent)
        .accessibilityLabel("\(title(task))\(done ? ", done" : "")")
    }

    private func cover(_ task: SetupProgress.Task) -> ImageCatalog.Slot {
        switch task {
        case .talkToAgent: .setupFirstPrompt
        case .chooseModel: .setupModel
        case .connectGitHub: .setupGitHub
        case .pickAgent: .setupDefaultAgent
        }
    }

    private func detail(_ task: SetupProgress.Task) -> String {
        switch task {
        case .talkToAgent: "Hold the key in your agent and say what to build."
        case .chooseModel: "Pick what writes your prompts."
        case .connectGitHub: "Optional. Issues make prompts sharper."
        case .pickAgent: "For prompts said outside a known agent."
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
