import SwiftUI

/// Per-context writing style: Formal / Casual / Very casual, like Wispr's Style tab.
struct StyleView: View {
    @Environment(AppState.self) private var app
    @State private var category: StyleCategory = .personal
    @State private var visible = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                PageHeader(title: "Style", subtitle: "Sotto matches how you write in each kind of app.")
                    .entrance(0, visible: visible)

                CategoryTabs(selection: $category).entrance(1, visible: visible)

                Text("Applies in \(category.apps).")
                    .font(Typo.caption).foregroundStyle(Theme.inkMuted)
                    .entrance(1, visible: visible)

                HStack(alignment: .top, spacing: 12) {
                    ForEach(StyleTone.allCases) { tone in
                        ToneCard(tone: tone, category: category,
                                 selected: app.prefs.styles[category] == tone) {
                            withAnimation(Motion.pick(Motion.snappy)) { app.prefs.styles[category] = tone }
                        }
                    }
                }
                .id(category)
                .transition(.opacity)
                .entrance(2, visible: visible)

                PolishCard().entrance(3, visible: visible)
            }
            .padding(.horizontal, 36).padding(.top, 34).padding(.bottom, 40)
            .frame(maxWidth: 860)
            .frame(maxWidth: .infinity)
        }
        .animation(Motion.pick(Motion.soft), value: category)
        .modifier(AppearFlag(visible: $visible))
    }
}

private struct CategoryTabs: View {
    @Binding var selection: StyleCategory
    @Namespace private var ns
    var body: some View {
        HStack(spacing: 2) {
            ForEach(StyleCategory.allCases) { c in
                Button { selection = c } label: {
                    Text(c.title)
                        .font(.system(size: 13, weight: selection == c ? .semibold : .regular))
                        .foregroundStyle(selection == c ? Theme.ink : Theme.inkMuted)
                        .padding(.horizontal, 14).frame(height: 32)
                        .background {
                            if selection == c {
                                Capsule().fill(Theme.surface)
                                    .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
                                    .matchedGeometryEffect(id: "tab", in: ns)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Theme.surfaceSunk, in: Capsule())
        .animation(Motion.pick(Motion.snappy), value: selection)
    }
}

private struct ToneCard: View {
    let tone: StyleTone
    let category: StyleCategory
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(tone.title).font(Typo.title(20)).foregroundStyle(Theme.ink)
                    Text(tone.detail).font(Typo.caption).foregroundStyle(Theme.inkMuted)
                }
                Text(tone.example(for: category))
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.ink)
                    .padding(12)
                    .frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
                    .background(selected ? Theme.surface : Theme.surfaceSunk, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 18))
                        .foregroundStyle(selected ? Theme.highlightInk : Theme.inkFaint)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Theme.highlight : Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radiusL, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusL, style: .continuous)
                .strokeBorder(selected ? Theme.highlightInk.opacity(0.7) : (hovering ? Theme.inkFaint : Theme.hairline), lineWidth: selected ? 1.5 : 1))
            .offset(y: hovering && !selected ? -2 : 0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(Motion.pick(Motion.snappy)) { hovering = h } }
    }
}

private struct PolishCard: View {
    @Environment(AppState.self) private var app
    var body: some View {
        @Bindable var prefs = app.prefs
        Card {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "sparkles").font(.system(size: 16)).foregroundStyle(Theme.highlightInk)
                    .frame(width: 34, height: 34).background(Theme.highlight, in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 4) {
                    Text("AI polish").font(Typo.headline).foregroundStyle(Theme.ink)
                    Text("Use the on-device language model to fix grammar, remove false starts (“no wait, I mean…”) and format lists. "
                         + (app.hardware.isAppleSilicon ? "" : "On Intel Macs this adds a couple of seconds per dictation."))
                        .font(Typo.caption).foregroundStyle(Theme.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Toggle("", isOn: $prefs.aiPolish).toggleStyle(.switch).labelsHidden().tint(Theme.highlightInk)
            }
        }
    }
}
