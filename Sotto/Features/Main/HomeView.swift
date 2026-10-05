import SwiftUI
import SwiftData

struct HomeView: View {
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var context
    @Query(sort: \Dictation.createdAt, order: .reverse) private var history: [Dictation]
    @State private var visible = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                PageHeader(title: greeting, subtitle: "Hold \(app.prefs.hotkey.title) in any app and speak.") {
                    HStack(spacing: 4) {
                        ForEach(app.prefs.hotkey.keycaps, id: \.self) { Keycap(text: $0) }
                    }
                }
                .entrance(0, visible: visible)

                StatsRow(history: history).entrance(1, visible: visible)

                if !app.dictation.learnedWords.isEmpty {
                    LearnedBanner(words: app.dictation.learnedWords) { app.dictation.clearLearned() }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if !app.prefs.dismissedTips.contains("home-hero") {
                    TipBanner { app.prefs.dismissedTips.insert("home-hero") }
                        .entrance(2, visible: visible)
                }

                HistoryList(items: history)
                    .entrance(3, visible: visible)
            }
            .padding(.horizontal, 36).padding(.top, 34).padding(.bottom, 40)
            .frame(maxWidth: 860)
            .frame(maxWidth: .infinity)
        }
        .modifier(AppearFlag(visible: $visible))
    }

    private var greeting: String {
        let name = app.prefs.firstName
        return name.isEmpty ? "Welcome back" : "Welcome back, \(name)"
    }
}

// MARK: Stats

private struct StatsRow: View {
    let history: [Dictation]

    var body: some View {
        let words = history.reduce(0) { $0 + $1.wordCount }
        let seconds = history.reduce(0.0) { $0 + $1.durationSeconds }
        let wpm = seconds > 5 ? Int(Double(words) / (seconds / 60)) : 0
        HStack(spacing: 12) {
            StatCard(value: words.formatted(), unit: words == 1 ? "word" : "words", caption: "dictated so far", accent: Brand.lilac)
            StatCard(value: wpm > 0 ? "\(wpm)" : "–", unit: "wpm",
                     caption: wpm > 0 ? "faster than \(fasterThan(wpm))% of typers" : "your speaking speed", accent: Brand.lavender)
            StatCard(value: "\(streak())", unit: streak() == 1 ? "day" : "days", caption: "streak", accent: Color(hex: 0xFFE3DC))
        }
    }

    /// Typing speed percentiles (avg ~40 wpm, sd ~15).
    private func fasterThan(_ wpm: Int) -> Int {
        let z = (Double(wpm) - 40) / 15
        let p = 0.5 * (1 + erf(z / 2.squareRoot()))
        return min(99, max(1, Int(p * 100)))
    }

    private func streak() -> Int {
        let cal = Calendar.current
        let days = Set(history.map { cal.startOfDay(for: $0.createdAt) })
        var day = cal.startOfDay(for: Date())
        if !days.contains(day) { day = cal.date(byAdding: .day, value: -1, to: day)! }
        var count = 0
        while days.contains(day) {
            count += 1
            day = cal.date(byAdding: .day, value: -1, to: day)!
        }
        return count
    }
}

private struct StatCard: View {
    let value: String
    let unit: String
    let caption: String
    let accent: Color
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(value).font(Typo.serif(44)).contentTransition(.numericText())
                Text(unit).font(.system(size: 15, weight: .semibold, design: .rounded))
            }
            .foregroundStyle(Brand.forest)
            Text(caption).font(Typo.caption).foregroundStyle(Brand.forest.opacity(0.65))
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(accent, in: RoundedRectangle(cornerRadius: Theme.radiusL, style: .continuous))
        .scaleEffect(hovering ? 1.015 : 1)
        .onHover { h in withAnimation(Motion.pick(Motion.snappy)) { hovering = h } }
    }
}

// MARK: Tip

private struct TipBanner: View {
    @Environment(AppState.self) private var app
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
                Text("A new way to work.")
                    .font(Typo.serif(34, italic: true)).foregroundStyle(Brand.cream)
                Text("Select any text, hold \(app.prefs.hotkey.commandKeycaps.joined(separator: " ")) and say what to change: “make this friendlier”, “turn this into bullet points”, “translate to Spanish”.")
                    .font(Typo.body).foregroundStyle(Brand.cream.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            ListeningPreview()
        }
        .padding(24)
        .background(Brand.forest, in: RoundedRectangle(cornerRadius: Theme.radiusXL, style: .continuous))
        .overlay(alignment: .topTrailing) {
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Brand.cream.opacity(0.6)).frame(width: 24, height: 24)
            }
            .buttonStyle(.plain).padding(10)
        }
    }
}

