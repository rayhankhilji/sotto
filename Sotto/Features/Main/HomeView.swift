import AVFoundation
import SwiftUI
import SwiftData

struct HomeView: View {
    @Environment(AppState.self) private var app
    @Query(sort: \Dictation.createdAt, order: .reverse) private var history: [Dictation]
    @State private var search = ""

    var body: some View {
        Page(spacing: 32) {
            HStack(alignment: .center) {
                HoldHeadline(keys: app.prefs.talkKeys).appears(0)
                Spacer()
                IconButton(symbol: "play.fill", help: "See how it works", size: 38, filled: true) { app.showDemo = true }
                    .appears(0)
            }

            StatsCard(history: history).appears(1)

            if !app.permissions.accessibility {
                AttentionBanner(text: "Sotto can't hear your shortcut yet. Allow Accessibility to dictate in other apps.",
                                action: "Allow") { app.permissions.requestAccessibility() }
                    .transition(.opacity.combined(with: .offset(y: -6)))
            }

            if !app.dictation.learnedWords.isEmpty {
                LearnedBanner(words: app.dictation.learnedWords) { app.dictation.clearLearned() }
                    .transition(.opacity.combined(with: .offset(y: -6)))
            }

            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 10) {
                    Text("History").font(Typo.brand(19, 620)).foregroundStyle(Theme.ink)
                    Spacer()
                    SearchField(text: $search, placeholder: "Search \(history.count) \(history.count == 1 ? "transcript" : "transcripts")", width: 280)
                }
                HistoryList(items: filtered, searching: !search.isEmpty)
            }
            .appears(2)
        }
        .animation(Motion.pick(Motion.glide), value: app.dictation.learnedWords)
        .animation(Motion.pick(Motion.glide), value: app.permissions.accessibility)
    }

    private var filtered: [Dictation] {
        guard !search.isEmpty else { return history }
        return history.filter { $0.text.localizedCaseInsensitiveContains(search) }
    }
}

// MARK: Headline

/// "Hold fn to dictate in [Slack]" where the app (real icon + name) gently rotates.
private struct HoldHeadline: View {
    let keys: [String]
    @State private var index = 0
    private let apps = KnownApp.pick([.slack, .mail, .notes, .chatgpt, .claude, .cursor, .messages, .notion], count: 5)
    private let timer = Timer.publish(every: 2.6, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 10) {
            Text("Hold")
            KeysView(keys: keys, large: true, accent: true)
            Text("to dictate in")
            ZStack(alignment: .leading) {
                let app = apps[index % apps.count]
                HStack(spacing: 8) {
                    AppIconView(app: app, size: 30)
                    Text(app.name)
                }
                .id(app)
                .transition(.asymmetric(insertion: .offset(y: 14).combined(with: .opacity).combined(with: .softBlur),
                                        removal: .offset(y: -14).combined(with: .opacity).combined(with: .softBlur)))
            }
            .frame(minWidth: 150, alignment: .leading)
            .clipped()
        }
        .font(Typo.brand(28, 620))
        .tracking(-0.4)
        .foregroundStyle(Theme.ink)
        .onReceive(timer) { _ in
            guard !Motion.reduced else { return }
            withAnimation(Motion.pick(Motion.morph)) { index += 1 }
        }
    }
}

// MARK: Stats

private struct StatsCard: View {
    let history: [Dictation]

    var body: some View {
        let words = history.reduce(0) { $0 + $1.wordCount }
        let seconds = history.reduce(0.0) { $0 + $1.durationSeconds }
        let wpm = seconds > 5 ? Int(Double(words) / (seconds / 60)) : 0
        let saved = timeSaved(words: words, speakingSeconds: seconds)
        HStack(spacing: 12) {
            Stat(symbol: "text.word.spacing", label: "Words dictated", value: words.formatted(), unit: "words", tint: Brand.sunWash)
            Stat(symbol: "clock", label: "Time saved", value: saved.0, unit: saved.1, tint: Brand.leafWash)
            Stat(symbol: "flame", label: "Day streak", value: "\(streak)", unit: streak == 1 ? "day" : "days", tint: Brand.blossomWash)
            Stat(symbol: "gauge.with.needle", label: "Average speed", value: wpm > 0 ? "\(wpm)" : "–", unit: "wpm", tint: Brand.hazeWash)
        }
    }

