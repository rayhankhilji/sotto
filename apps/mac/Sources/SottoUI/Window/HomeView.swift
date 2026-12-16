import SottoKit
import SwiftUI

/// Home (DIRECTION-v3 §8): the talk key and the agents Sotto found, the stats card, set-up until it's done,
/// and history grouped by day.
struct HomeView: View {
    @Bindable var model: AppModel

    var body: some View {
        Page {
            headline
            StatsCard(totals: HistoryStats.totals(model.history)).padding(.top, 28)
            let setup = model.setup
            if !setup.complete {
                SetupCards(model: model, progress: setup).padding(.top, 36)
            }
            HistorySection(model: model).padding(.top, 40)
        }
    }

    private var headline: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("Hold")
                Text(model.settings.hotkey.label)
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .background(Theme.color(Theme.C.card), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Text("to prompt")
                AgentIcons(agents: model.detectedAgents).padding(.leading, 4)
            }
            .font(.system(size: 28, weight: .medium))
            .tracking(-0.4)
            .foregroundStyle(Theme.color(Theme.C.text))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Hold \(model.settings.hotkey.spokenLabel) to prompt")
            Text("Anywhere else, it types what you say.")
                .font(.system(size: 15))
                .foregroundStyle(Theme.color(Theme.C.textSecondary))
        }
    }
}

/// The detected agents as overlapping 28 pt app icons.
struct AgentIcons: View {
    let agents: [AppModel.DetectedAgent]

