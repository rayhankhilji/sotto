import SwiftUI
import SwiftData

struct HomeView: View {
    @Environment(AppState.self) private var app
    @Query(sort: \Dictation.createdAt, order: .reverse) private var history: [Dictation]
    @State private var search = ""
    @State private var searching = false

    var body: some View {
        Page {
            Text(greeting).font(Typo.serif(38)).foregroundStyle(Theme.ink).appears(0)

            HStack(alignment: .top, spacing: 16) {
                Hero().appears(1)
                StatsCard(history: history).frame(width: 240).appears(2)
            }

            if !app.dictation.learnedWords.isEmpty {
                LearnedBanner(words: app.dictation.learnedWords) { app.dictation.clearLearned() }
                    .transition(.opacity.combined(with: .offset(y: -6)))
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    if searching {
                        SearchField(text: $search).transition(.opacity.combined(with: .scale(scale: 0.95, anchor: .leading)))
                    }
                    Spacer()
                    IconButton(symbol: searching ? "xmark" : "magnifyingglass", help: "Search transcripts") {
                        withAnimation(Motion.pick(Motion.morph)) { searching.toggle(); if !searching { search = "" } }
                    }
                }
                HistoryList(items: filtered)
            }
            .appears(3)
        }
        .animation(Motion.pick(Motion.glide), value: app.dictation.learnedWords)
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        let part = hour < 12 ? "Good morning" : (hour < 18 ? "Good afternoon" : "Good evening")
        let name = app.prefs.firstName
        return name.isEmpty ? part : "\(part), \(name)"
    }

    private var filtered: [Dictation] {
        guard !search.isEmpty else { return history }
        return history.filter { $0.text.localizedCaseInsensitiveContains(search) }
    }
}

// MARK: Hero

private struct Hero: View {
    @Environment(AppState.self) private var app
    @State private var demo = DemoDriver(.dictate(heard: "", written: ""))

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Wallpaper()
            SottoBarView(model: demo.bar)
                .frame(width: 280, height: 120)
                .allowsHitTesting(false)
                .padding(.trailing, 6)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("Hold down").font(Typo.serif(32)).foregroundStyle(Brand.paper)
                    KeysView(keys: app.prefs.talkKeys, dark: true).scaleEffect(1.15).padding(.horizontal, 4)
                    Text("to dictate").font(Typo.serif(32)).foregroundStyle(Brand.paper)
                }
                Text("Sotto works in every app: email, messages, docs, your editor.")
                    .font(Typo.body).foregroundStyle(Brand.paper.opacity(0.68))
                Button("See how it works") { app.showDemo = true }
                    .buttonStyle(.sotto(.onDark, size: .small))
                    .padding(.top, 6)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(height: 196)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.black.opacity(0.06)))
        .onAppear {
            demo.setKeys(talk: app.prefs.talkKeys, command: app.prefs.shortcuts.glyphs(.commandMode))
            demo.start()
        }
        .onDisappear { demo.stop() }
    }
}

// MARK: Stats

private struct StatsCard: View {
    let history: [Dictation]

    var body: some View {
        let words = history.reduce(0) { $0 + $1.wordCount }
        let seconds = history.reduce(0.0) { $0 + $1.durationSeconds }
        let wpm = seconds > 5 ? Int(Double(words) / (seconds / 60)) : 0
        VStack(alignment: .leading, spacing: 0) {
            Stat(value: compact(words), label: "total words")
            Stat(value: wpm > 0 ? "\(wpm)" : "–", label: "wpm")
            Stat(value: "\(streak)", label: streak == 1 ? "day streak" : "day streak")
            RowDivider().padding(.vertical, 12)
            VStack(alignment: .leading, spacing: 6) {
                Text("Time saved").font(Typo.headline).foregroundStyle(Theme.ink)
                Text(timeSaved(words: words, speakingSeconds: seconds))
                    .font(Typo.caption).foregroundStyle(Theme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 196, alignment: .top)
        .background(Theme.surfaceMuted.opacity(0.7), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.line))
    }

    private func compact(_ n: Int) -> String {
        n >= 1000 ? String(format: "%.1fK", Double(n) / 1000) : "\(n)"
    }

    /// Typing at ~40 wpm vs. how long you actually spoke.
    private func timeSaved(words: Int, speakingSeconds: Double) -> String {
        let typingMinutes = Double(words) / 40
        let saved = max(0, typingMinutes - speakingSeconds / 60)
        if saved < 1 { return "Grows as you talk." }
        return saved < 60 ? "About \(Int(saved)) minutes vs. typing." : String(format: "About %.1f hours vs. typing.", saved / 60)
    }

    private var streak: Int {
        let cal = Calendar.current
        let days = Set(history.map { cal.startOfDay(for: $0.createdAt) })
        var day = cal.startOfDay(for: Date())
        if !days.contains(day) { day = cal.date(byAdding: .day, value: -1, to: day)! }
        var count = 0
        while days.contains(day) { count += 1; day = cal.date(byAdding: .day, value: -1, to: day)! }
        return count
    }
}

private struct Stat: View {
    let value: String
    let label: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(value).font(Typo.serif(30)).foregroundStyle(Theme.ink).contentTransition(.numericText())
            Text(label).font(Typo.callout).foregroundStyle(Theme.ink2)
        }
        .frame(height: 38)
    }
}

