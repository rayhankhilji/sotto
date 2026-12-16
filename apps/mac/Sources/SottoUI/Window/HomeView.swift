import SottoKit
import SwiftUI

/// Home (DIRECTION-v3 §8): the talk key and the agents Sotto found, the stats card, set-up until it's done,
/// and history grouped by day.
struct HomeView: View {
    @Bindable var model: AppModel

    var body: some View {
        Page(bloom: true) {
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
                Text("Hold").glow()
                Text(model.settings.hotkey.label)
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .raisedCard(radius: 10)
                Text("to prompt").glow()
                AgentIcons(agents: model.detectedAgents).padding(.leading, 4)
            }
            .font(Theme.display(size: 28, weight: .medium))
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

/// Four columns: a 28 pt number and a 15 pt unit under a 13 pt label. The numbers count up when Home opens
/// (550 ms; shown at once under Reduce Motion).
struct StatsCard: View {
    let totals: HistoryStats.Totals
    @State private var counted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let k = counted || reduceMotion ? 1.0 : 0
        HStack(alignment: .top, spacing: 0) {
            column("Prompts written", Double(totals.prompts) * k) { (HistoryStats.grouped(Int($0.rounded())), nil) }
            column("Terms added", Double(totals.terms) * k) { (HistoryStats.grouped(Int($0.rounded())), nil) }
            column("Words said", Double(totals.wordsSaid) * k) { (HistoryStats.grouped(Int($0.rounded())), "words") }
            column("Time saved", totals.secondsSaved * k) { HistoryStats.duration($0).map { ($0.value, $0.unit) } ?? ("0", "min") }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 22)
        .raisedCard()
        .onAppear { withAnimation(.timingCurve(0.2, 0, 0, 1, duration: 0.55)) { counted = true } }
    }

    private func column(_ label: String, _ value: Double, _ format: @escaping (Double) -> (String, String?)) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.system(size: 13)).foregroundStyle(Theme.color(Theme.C.textSecondary))
            CountUp(value: value, format: format)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A stat number that SwiftUI interpolates frame by frame, so it counts rather than cross-fades.
struct CountUp: View, Animatable {
    var value: Double
    let format: (Double) -> (String, String?)

    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        let (number, unit) = format(value)
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(number)
                .font(Theme.display(size: 28))
                .monospacedDigit()
                .foregroundStyle(Theme.color(Theme.C.text))
                .glow()
            if let unit {
                Text(unit).font(.system(size: 15)).foregroundStyle(Theme.color(Theme.C.textSecondary))
            }
        }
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
                        CheckMark(color: Theme.color(Theme.C.success), lineWidth: 2)
                            .frame(width: 12, height: 10)
                    } else if next {
                        Circle().fill(Theme.color(Theme.C.accent)).frame(width: 8, height: 8)
                    }
                }
                Spacer(minLength: 16)
                taskIcon(task)
                    .foregroundStyle(Theme.color(Theme.C.textSecondary))
                    .padding(.bottom, 10)
                Text(title(task))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.color(Theme.C.text))
                    .glow()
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
            .background {
                // The next step stands on an aura (DIRECTION-v3 §11).
                if next { AuraImage(seed: "setup").clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)) }
            }
            .raisedCard(radius: 14, hovered: next)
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

    @ViewBuilder private func taskIcon(_ task: SetupProgress.Task) -> some View {
        switch task {
        case .talkToAgent: SottoIconImage(icon: .microphone)
        case .chooseModel: SottoIconImage(icon: .models)
        // GitHub is a service: its own mark (DIRECTION-v3 §12).
        case .connectGitHub: SottoBrandShape(brand: .github).fill(Theme.color(Theme.C.textSecondary)).frame(width: 18, height: 18)
        case .pickAgent: SottoIconImage(icon: .agents)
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
