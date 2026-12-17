import SottoKit
import SwiftUI

/// Lexicon (DIRECTION-v3 §8): your own terms on top (names and project words whose spelling Sotto keeps),
/// names suggested from the repo you last prompted in, then the expert terms Sotto can add, by field and
/// searchable, a page at a time from `lexicon.list`.
struct LexiconView: View {
    let model: AppModel
    @State private var field: String?
    @State private var query = ""
    @State private var expanded: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let page = model.lexicon
        Page(title: "Lexicon", subtitle: "Words Sotto spells your way, and expert terms it may add.") {
            UserTermsSection(model: model)
            GroupHeader(title: "Expert terms") {
                SearchField(prompt: "Search terms", text: $query).frame(width: 240)
            }
            .padding(.top, Theme.Layout.sectionGap)
            if let page {
                FlowLayout(spacing: Theme.Space.pt6) {
                    chip("All", count: page.fields.reduce(0) { $0 + $1.count }, field: nil)
                    ForEach(page.fields, id: \.field) { chip($0.title, count: $0.count, field: $0.field) }
                }
                .padding(.bottom, 16)
                if page.entries.isEmpty {
                    Text("No terms match.")
                        .font(Theme.font(.body))
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    CardGroup {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(page.entries) { entry in
                                row(entry, last: entry.id == page.entries.last?.id)
                            }
                        }
                    }
                    if page.entries.count < page.total {
                        Button("Show more (\(HistoryStats.grouped(page.total - page.entries.count)) left)") {
                            model.actions.loadLexicon(field, query, page.entries.count)
                        }
                        .buttonStyle(PillButtonStyle())
                        .frame(maxWidth: .infinity)
                        .padding(.top, 16)
                    }
                }
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.vertical, 24)
            }
        }
        .task(id: "\(field ?? "")|\(query)") {
            // Typing settles for 200 ms before the daemon is asked; a new keystroke cancels the wait.
            if !query.isEmpty { try? await Task.sleep(for: .milliseconds(200)) }
            guard !Task.isCancelled else { return }
            model.actions.loadLexicon(field, query, 0)
        }
    }

    private func chip(_ title: String, count: Int, field value: String?) -> some View {
        let on = field == value
        return Button { field = value } label: {
            HStack(spacing: Theme.Space.pt6) {
                Text(title)
                Text(HistoryStats.grouped(count)).foregroundStyle(Theme.textTertiary)
            }
            .font(Theme.font(.label, weight: .medium))
            .foregroundStyle(on ? Theme.text : Theme.textSecondary)
            .padding(.horizontal, Theme.Space.pt12)
            .frame(height: 28)
            .background(on ? Theme.selected : .clear, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.line, lineWidth: Theme.hairline))
            .animation(Motion.settle(reduceMotion), value: on)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func row(_ entry: LexiconTermInfo, last: Bool) -> some View {
        let open = expanded == entry.id
        return VStack(alignment: .leading, spacing: 0) {
            SpringHeight {
                VStack(alignment: .leading, spacing: 0) {
                    Button {
                        withAnimation(Motion.morph(reduceMotion)) { expanded = open ? nil : entry.id }
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 16) {
                            Text(entry.term)
                                .font(Theme.font(.body, weight: .medium))
                                .foregroundStyle(Theme.text)
                                .frame(width: 200, alignment: .leading)
                            Text(entry.definition)
                                .font(Theme.font(.body))
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(open ? nil : 1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, Theme.Space.pt16)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if open {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Settles")
                                .font(Theme.font(.caption, weight: .semibold))
                                .foregroundStyle(Theme.textTertiary)
                                .accessibilityAddTraits(.isHeader)
                            Text(entry.settles)
                                .font(Theme.font(.body))
                                .lineSpacing(4)
                                .foregroundStyle(Theme.text)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                        .padding(.leading, 200 + Theme.Space.pt16)
                        .padding(.bottom, Theme.Space.pt16)
                        .transition(.opacity.animation(Motion.settle(reduceMotion)))
                    }
                }
                .padding(.horizontal, Theme.Layout.cardPaddingList)
            }
            .divider(.bottom, leading: Theme.Layout.cardPaddingList, shown: !last)
        }
    }
}

/// Your terms: add, edit and remove (a term and an optional one-line definition), and the repo's suggested
/// names, each added with one click. Every change replaces the whole list through `lexicon.setUserTerms`.
struct UserTermsSection: View {
    let model: AppModel
    /// The row being edited: an index into your terms, or `terms.count` for a new one.
    @State private var editing: Int?
    @State private var term = ""
    @State private var definition = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var terms: [UserTerm] { model.lexicon?.user ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            GroupHeader(title: "Your terms") {
                if editing == nil {
                    Button("Add a term") { begin(terms.count) }.buttonStyle(PillButtonStyle())
                }
            }
            Text("Names and project words. Sotto spells them exactly as you write them here.")
                .font(Theme.font(.body))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, Theme.Space.pt16)
            if terms.isEmpty && editing == nil {
                EmptyState(slot: .emptyLexicon, text: "No terms of your own yet. Add one, or pick a name suggested from your repo.")
            }
            if !terms.isEmpty || editing != nil {
                CardGroup {
                    ForEach(Array(terms.enumerated()), id: \.offset) { i, t in
                        if editing == i { editor(last: i == terms.count - 1 && editing != terms.count) } else { row(t, at: i) }
                    }
                    if editing == terms.count { editor(last: true) }
                }
                .animation(Motion.morph(reduceMotion), value: editing)
            }
            if let suggestions = model.lexicon?.suggestions, !suggestions.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(model.lexiconRepo.map { "Suggested from \($0)" } ?? "Suggested from this repo")
                        .font(Theme.font(.label))
                        .foregroundStyle(Theme.textTertiary)
                        .fixedSize()
                    FlowLayout(spacing: 6) {
                        ForEach(suggestions, id: \.self) { name in
                            Button { save(terms + [UserTerm(term: name)]) } label: {
                                HStack(spacing: 4) {
                                    SottoIconImage(icon: .plus, size: 12)
                                    Text(name)
                                }
                                .font(Theme.font(.label, weight: .medium))
                                .foregroundStyle(Theme.text)
                                .padding(.horizontal, Theme.Space.pt12)
                                .frame(height: 28)
                                .background(Theme.control, in: Capsule())
                                .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Add \(name)")
                            .transition(.blurIn(reduceMotion, blur: 0, scale: 0.9))
                        }
                    }
                }
                .animation(Motion.appear(reduceMotion), value: suggestions)
                .padding(.top, 14)
            }
        }
    }

    private func row(_ t: UserTerm, at i: Int) -> some View {
        SettingRow(title: t.term, detail: t.definition, last: i == terms.count - 1 && editing != terms.count) {
            HStack(spacing: 4) {
                iconButton("pencil", label: "Edit \(t.term)") { begin(i) }
                iconButton("xmark", label: "Remove \(t.term)") {
                    var all = terms
                    all.remove(at: i)
                    save(all)
                }
            }
        }
    }

    private func editor(last: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                TextField("Term", text: $term)
                    .textFieldStyle(.plain)
                    .font(Theme.font(.body))
                    .frame(width: 180)
                    .onSubmit(commit)
                TextField("What it is (optional)", text: $definition)
                    .textFieldStyle(.plain)
                    .font(Theme.font(.label))
                    .foregroundStyle(Theme.textSecondary)
                    .onSubmit(commit)
                Button("Cancel") { editing = nil }.buttonStyle(PillButtonStyle())
                Button("Save", action: commit)
                    .buttonStyle(PillButtonStyle(primary: true))
                    .disabled(term.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.horizontal, Theme.Layout.cardPaddingList)
            .frame(minHeight: Theme.Layout.rowHeight)
            .divider(.bottom, leading: Theme.Layout.cardPaddingList, shown: !last)
        }
        .transition(.opacity)
    }

    private func iconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(Theme.font(.meta, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 28, height: 28)
                .background(Theme.control, in: Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    private func begin(_ i: Int) {
        term = i < terms.count ? terms[i].term : ""
        definition = i < terms.count ? terms[i].definition ?? "" : ""
        editing = i
    }

    private func commit() {
        guard let i = editing else { return }
        let name = term.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        let line = definition.trimmingCharacters(in: .whitespaces)
        let t = UserTerm(term: name, definition: line.isEmpty ? nil : line)
        var all = terms
        if i < all.count { all[i] = t } else { all.append(t) }
        save(all)
        editing = nil
    }

    private func save(_ all: [UserTerm]) {
        model.actions.setUserTerms(all)
    }
}

/// Wraps children onto new lines (alias pills).
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for i in row.items {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row { var items: [Int] = []; var y: CGFloat = 0; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            var row = rows[rows.count - 1]
            if !row.items.isEmpty, row.width + spacing + size.width > width {
                rows.append(Row(y: row.y + row.height + spacing))
                row = rows[rows.count - 1]
            }
            row.width += (row.items.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.items.append(i)
            rows[rows.count - 1] = row
        }
        return rows
    }
}
