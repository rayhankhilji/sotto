import SottoKit
import SwiftUI

/// Lexicon (SPEC §2.3): fields · terms · detail. Read-only.
struct LexiconView: View {
    let model: AppModel
    @State private var field: String?
    @State private var entryId: String?
    @State private var query = ""

    var body: some View {
        HStack(spacing: 0) {
            fields.frame(width: 212)
            divider
            terms.frame(width: 220)
            divider
            detail.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .searchable(text: $query, placement: .toolbar, prompt: "Search terms")
        .onAppear {
            if field == nil { field = model.lexicons.first?.field }
        }
    }

    private var divider: some View { Rectangle().fill(Theme.color(Theme.C.line)).frame(width: 0.5) }

    private var visibleEntries: [LexiconEntry] {
        if !query.trimmingCharacters(in: .whitespaces).isEmpty {
            return LexiconLibrary.search(query, in: model.lexicons.flatMap(\.entries))
        }
        return model.lexicons.first { $0.field == field }?.entries ?? []
    }

    private var fields: some View {
        List(model.lexicons, selection: $field) { lexicon in
            HStack {
                Text(lexicon.title).font(.system(size: 13)).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 6)
                Text("\(lexicon.entries.count)")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.color(Theme.C.textTertiary))
            }
            .tag(lexicon.field)
            .accessibilityLabel("\(lexicon.title), \(lexicon.entries.count) terms")
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
    }

    private var terms: some View {
        List(visibleEntries, selection: $entryId) { entry in
            Text(entry.term)
                .font(Theme.mono(size: 12))
                .lineLimit(1)
                .truncationMode(.tail)
                .tag(entry.id)
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder private var detail: some View {
        if let entry = model.lexicons.lazy.flatMap(\.entries).first(where: { $0.id == entryId }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(entry.term)
                        .font(Theme.mono(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.color(Theme.C.text))
                        .textSelection(.enabled)
                    Text(entry.definition)
                        .font(.system(size: 13))
                        .lineSpacing(6)
                        .foregroundStyle(Theme.color(Theme.C.textSecondary))
                        .padding(.top, 6)
                    block("Settles") { prose(entry.settles) }
                    block("What the agent should do") { prose(entry.implies) }
                    if !entry.aliases.isEmpty {
                        block("How people say it") {
                            FlowLayout(spacing: 6) {
                                ForEach(entry.aliases, id: \.self) { alias in
                                    Text(alias)
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.color(Theme.C.textSecondary))
                                        .padding(.horizontal, 10)
                                        .frame(height: 22)
                                        .background(Theme.color(Theme.C.surfaceSunken), in: Capsule())
                                }
                            }
                        }
                    }
                    if !entry.stackHints.isEmpty {
                        block("Used when the repo has") {
                            Text(entry.stackHints.joined(separator: " · "))
                                .font(Theme.mono(Theme.T.promptSmall))
                                .foregroundStyle(Theme.color(Theme.C.textSecondary))
                        }
                    }
                    if !entry.sources.isEmpty {
                        block("Sources") {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(entry.sources, id: \.self) { source in
                                    if let url = URL(string: source) {
                                        Button { model.actions.openURL(url) } label: {
                                            Text(source)
                                                .multilineTextAlignment(.leading)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                        .buttonStyle(.link)
                                        .font(Theme.mono(Theme.T.promptSmall))
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(EdgeInsets(top: 0, leading: 22, bottom: 20, trailing: 22))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            Text(visibleEntries.isEmpty ? "No terms match." : "Choose a term to see what it settles.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.color(Theme.C.textSecondary))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func block<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.color(Theme.C.textTertiary))
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .padding(.top, 18)
    }

    private func prose(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .lineSpacing(5)
            .foregroundStyle(Theme.color(Theme.C.text))
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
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
