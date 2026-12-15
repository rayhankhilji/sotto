import SottoKit
import SwiftUI

/// History (DIRECTION-v2): the compression line, then a feed of what you said over what was sent. An entry
/// opens in place into the instrument sheet, with retarget tabs, Copy and Insert again.
struct HistoryView: View {
    @Bindable var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if model.history.isEmpty {
                VStack(spacing: 20) {
                    InstrumentDemo(utterance: "make the felt look worn where people lean on the table", agent: .claudeCode)
                        .frame(height: 90)
                    Text("Hold \(model.settings.hotkey.label) and say what you want.")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.color(Theme.C.textSecondary))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Column {
                    if let stats = HistoryStats.line(model.history) {
                        Text(stats)
                            .font(Theme.mono(size: 11))
                            .foregroundStyle(Theme.color(Theme.C.textTertiary))
                            .padding(.bottom, 8)
                    }
                    if let notice = model.notice {
                        Text(notice)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.color(Theme.C.textSecondary))
                            .padding(.bottom, 8)
                    }
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(HistoryGrouping.groups(model.filteredHistory)) { group in
                            Text(group.title)
                                .font(Theme.mono(size: 11))
                                .foregroundStyle(Theme.color(Theme.C.textTertiary))
                                .padding(.top, 20)
                                .accessibilityAddTraits(.isHeader)
                            ForEach(group.entries) { entry in
                                HistoryItem(model: model, entry: entry, expanded: model.expanded == entry.id) {
                                    withAnimation(Motion.morph(reduceMotion)) {
                                        model.expanded = model.expanded == entry.id ? nil : entry.id
                                    }
                                }
                                Rectangle().fill(Theme.color(Theme.C.line)).frame(height: 0.5)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: toggle) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(entry.utterance)
                            .font(Theme.display(size: 15))
                            .lineSpacing(21 - 15 * 1.2)
                            .foregroundStyle(Theme.color(Theme.C.textSpoken))
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(meta)
                            .font(Theme.mono(size: 11))
                            .foregroundStyle(Theme.color(Theme.C.textTertiary))
                            .lineLimit(1)
                    }
                    if !expanded {
                        firstLine
                    }
                }
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(expanded ? "Closes the prompt" : "Opens the prompt")

            if expanded {
                PromptSheet(text: entry.text, terms: entry.terms, target: entry.target?.agent, context: entry.repoName,
                            onRetarget: entry.kind == .prompt && model.retargeting == nil ? { model.actions.retarget(entry, $0) } : nil) {
                    HStack(spacing: 12) {
                        if entry.kind == .prompt {
                            FidelityMark(terms: entry.terms.count, specifics: entry.specifics, clean: entry.fidelityOK)
                        } else {
                            Text("Dictation").font(Theme.mono(size: 11)).foregroundStyle(Ink.white(0.5))
                        }
                        Spacer(minLength: 8)
                        InkHint(text: "Insert again", primary: true) { model.actions.insertAgain(entry) }
                        InkHint(text: "Copy") { model.actions.copy(entry.text) }
                    }
                }
                .background { InstrumentSurface(radius: 20) }
                .environment(\.colorScheme, .dark)
                .padding(.bottom, 16)
                .transition(.scale(scale: 0.96, anchor: .top).combined(with: .opacity))
            }
        }
        .contextMenu {
            Button("Copy prompt") { model.actions.copy(entry.text) }
            Button("Insert again") { model.actions.insertAgain(entry) }
            Divider()
            Button("Delete") { model.actions.delete(entry) }
        }
    }

    /// The first line of what was sent, in mono, with what Sotto added underlined in yellow.
    private var firstLine: some View {
        let line = entry.text.split(separator: "\n").first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map(String.init) ?? entry.text
        return PromptSegments.split(line, terms: entry.terms).reduce(Text(verbatim: "")) { text, segment in
            let piece = Text(verbatim: segment.text)
            let styled: Text = switch segment.kind {
            case .plain: piece.foregroundStyle(Theme.color(Theme.C.text))
            case .label: piece.foregroundStyle(Theme.color(Theme.C.textTertiary))
            case .term: piece.foregroundStyle(Theme.color(Theme.C.text)).underline(true, color: Theme.color(Theme.C.signal))
            }
            return Text("\(text)\(styled)")
        }
        .font(Theme.mono(size: 12))
        .lineLimit(1)
        .truncationMode(.tail)
    }

    private var meta: String {
        let agent = entry.kind == .prompt ? entry.target?.agent.shortName ?? "Prompt" : "Dictation"
        var m = "\(agent) · \(entry.date.formatted(date: .omitted, time: .shortened))"
        if !entry.inserted { m += " · not inserted" }
        return m
    }
}