    /// Typing at ~40 wpm vs. how long you actually spoke.
    private func timeSaved(words: Int, speakingSeconds: Double) -> (String, String) {
        let minutes = max(0, Double(words) / 40 - speakingSeconds / 60)
        if minutes < 60 { return ("\(Int(minutes))", "min") }
        return (String(format: "%.1f", minutes / 60), "hrs")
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
    let symbol: String
    let label: String
    let value: String
    let unit: String
    let tint: Color
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 11.5, weight: .semibold))
                Text(label).font(.system(size: 12.5, weight: .medium))
            }
            .foregroundStyle(Theme.ink2)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(value).font(Typo.number(30)).tracking(-0.6).foregroundStyle(Theme.ink)
                    .contentTransition(.numericText())
                    .lineLimit(1).minimumScaleFactor(0.7)
                Text(unit).font(Typo.brand(14, 480)).foregroundStyle(Theme.ink2)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.black.opacity(0.04)))
        .offset(y: hovering ? -2 : 0)
        .onHover { hovering = $0 }
        .animation(Motion.pick(Motion.pop), value: hovering)
    }
}

// MARK: Banners

private struct AttentionBanner: View {
    let text: String
    let action: String
    let perform: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "hand.raised.fill").font(.system(size: 13)).foregroundStyle(Color(hex: 0xE59A1A))
            Text(text).font(Typo.body).foregroundStyle(Theme.ink)
            Spacer()
            Button(action, action: perform).buttonStyle(.sotto(.dark, size: .small))
        }
        .padding(.leading, 16).padding(.trailing, 10).padding(.vertical, 10)
        .background(Color(hex: 0xFFF8EA), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color(hex: 0xF5E2B8)))
    }
}

private struct LearnedBanner: View {
    let words: [String]
    let dismiss: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "sparkles").foregroundStyle(Theme.ink)
            Text("Sotto learned **\(words.joined(separator: ", "))** from your edits. It's in your dictionary now.")
                .font(Typo.body).foregroundStyle(Theme.ink)
            Spacer()
            IconButton(symbol: "xmark", help: "Dismiss", action: dismiss)
        }
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 10)
        .background(Brand.sunWash, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: History

private struct HistoryList: View {
    @Environment(AppState.self) private var app
    let items: [Dictation]
    var searching = false

    var body: some View {
        if items.isEmpty {
            if searching {
                EmptyStateView(symbol: "magnifyingglass", title: "No matches", message: "Try a different word.")
            } else {
                EmptyStateView(title: "Your words will live here",
                               message: "Hold \(app.prefs.talkKeyName) in any app and start talking. Everything you dictate stays on this Mac.") {
                    EmptyHistoryArt(keys: app.prefs.talkKeys)
                }
            }
        } else {
            LazyVStack(alignment: .leading, spacing: 24) {
                ForEach(grouped, id: \.0) { title, group in
                    VStack(alignment: .leading, spacing: 10) {
                        SectionLabel(text: title)
                        VStack(spacing: 0) {
                            ForEach(Array(group.enumerated()), id: \.element.id) { i, item in
                                HistoryRow(item: item)
                                if i < group.count - 1 { RowDivider().padding(.horizontal, 22) }
                            }
                        }
                        .padding(.vertical, 6)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.line))
                        .shadow(color: .black.opacity(0.03), radius: 8, y: 2)
                    }
                }
            }
        }
    }

    private var grouped: [(String, [Dictation])] {
        let cal = Calendar.current
        let groups = Dictionary(grouping: items.prefix(300)) { cal.startOfDay(for: $0.createdAt) }
        return groups.keys.sorted(by: >).map { day in
            let title = cal.isDateInToday(day) ? "Today" : (cal.isDateInYesterday(day) ? "Yesterday" : day.formatted(.dateTime.weekday(.wide).month(.wide).day()))
            return (title, groups[day]!)
        }
    }
}

/// Empty history: a mini composer with the pill under it, words mid-arrival.
private struct EmptyHistoryArt: View {
    let keys: [String]
    var body: some View {
        ZStack(alignment: .bottom) {
            ArtBackdrop(plate: .butter)
            VStack(spacing: 14) {
                HStack(alignment: .top, spacing: 8) {
                    AppIconView(app: KnownApp.pick([.slack, .messages], count: 1).first ?? .messages, size: 20)
                    Text("Running ten minutes late, start without me!")
                        .font(.system(size: 12.5)).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 2)
                        .background(Brand.sun.opacity(0.6), in: RoundedRectangle(cornerRadius: 3))
                    Spacer(minLength: 0)
                }
                .padding(12)
                .frame(width: 270)
                .background(.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .shadow(color: .black.opacity(0.1), radius: 12, y: 5)
                SottoBarView(model: BarModel(phase: .listening(mode: .dictate, handsFree: false), level: 0.5, talkKeys: keys))
                    .frame(height: 50)
            }
            .padding(.bottom, 8)
        }
        .frame(width: 340, height: 170)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.black.opacity(0.05)))
    }
}