/// Static replica of the board's "Listening… esc" pill with an animated waveform.
private struct ListeningPreview: View {
    @State private var levels: [Float] = Array(repeating: 0.2, count: 20)
    let timer = Timer.publish(every: 0.12, on: .main, in: .common).autoconnect()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 10) {
            SottoMark(size: 24, animated: true, level: 0.4)
            Text("Listening…").font(.system(size: 13, weight: .medium)).foregroundStyle(Brand.forest)
            Waveform(levels: levels, barCount: 14, color: Brand.forest.opacity(0.6)).frame(width: 60, height: 18)
            Keycap(text: "esc")
                .environment(\.colorScheme, .light)
        }
        .padding(.horizontal, 14).frame(height: 44)
        .background(Brand.cream, in: Capsule())
        .shadow(color: Brand.lavender.opacity(0.5), radius: 18)
        .onReceive(timer) { _ in
            guard !reduceMotion else { return }
            levels.removeFirst()
            levels.append(Float.random(in: 0.25...1))
        }
    }
}

// MARK: History

private struct HistoryList: View {
    let items: [Dictation]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if items.isEmpty {
                Card {
                    HStack(spacing: 20) {
                        SceneArt(kind: .keycap(["fn"])).frame(width: 170, height: 140)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Nothing here yet").font(Typo.title(18)).foregroundStyle(Theme.ink)
                            Text("Your dictations show up here so you can copy or reuse them. They never leave this Mac.")
                                .font(Typo.body).foregroundStyle(Theme.inkMuted)
                        }
                    }
                }
            } else {
                ForEach(grouped, id: \.0) { title, group in
                    VStack(alignment: .leading, spacing: 8) {
                        SectionLabel(text: title, trailing: "\(group.reduce(0) { $0 + $1.wordCount }) words")
                        VStack(spacing: 0) {
                            ForEach(Array(group.enumerated()), id: \.element.id) { i, item in
                                HistoryRow(item: item)
                                if i < group.count - 1 { Divider().overlay(Theme.hairline).padding(.horizontal, 16) }
                            }
                        }
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radiusL, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Theme.radiusL, style: .continuous).strokeBorder(Theme.hairline.opacity(0.7)))
                    }
                }
            }
        }
    }

    private var grouped: [(String, [Dictation])] {
        let cal = Calendar.current
        let groups = Dictionary(grouping: items.prefix(300)) { cal.startOfDay(for: $0.createdAt) }
        return groups.keys.sorted(by: >).map { day in
            let title: String
            if cal.isDateInToday(day) { title = "Today" }
            else if cal.isDateInYesterday(day) { title = "Yesterday" }
            else { title = day.formatted(.dateTime.weekday(.wide).month().day()) }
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
        HStack(alignment: .top, spacing: 16) {
            Text(item.createdAt.formatted(date: .omitted, time: .shortened))
                .font(Typo.caption).foregroundStyle(Theme.inkFaint).monospacedDigit()
                .frame(width: 64, alignment: .leading)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 6) {
                Text(showRaw ? item.rawText : item.text)
                    .font(Typo.body).foregroundStyle(Theme.ink)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    if item.kind == Dictation.Kind.command.rawValue { Badge(text: "Command") }
                    if let app = item.appName { Text(app).font(.system(size: 11)).foregroundStyle(Theme.inkFaint) }
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                IconButton(symbol: copied ? "checkmark" : "doc.on.doc", help: "Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(item.text, forType: .string)
                    withAnimation { copied = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
                }
                if item.rawText != item.text {
                    IconButton(symbol: showRaw ? "text.badge.checkmark" : "waveform", help: showRaw ? "Show cleaned up" : "Show original transcript") {
                        withAnimation(Motion.fade) { showRaw.toggle() }
                    }
                }
                IconButton(symbol: "trash", help: "Delete") {
                    withAnimation(Motion.pick(Motion.snappy)) { context.delete(item); try? context.save() }
                }
            }
            .opacity(hovering ? 1 : 0)
        }
        .padding(.horizontal, 16).padding(.vertical, 13)
        .background(hovering ? Theme.surfaceSunk.opacity(0.5) : .clear)
        .onHover { hovering = $0 }
        .animation(Motion.fade, value: hovering)
    }
}

/// "Sotto learned …" toast after auto-learning corrections.
private struct LearnedBanner: View {
    let words: [String]
    let dismiss: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "brain.head.profile").foregroundStyle(Theme.highlightInk)
            Text("Sotto learned **\(words.joined(separator: ", "))** from your edits and added it to your dictionary.")
                .font(Typo.body).foregroundStyle(Theme.ink)
            Spacer()
            IconButton(symbol: "xmark", help: "Dismiss", action: dismiss)
        }
        .padding(14)
        .background(Theme.highlight, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