// MARK: Learned

private struct LearnedBanner: View {
    let words: [String]
    let dismiss: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "brain.head.profile").foregroundStyle(Theme.irisInk)
            Text("Sotto learned **\(words.joined(separator: ", "))** from your edits. It's in your dictionary now.")
                .font(Typo.body).foregroundStyle(Theme.ink)
            Spacer()
            IconButton(symbol: "xmark", help: "Dismiss", action: dismiss)
        }
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 10)
        .background(Theme.irisWash, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: History

private struct HistoryList: View {
    let items: [Dictation]

    var body: some View {
        if items.isEmpty {
            EmptyStateView(symbol: "waveform", title: "Your words will live here",
                           message: "Everything you dictate shows up here so you can copy or reuse it. It never leaves this Mac.")
        } else {
            LazyVStack(alignment: .leading, spacing: 22) {
                ForEach(grouped, id: \.0) { title, group in
                    VStack(alignment: .leading, spacing: 8) {
                        SectionLabel(text: title, trailing: "\(group.reduce(0) { $0 + $1.wordCount }) words")
                        VStack(spacing: 0) {
                            ForEach(Array(group.enumerated()), id: \.element.id) { i, item in
                                HistoryRow(item: item)
                                if i < group.count - 1 { RowDivider().padding(.leading, 96) }
                            }
                        }
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line))
                    }
                }
            }
        }
    }

    private var grouped: [(String, [Dictation])] {
        let cal = Calendar.current
        let groups = Dictionary(grouping: items.prefix(300)) { cal.startOfDay(for: $0.createdAt) }
        return groups.keys.sorted(by: >).map { day in
            let title = cal.isDateInToday(day) ? "Today" : (cal.isDateInYesterday(day) ? "Yesterday" : day.formatted(.dateTime.month(.wide).day().year()))
            return (title, groups[day]!)
        }
    }
}

private struct HistoryRow: View {
    let item: Dictation
    @Environment(\.modelContext) private var context
    @State private var hovering = false
    @State private var copied = false
    @State private var showRaw = false

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Text(item.createdAt.formatted(date: .omitted, time: .shortened))
                .font(Typo.caption).foregroundStyle(Theme.ink3).monospacedDigit()
                .frame(width: 80, alignment: .leading)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 5) {
                Text(showRaw ? item.rawText : item.text)
                    .font(Typo.body).foregroundStyle(Theme.ink)
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                HStack(spacing: 6) {
                    if item.kind == Dictation.Kind.command.rawValue { Badge(text: "Command") }
                    if item.kind == Dictation.Kind.note.rawValue { Badge(text: "Note", fill: Theme.surfaceMuted, ink: Theme.ink2) }
                    if let app = item.appName { Text(app).font(.system(size: 11)).foregroundStyle(Theme.ink3) }
                    if showRaw { Text("· original transcript").font(.system(size: 11)).foregroundStyle(Theme.irisInk) }
                }
            }
            Spacer(minLength: 12)
            HStack(spacing: 2) {
                IconButton(symbol: copied ? "checkmark" : "doc.on.doc", help: "Copy", size: 26) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(item.text, forType: .string)
                    withAnimation(Motion.pick(Motion.pop)) { copied = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { withAnimation { copied = false } }
                }
                if item.rawText != item.text {
                    IconButton(symbol: "waveform", help: showRaw ? "Show cleaned up" : "Show what you said", size: 26) {
                        withAnimation(Motion.pick(Motion.fade)) { showRaw.toggle() }
                    }
                }
                IconButton(symbol: "trash", help: "Delete", size: 26) {
                    withAnimation(Motion.pick(Motion.glide)) { context.delete(item); try? context.save() }
                }
            }
            .opacity(hovering ? 1 : 0)
            .offset(x: hovering ? 0 : 6)
        }
        .padding(.horizontal, 16).padding(.vertical, 13)
        .background(hovering ? Theme.surfaceMuted.opacity(0.55) : .clear)
        .onHover { hovering = $0 }
        .animation(Motion.pick(Motion.pop), value: hovering)
    }
}