private struct HistoryRow: View {
    let item: Dictation
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var context
    @State private var hovering = false
    @State private var copied = false
    @State private var showRaw = false

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Text(item.createdAt.formatted(date: .omitted, time: .shortened).lowercased())
                .font(.system(size: 13)).foregroundStyle(Theme.ink3).monospacedDigit()
                .frame(width: 92, alignment: .leading)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 6) {
                if item.failed {
                    failedBody
                } else {
                    Text(showRaw ? item.rawText : item.text)
                        .font(.system(size: 14.5)).foregroundStyle(Theme.ink)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.opacity)
                }
                if hasMeta {
                    HStack(spacing: 6) {
                        if item.kind == Dictation.Kind.command.rawValue { Badge(text: "Command") }
                        if item.kind == Dictation.Kind.note.rawValue { Badge(text: "Note", fill: Theme.surfaceMuted, ink: Theme.ink2) }
                        if let app = item.appName {
                            if let id = item.appBundleID { BundleIconView(bundleID: id, size: 15) }
                            Text(app).font(.system(size: 11.5)).foregroundStyle(Theme.ink3)
                        }
                        if showRaw { Text("· what you said").font(.system(size: 11.5)).foregroundStyle(Theme.ink) }
                        if item.latencyMs > 0 {
                            Text("· \(String(format: "%.1f", Double(item.latencyMs) / 1000))s")
                                .font(.system(size: 11.5)).monospacedDigit().foregroundStyle(Theme.ink3)
                                .help("Time from when you stopped talking to the text appearing")
                        }
                    }
                }
            }
            Spacer(minLength: 16)
            HStack(spacing: 2) {
                if item.audioURL != nil {
                    IconButton(symbol: ClipPlayer.shared.playing == item.id ? "stop.fill" : "play.fill",
                               help: ClipPlayer.shared.playing == item.id ? "Stop" : "Play recording", size: 28) {
                        ClipPlayer.shared.toggle(item)
                    }
                }
                if !item.failed {
                IconButton(symbol: copied ? "checkmark" : "doc.on.doc", help: "Copy", size: 28) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(item.text, forType: .string)
                    withAnimation(Motion.pick(Motion.pop)) { copied = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { withAnimation { copied = false } }
                }
                if item.rawText != item.text {
                    IconButton(symbol: "text.quote", help: showRaw ? "Show cleaned up" : "Show what you said", size: 28) {
                        withAnimation(Motion.pick(Motion.fade)) { showRaw.toggle() }
                    }
                }
                }
                IconButton(symbol: "trash", help: "Delete", size: 28) {
                    if ClipPlayer.shared.playing == item.id { ClipPlayer.shared.stop() }
                    Recordings.delete(item.audioFile)
                    withAnimation(Motion.pick(Motion.glide)) { context.delete(item); try? context.save() }
                }
            }
            .opacity(hovering || ClipPlayer.shared.playing == item.id ? 1 : 0)
            .offset(x: hovering ? 0 : 6)
            .padding(.top, -4)
        }
        .padding(.horizontal, 22).padding(.vertical, 15)
        .background(hovering ? Theme.surfaceMuted.opacity(0.5) : .clear)
        .onHover { hovering = $0 }
        .animation(Motion.pick(Motion.pop), value: hovering)
    }

    private var hasMeta: Bool {
        item.kind != Dictation.Kind.dictation.rawValue || item.appName != nil || showRaw || item.latencyMs > 0
    }

    /// A dictation that didn't make it: what went wrong, and a way to get it back.
    private var failedBody: some View {
        let busy = app.dictation.retrying.contains(item.id)
        return HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(Theme.danger)
            VStack(alignment: .leading, spacing: 2) {
                Text("Couldn't transcribe").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.ink)
                Text(item.errorMessage ?? "Something went wrong").font(.system(size: 12)).foregroundStyle(Theme.ink2)
            }
            if item.audioURL != nil {
                Button {
                    app.dictation.retry(item)
                } label: {
                    HStack(spacing: 6) {
                        if busy { ProgressView().controlSize(.mini) } else { Image(systemName: "arrow.clockwise") }
                        Text(busy ? "Retrying" : "Retry")
                    }
                }
                .buttonStyle(.sotto(.soft, size: .small))
                .disabled(busy)
                .padding(.leading, 6)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(Theme.dangerWash.opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Plays back a saved dictation recording.
@MainActor @Observable
final class ClipPlayer: NSObject, AVAudioPlayerDelegate {
    static let shared = ClipPlayer()
    private(set) var playing: UUID?
    @ObservationIgnored private var player: AVAudioPlayer?

    func toggle(_ item: Dictation) {
        if playing == item.id { stop(); return }
        guard let url = item.audioURL, let p = try? AVAudioPlayer(contentsOf: url) else { return }
        stop()
        p.delegate = self
        p.play()
        player = p
        playing = item.id
    }

    func stop() {
        player?.stop()
        player = nil
        playing = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.stop() }
    }
}
