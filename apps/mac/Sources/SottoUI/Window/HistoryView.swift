import SottoKit
import SwiftUI

/// History (DIRECTION-v3 §4): the compression line, then mini cards (what you said in its box, the first
/// two lines of what was sent). A card opens in place to the whole prompt, with the agent, Copy and Insert
/// again.
struct HistoryView: View {
    @Bindable var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if model.history.isEmpty {
                VStack(spacing: 20) {
                    OverlayDemo(utterance: "make the felt look worn where people lean on the table", agent: .claudeCode)
                        .frame(height: 150)
                    Text("Hold \(model.settings.hotkey.label) and say what you want.")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.color(Theme.C.textSecondary))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Column {
                    if let stats = HistoryStats.line(model.history) {
                        Text(stats)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.color(Theme.C.textTertiary))
                            .padding(.bottom, 8)
                    }
                    if let notice = model.notice {
                        Text(notice)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.color(Theme.C.textSecondary))
                            .padding(.bottom, 8)
                    }
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(HistoryGrouping.groups(model.filteredHistory)) { group in
                            Text(group.title)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Theme.color(Theme.C.textTertiary))
                                .padding(.top, 20)
                                .accessibilityAddTraits(.isHeader)
                            ForEach(group.entries) { entry in
                                HistoryItem(model: model, entry: entry, expanded: model.expanded == entry.id) {
                                    withAnimation(Motion.morph(reduceMotion)) {
                                        model.expanded = model.expanded == entry.id ? nil : entry.id
                                    }
                                }
                            }
                        }
                    }
                    if model.filteredHistory.isEmpty {
                        Text("Nothing you said matches “\(model.search)”.")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.color(Theme.C.textSecondary))
                            .padding(.top, 24)
                    }
                }
            }
        }
        .searchable(text: $model.search, placement: .toolbar, prompt: "Search what you said")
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

struct HistoryItem: View {
    let model: AppModel
    let entry: HistoryEntry
    let expanded: Bool
    let toggle: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(action: toggle) {
                VStack(alignment: .leading, spacing: 10) {
                    TranscriptBox(text: entry.utterance, fill: Theme.color(Theme.C.surfaceSunken), ink: Theme.color(Theme.C.textSecondary),
                                  compact: !expanded)
                    PromptText(text: expanded ? entry.text : preview, terms: entry.terms, ink: Theme.color(Theme.C.text),
                               accent: Theme.color(Theme.C.signal), animate: false)
                        .lineLimit(expanded ? nil : 2)
                    Text(meta)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.color(Theme.C.textSecondary))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(expanded ? "Closes the prompt" : "Opens the prompt")

            if expanded {
                HStack(spacing: 10) {
                    if entry.kind == .prompt, let agent = entry.target?.agent {
                        Picker("Agent", selection: Binding(get: { agent }, set: { model.actions.retarget(entry, $0) })) {
                            ForEach(CardKeys.targets, id: \.self) { Text($0.productName).tag($0) }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .fixedSize()
                        .disabled(model.retargeting != nil)
                    }
                    Spacer(minLength: 8)
                    Button("Copy") { model.actions.copy(entry.text) }.buttonStyle(SottoButtonStyle(.secondary))
                    Button("Insert again") { model.actions.insertAgain(entry) }.buttonStyle(SottoButtonStyle(.primary))
                }
                .transition(.blurIn(reduceMotion))
            }
        }
        .padding(12)
        .background(Theme.color(Theme.C.surface), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contextMenu {
            Button("Copy prompt") { model.actions.copy(entry.text) }
            Button("Insert again") { model.actions.insertAgain(entry) }
            Divider()
            Button("Delete") { model.actions.delete(entry) }
        }
    }

    /// The first two non-empty lines of what was sent.
    private var preview: String {
        entry.text.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.prefix(2).joined(separator: "\n")
    }

    private var meta: String {
        let agent = entry.kind == .prompt ? AgentPill.name(entry.target?.agent) : "Dictation"
        var m = ([agent] + [entry.repoName].compactMap { $0 } + [entry.date.formatted(date: .omitted, time: .shortened)]).joined(separator: " · ")
        if !entry.inserted { m += " · not inserted" }
        return m
    }
}