    var body: some View {
        HStack(spacing: -8) {
            ForEach(agents) { agent in
                Image(nsImage: agent.icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 28, height: 28)
                    .help(agent.name)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(agents.isEmpty ? "" : "Found " + agents.map(\.name).joined(separator: ", "))
    }
}

/// Four columns: a 28 pt number and a 15 pt unit under a 13 pt label.
struct StatsCard: View {
    let totals: HistoryStats.Totals

    var body: some View {
        let time = HistoryStats.duration(totals.secondsSaved) ?? ("0", "min")
        HStack(alignment: .top, spacing: 0) {
            column("Prompts written", HistoryStats.grouped(totals.prompts), nil)
            column("Terms added", HistoryStats.grouped(totals.terms), nil)
            column("Words said", HistoryStats.grouped(totals.wordsSaid), "words")
            column("Time saved", time.value, time.unit)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 22)
        .background(Theme.color(Theme.C.card), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func column(_ label: String, _ value: String, _ unit: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.system(size: 13)).foregroundStyle(Theme.color(Theme.C.textSecondary))
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(value)
                    .font(.system(size: 28))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(Theme.color(Theme.C.text))
                if let unit {
                    Text(unit).font(.system(size: 15)).foregroundStyle(Theme.color(Theme.C.textSecondary))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Numbered set-up cards, done ones checked and the next one marked.
struct SetupCards: View {
    let model: AppModel
    let progress: SetupProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            GroupHeader("Set up")
            HStack(spacing: 10) {
                ForEach(SetupProgress.Task.allCases, id: \.self) { task in
                    card(task)
                }
            }
        }
    }

    private func card(_ task: SetupProgress.Task) -> some View {
        let done = progress.done.contains(task)
        let next = progress.next == task
        return Button { open(task) } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(String(format: "%02d", task.rawValue))
                        .font(.system(size: 13, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(Theme.color(Theme.C.textTertiary))
                    Spacer()
                    if done {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(Theme.color(Theme.C.success))
                    } else if next {
                        Circle().fill(Theme.color(Theme.C.accent)).frame(width: 8, height: 8)
                    }
                }
                Spacer(minLength: 16)
                Image(systemName: symbol(task))
                    .font(.system(size: 18))
                    .foregroundStyle(Theme.color(Theme.C.textSecondary))
                    .padding(.bottom, 10)
                Text(title(task))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.color(Theme.C.text))
                    .fixedSize(horizontal: false, vertical: true)
                if task.optional {
                    Text("Optional · better context")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.color(Theme.C.textTertiary))
                        .padding(.top, 2)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
            .background(Theme.color(next ? Theme.C.cardHover : Theme.C.card), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                if next { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.color(Theme.C.line), lineWidth: 1) }
            }
            .opacity(done ? 0.6 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(task == .talkToAgent)
        .accessibilityLabel("\(title(task))\(done ? ", done" : "")")
    }

    private func title(_ task: SetupProgress.Task) -> String {
        switch task {
        case .talkToAgent: "Talk to your agent once"
        case .chooseModel: "Choose your model"
        case .connectGitHub: "Connect GitHub"
        case .pickAgent: "Pick your default agent"
        }
    }

    private func symbol(_ task: SetupProgress.Task) -> String {
        switch task {
        case .talkToAgent: "mic"
        case .chooseModel: "cpu"
        case .connectGitHub: "arrow.triangle.branch"
        case .pickAgent: "terminal"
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

/// History: search, export and clear, day groups of rows on cards. A row opens in place on the morph spring.
struct HistorySection: View {
    @Bindable var model: AppModel
    @State private var confirmClear = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let count = model.history.filter { $0.kind != .silent }.count
        VStack(alignment: .leading, spacing: 0) {
            GroupHeader(title: "History") {
                Menu {
                    Button("Export…") { model.actions.exportHistory() }
                    Divider()
                    Button("Clear history…", role: .destructive) { confirmClear = true }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.color(Theme.C.textSecondary))
                        .frame(width: 36, height: 36)
                        .background(Theme.color(Theme.C.card), in: Circle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(model.history.isEmpty)
                .accessibilityLabel("History options")
                SearchField(prompt: "Search \(HistoryStats.grouped(count)) \(count == 1 ? "prompt" : "prompts")", text: $model.search)
                    .frame(width: 260)
            }
            if let notice = model.notice {
                Text(notice)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.color(Theme.C.textSecondary))
                    .padding(.bottom, 12)
            }
            if model.history.isEmpty {
                Text("Nothing yet. Hold \(model.settings.hotkey.label) in your agent and say what you want built.")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.color(Theme.C.textSecondary))
                    .padding(.vertical, 24)
            } else if model.filteredHistory.isEmpty {
                Text("Nothing you said matches “\(model.search)”.")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.color(Theme.C.textSecondary))
                    .padding(.vertical, 24)
            }
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(HistoryGrouping.groups(model.filteredHistory)) { group in
                    Text(group.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.color(Theme.C.textTertiary))
                        .padding(.top, 8)
                        .padding(.bottom, 10)
                        .accessibilityAddTraits(.isHeader)
                    let rows = HistoryRow.rows(group.entries)
                    CardGroup {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                            switch row {
                            case .entry(let entry):
                                HistoryItem(model: model, entry: entry, expanded: model.expanded == entry.id, last: i == rows.count - 1) {
                                    withAnimation(Motion.morph(reduceMotion)) {
                                        model.expanded = model.expanded == entry.id ? nil : entry.id
                                    }
                                }
                            case .silent(let first, let n):
                                SilentRow(date: first.date, count: n, last: i == rows.count - 1) { model.settingsPane = .dictation }
                            }
                        }
                    }
                    .padding(.bottom, 20)
                }
            }
        }
        .confirmationDialog("Clear all history?", isPresented: $confirmClear) {
            Button("Clear history", role: .destructive) { model.actions.clearHistory() }
        } message: {
            Text("Everything you said and every prompt is removed from this Mac.")
        }
        .background {
            // ⌘Z restores the last deleted entry (this session only).
            Button("Undo delete") { model.actions.undoDelete() }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(model.deleted.isEmpty)
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
    }
}

/// One history row: the time, what you said, and behind a 1 px rule the prompt it became with its agent.
/// Open, the full prompt with the agents to rewrite it for, Copy and Insert again.
struct HistoryItem: View {
    let model: AppModel
    let entry: HistoryEntry
    let expanded: Bool
    let last: Bool
    let toggle: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            SpringHeight {
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Text(entry.date.formatted(date: .omitted, time: .shortened))
                        .font(.system(size: 13))
                        .monospacedDigit()
                        .foregroundStyle(Theme.color(Theme.C.textTertiary))
                        .frame(width: 64, alignment: .leading)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(entry.kind == .prompt ? entry.utterance : entry.text)
                            .font(.system(size: 15))
                            .lineSpacing(3)
                            .foregroundStyle(Theme.color(Theme.C.text))
                            .lineLimit(expanded ? nil : 2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if let typedIn = entry.typedIn {
                            Text(typedIn)
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.color(Theme.C.textTertiary))
                        }
                        if entry.kind == .prompt { prompt }
                        if expanded { actions }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .contentShape(Rectangle())
                .onTapGesture(perform: toggle)
            }
            if !last { Hairline().padding(.horizontal, 18) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: expanded ? "Close" : "Open", toggle)
        .contextMenu {
            Button("Copy") { model.actions.copy(entry.text) }
            Button("Insert again") { model.actions.insertAgain(entry) }
            Divider()
            menuItems
        }
    }

    private var prompt: some View {
        HStack(alignment: .top, spacing: 12) {
            Rectangle().fill(Theme.color(Theme.C.line)).frame(width: 1)
            VStack(alignment: .leading, spacing: 8) {
                PromptText(text: expanded ? entry.text : preview, terms: entry.terms,
                           ink: Theme.color(expanded ? Theme.C.text : Theme.C.textSecondary),
                           accent: Theme.color(Theme.C.accent), animate: false)
                    .lineLimit(expanded ? nil : 2)
                if !expanded { AgentChip(agent: entry.target?.agent) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var actions: some View {
        HStack(spacing: 8) {
            if entry.kind == .prompt, let agent = entry.target?.agent {
                HStack(spacing: 2) {
                    ForEach(CardKeys.targets, id: \.self) { target in
                        Button { model.actions.retarget(entry, target) } label: {
                            Text(AgentPill.name(target))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Theme.color(target == agent ? Theme.C.text : Theme.C.textSecondary))
                                .padding(.horizontal, 10)
                                .frame(height: 26)
                                .background(target == agent ? Theme.color(Theme.C.control) : .clear, in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(target == agent ? .isSelected : [])
                    }
                }
                .padding(2)
                .background(Theme.color(Theme.C.cardHover), in: Capsule())
                .disabled(model.retargeting != nil)
                if model.retargeting == entry.id { ProgressView().controlSize(.small) }
            }
            Spacer(minLength: 8)
            Menu { menuItems } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.color(Theme.C.textSecondary))
                    .frame(width: 30, height: 30)
                    .background(Theme.color(Theme.C.control), in: Circle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More")
            Button("Copy") { model.actions.copy(entry.text) }.buttonStyle(PillButtonStyle())
            Button("Insert again") { model.actions.insertAgain(entry) }.buttonStyle(PillButtonStyle(primary: true))
        }
        .padding(.top, 4)
    }

    /// The row's ⋯ menu (and the tail of its context menu): where this app should prompt, then Delete.
    @ViewBuilder private var menuItems: some View {
        if let app = entry.app, app.bundleId != nil {
            RouteMenuItems(model: model, app: app)
            Divider()
        }
        Button("Delete") { model.actions.delete(entry) }
    }

    /// The first two non-empty lines of what was sent.
    private var preview: String {
        entry.text.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.prefix(2).joined(separator: "\n")
    }
}

struct AgentChip: View {
    let agent: AgentKind?

    var body: some View {
        Text(AgentPill.name(agent))
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Theme.color(Theme.C.textSecondary))
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(Theme.color(Theme.C.control), in: Capsule())
    }
}

/// A run of silent recordings, as one row.
struct SilentRow: View {
    let date: Date
    let count: Int
    let last: Bool
    let check: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(date.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 13))
                    .monospacedDigit()
                    .foregroundStyle(Theme.color(Theme.C.textTertiary))
                    .frame(width: 64, alignment: .leading)
                Text(count > 1 ? "Nothing heard ×\(count)" : "Nothing heard")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.color(Theme.C.textSecondary))
                Button("Check the microphone", action: check)
                    .buttonStyle(.plain)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.color(Theme.C.text))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            if !last { Hairline().padding(.horizontal, 18) }
        }
    }
}
