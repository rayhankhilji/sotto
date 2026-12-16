import SottoKit
import SwiftUI

/// Lexicon (DIRECTION-v3 §8): the expert terms Sotto can add, by field and searchable. A row opens in place
/// to what the term settles, what the agent should do, how people say it and the sources.
struct LexiconView: View {
    let model: AppModel
    @State private var field: String?
    @State private var expanded: String?
    @State private var query = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Page(title: "Lexicon") {
            HStack(alignment: .top, spacing: 16) {
                Text("Terms Sotto adds to a prompt when what you describe has a precise name. Each is underlined in the prompt.")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.color(Theme.C.textSecondary))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                SearchField(prompt: "Search terms", text: $query).frame(width: 240)
            }
            .padding(.bottom, 20)
            FlowLayout(spacing: 6) {
                chip("All", count: model.lexicons.reduce(0) { $0 + $1.entries.count }, field: nil)
                ForEach(model.lexicons, id: \.field) { chip($0.title, count: $0.entries.count, field: $0.field) }
            }
            .padding(.bottom, 16)
            if entries.isEmpty {
                Text("No terms match.")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.color(Theme.C.textSecondary))
                    .padding(.top, 8)
            } else {
                CardGroup {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(entries, id: \.id) { entry in
                            row(entry, last: entry.id == entries.last?.id)
                        }
                    }
                }
            }
        }
    }

    private var entries: [LexiconEntry] {
        let pool = field.map { f in model.lexicons.first { $0.field == f }?.entries ?? [] } ?? model.lexicons.flatMap(\.entries)
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? pool : LexiconLibrary.search(q, in: pool)
    }

    private func chip(_ title: String, count: Int, field value: String?) -> some View {
        let on = field == value
        return Button { field = value } label: {
            HStack(spacing: 5) {
                Text(title)
                Text("\(count)").foregroundStyle(Theme.color(on ? Theme.C.onPrimary : Theme.C.textTertiary))
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Theme.color(on ? Theme.C.onPrimary : Theme.C.text))
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(Theme.color(on ? Theme.C.primary : Theme.C.card), in: Capsule())
            .animation(Motion.settle(reduceMotion), value: on)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func row(_ entry: LexiconEntry, last: Bool) -> some View {
        let open = expanded == entry.id
        return VStack(alignment: .leading, spacing: 0) {
            SpringHeight {
                VStack(alignment: .leading, spacing: 0) {
                    Button {
                        withAnimation(Motion.morph(reduceMotion)) { expanded = open ? nil : entry.id }
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 16) {
                            Text(entry.term)
                                .font(Theme.mono(size: 13))
                                .foregroundStyle(Theme.color(Theme.C.text))
                                .frame(width: 200, alignment: .leading)
                            Text(entry.definition)
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.color(Theme.C.textSecondary))
                                .lineLimit(open ? nil : 1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 14)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if open {
                        detail(entry)
                            .padding(.leading, 216)
                            .padding(.bottom, 16)
                            .transition(.opacity.animation(Motion.settle(reduceMotion)))
                    }
                }
                .padding(.horizontal, 18)
            }
            if !last { Hairline().padding(.horizontal, 18) }
        }
    }

    private func detail(_ entry: LexiconEntry) -> some View {
        VStack(alignment: .leading, spacing: 0) {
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
                                .background(Theme.color(Theme.C.control), in: Capsule())
                        }
                    }
                }
            }
            if !entry.stackHints.isEmpty {
                block("Used when the repo has") {
                    Text(entry.stackHints.joined(separator: " · "))
                        .font(Theme.mono(size: 12))
                        .foregroundStyle(Theme.color(Theme.C.textSecondary))
                }
            }
            if !entry.sources.isEmpty {
                block("Sources") {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(entry.sources, id: \.self) { source in
                            if let url = URL(string: source) {
                                Button { model.actions.openURL(url) } label: {
                                    Text(source).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                                }
                                .buttonStyle(.link)
                                .font(Theme.mono(size: 11.5))
                            }
                        }
                    }
                }
            }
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
        .padding(.top, 12)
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
