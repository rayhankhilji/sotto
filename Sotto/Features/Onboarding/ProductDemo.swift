import SwiftUI

/// Plays a scripted performance of the real Sotto pill over a mock Mac desktop: the user "holds fn",
/// the pill listens and works, and the words land in a real-looking app. Used in onboarding and Home.
@MainActor @Observable
final class DemoDriver {
    enum Script: Equatable {
        case dictate(heard: String, written: String)
        case handsFree(written: String)
        case command(before: String, after: String)
        case hoverTools
    }

    var bar = BarModel(talkKeys: ["fn"])
    var composer = ""
    /// Messages "sent" from the chat composer during the demo.
    var sent: [String] = []
    var selected = false
    /// Briefly true right after text lands, to flash the inserted range.
    var justInserted = false
    var keyDown = false
    var tapCount = 0
    var script: Script
    private var task: Task<Void, Never>?

    init(_ script: Script) { self.script = script }

    func start() {
        task?.cancel()
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.perform(self.script)
                try? await Task.sleep(for: .seconds(1.2))
            }
        }
    }

    func stop() { task?.cancel(); task = nil }

    func setKeys(talk: [String], command: [String]) {
        bar.talkKeys = talk
        bar.commandKeys = command
    }

    private func set(_ animation: Animation = Motion.liquid, _ change: () -> Void) {
        withAnimation(Motion.pick(animation)) { change() }
    }

    private func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }

    /// Fake voice: syllable bursts with natural pauses between phrases.
    private func talk(for seconds: Double) async {
        let start = Date()
        while Date().timeIntervalSince(start) < seconds, !Task.isCancelled {
            let t = Date().timeIntervalSince(start)
            let phrase = max(0, sin(t * 1.9 + 0.4))                       // phrases with gaps
            let syllable = abs(sin(t * 8.3)) * 0.65 + abs(sin(t * 3.7)) * 0.35
            bar.level = CGFloat(min(1, (0.08 + syllable * 0.85) * (0.35 + 0.65 * phrase)))
            try? await Task.sleep(for: .milliseconds(30))
        }
        bar.level = 0
    }

    /// Sotto pastes in one go; the inserted text glows for a moment.
    private func insert(_ text: String) async {
        set(Motion.glide) { composer = text; justInserted = true }
        await wait(0.9)
        set(.easeOut(duration: 0.6)) { justInserted = false }
    }

    private func reset() {
        set(Motion.fade) {
            composer = ""; selected = false; justInserted = false; sent = []
            bar.phase = .idle; bar.hovering = false; bar.hoveredTool = nil; tapCount = 0
        }
    }

    private func perform(_ script: Script) async {
        reset()
        await wait(1.0)
        switch script {
        case .dictate(_, let written):
            set { keyDown = true; bar.phase = .listening(mode: .dictate, handsFree: false) }
            await talk(for: 2.6)
            set { keyDown = false; bar.phase = .processing(mode: .dictate) }
            await wait(0.7)
            set { bar.phase = .done(words: written.split(separator: " ").count) }
            await insert(written)
            set(Motion.settle) { bar.phase = .idle }
            await wait(0.9)
            set(Motion.morph) { sent.append(composer); composer = "" }
            await wait(2.6)

        case .handsFree(let written):
            for i in 1...2 {
                set(Motion.pop) { keyDown = true; tapCount = i }
                await wait(0.11)
                set(Motion.pop) { keyDown = false }
                await wait(0.13)
            }
            set { bar.phase = .listening(mode: .dictate, handsFree: true) }
            await talk(for: 3.2)
            set(Motion.pop) { tapCount = 0 }
            set { bar.phase = .processing(mode: .dictate) }
            await wait(0.7)
            set { bar.phase = .done(words: written.split(separator: " ").count) }
            await insert(written)
            set(Motion.settle) { bar.phase = .idle }
            await wait(2.6)

        case .command(let before, let after):
            composer = before
            await wait(0.6)
            set(Motion.fade) { selected = true }
            await wait(0.7)
            set { keyDown = true; bar.phase = .listening(mode: .command, handsFree: false) }
            await talk(for: 1.9)
            set { keyDown = false; bar.phase = .processing(mode: .command) }
            await wait(0.9)
            set { bar.phase = .done(words: 0) }
            set(Motion.fade) { selected = false }
            await insert(after)
            set(Motion.settle) { bar.phase = .idle }
            await wait(2.6)

        case .hoverTools:
            set { bar.hovering = true }
            await wait(1.1)
            for tool in [BarModel.Tool.dictate, .command, .note] {
                set(Motion.morph) { bar.hoveredTool = tool }
                await wait(1.0)
            }
            set(Motion.settle) { bar.hovering = false; bar.hoveredTool = nil }
            await wait(1.6)
        }
    }
}

// MARK: - Desktop

/// Which mock app the demo shows.
enum DemoApp { case chat, mail, notes }

/// A believable little Mac: painted wallpaper, a glassy menu bar, a real-looking app window, a cursor,
/// the dock with the user's own apps, and the Sotto pill exactly where it lives (just above the dock).
struct ProductDemo: View {
    let driver: DemoDriver
    var app: DemoApp = .chat
    var plate: ArtPlate = .hills
    var showKey = false
    var showDock = true
    var userName = "Alex"

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let winW = min(w - 52, 540), winH = min(h * 0.58, 390)
            ZStack(alignment: .top) {
                ArtBackdrop(plate: plate, drift: true)
                MenuBarStrip(appName: appName)
                window
                    .frame(width: winW, height: winH)
                    .padding(.top, 50)
                    .overlay(alignment: .topLeading) {
                        DemoCursor().offset(x: (w - winW) / 2 + winW * 0.72, y: 50 + winH * 0.8)
                    }
                    .frame(maxWidth: .infinity)
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
                    .id(app)
                if showKey {
                    KeyPress(keys: driver.bar.talkKeys, down: driver.keyDown, taps: driver.tapCount)
                        .position(x: w / 2, y: 50 + winH + (h - 50 - winH - (showDock ? 70 : 0) - 64) / 2)
                }
                VStack(spacing: 0) {
                    Spacer()
                    SottoBarView(model: driver.bar)
                        .frame(height: 150)
                        .allowsHitTesting(false)
                    if showDock { Dock(active: activeApp).padding(.bottom, 6) }
                }
            }
            .frame(width: w, height: h)
        }
        .onAppear { driver.start() }
        .onDisappear { driver.stop() }
        .animation(Motion.pick(Motion.glide), value: app)
    }

    private var appName: String {
        switch app {
        case .chat: "Messages"
        case .mail: "Mail"
        case .notes: "Notes"
        }
    }
    private var activeApp: KnownApp {
        switch app {
        case .chat: .messages
        case .mail: .mail
        case .notes: .notes
        }
    }

    @ViewBuilder private var window: some View {
        switch app {
        case .chat: MessagesWindow(driver: driver)
        case .mail: MailWindow(driver: driver, userName: userName)
        case .notes: NotesWindow(driver: driver)
        }
    }
}

// MARK: Menu bar, dock, cursor

private struct MenuBarStrip: View {
    let appName: String
    var body: some View {
        HStack(spacing: 15) {
            Image(systemName: "apple.logo").font(.system(size: 12.5))
            Text(appName).font(.system(size: 12.5, weight: .bold))
            ForEach(["File", "Edit", "View", "Window", "Help"], id: \.self) { Text($0).font(.system(size: 12.5)) }
            Spacer()
            SottoMark(size: 15, tile: false, tint: Color(hex: 0x1D1D1F))
            Image(systemName: "battery.75percent").font(.system(size: 13))
            Image(systemName: "wifi").font(.system(size: 11.5, weight: .semibold))
            Image(systemName: "switch.2").font(.system(size: 11.5, weight: .semibold))
            Text("Tue 9:41").font(.system(size: 12.5, weight: .medium)).monospacedDigit()
        }
        .foregroundStyle(Color(hex: 0x1D1D1F))
        .padding(.horizontal, 14)
        .frame(height: 26)
        .background(.white.opacity(0.32))
        .background(.ultraThinMaterial)
        .environment(\.colorScheme, .light)
    }
}

private struct Dock: View {
    let active: KnownApp
    var body: some View {
        let others = KnownApp.pick([.messages, .mail, .notes, .safari, .chatgpt, .claude, .cursor, .whatsapp], count: 8).filter { $0 != active }
        let apps = Array(([active] + others).prefix(7))
        HStack(alignment: .bottom, spacing: 7) {
            ForEach(apps) { app in
                VStack(spacing: 3) {
                    AppIconView(app: app, size: app == active ? 44 : 38)
                    Circle().fill(Color(hex: 0x1D1D1F).opacity(app == active ? 0.7 : 0)).frame(width: 3.5, height: 3.5)
                }
            }
        }
        .padding(.horizontal, 9).padding(.top, 6).padding(.bottom, 3)
        .background(.white.opacity(0.28), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.55), lineWidth: 0.7))
        .shadow(color: .black.opacity(0.14), radius: 16, y: 6)
        .environment(\.colorScheme, .light)
    }
}

/// The macOS arrow cursor.
private struct DemoCursor: View {
    var body: some View {
        Image(systemName: "cursorarrow")
            .font(.system(size: 17, weight: .regular))
            .foregroundStyle(.black)
            .background(Image(systemName: "cursorarrow").font(.system(size: 19, weight: .black)).foregroundStyle(.white).offset(x: -0.5, y: -0.5))
            .shadow(color: .black.opacity(0.3), radius: 1.5, y: 1)
            .allowsHitTesting(false)
    }
}

// MARK: Window chrome

/// A macOS window: hairline frame, layered shadow, traffic lights.
private struct MacWindow<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .background(.white)
            .overlay(alignment: .topLeading) { TrafficLights().padding(.leading, 14).padding(.top, 14) }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.black.opacity(0.16), lineWidth: 0.6))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.6), lineWidth: 0.6).padding(0.6))
            .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
            .shadow(color: Color(hex: 0x2B3A1A).opacity(0.32), radius: 36, y: 20)
    }
}

private struct TrafficLights: View {
    var body: some View {
        HStack(spacing: 8) {
            ForEach([0xFF5F57, 0xFEBC2E, 0x28C840], id: \.self) { c in
                Circle().fill(Color(hex: UInt32(c)))
                    .overlay(Circle().strokeBorder(.black.opacity(0.12), lineWidth: 0.5))
                    .frame(width: 12, height: 12)
            }
        }
    }
}

/// Text with a blinking caret, macOS selection highlight and a soft "just inserted" glow.
private struct LiveText: View {
    let text: String
    let placeholder: String
    var selected = false
    var glow = false
    var size: CGFloat = 12.5
    var color = Color(hex: 0x1D1D1F)

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            if text.isEmpty {
                Caret(height: size + 3)
                Text(placeholder).foregroundStyle(Color(hex: 0xA0A0A6))
            } else {
                Text(text)
                    .foregroundStyle(color)
                    .padding(.horizontal, selected || glow ? 1 : 0)
                    .background(
                        RoundedRectangle(cornerRadius: 3).fill(selected ? Color(hex: 0xB3D7FF) : Brand.sun.opacity(glow ? 0.55 : 0))
                    )
                    .fixedSize(horizontal: false, vertical: true)
                if !selected { Caret(height: size + 3) }
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: size))
        .lineSpacing(2)
    }
}

private struct Caret: View {
    var height: CGFloat = 15
    @State private var on = true
    var body: some View {
        Rectangle().fill(Color(hex: 0x1D1D1F)).frame(width: 1.4, height: height)
            .opacity(on ? 1 : 0)
            .padding(.horizontal, 1)
            .alignmentGuide(.firstTextBaseline) { d in d[.bottom] - 3 }
            .onAppear { withAnimation(.easeInOut(duration: 0.5).repeatForever()) { on = false } }
    }
}

/// Soft gradient avatar with initials (contacts in the mock apps).
private struct Avatar: View {
    let name: String
    var size: CGFloat = 26
    var body: some View {
        let palette: [(UInt32, UInt32)] = [(0xFFB199, 0xFF7A8A), (0x9CC3FF, 0x5C8DF6), (0xA7E3C5, 0x48B694), (0xF9D68A, 0xF29E4C), (0xF7B8CF, 0xE6799F)]
        let p = palette[name.unicodeScalars.reduce(0) { $0 + Int($1.value) } % palette.count]
        Circle()
            .fill(LinearGradient(colors: [Color(hex: p.0), Color(hex: p.1)], startPoint: .top, endPoint: .bottom))
            .overlay(Text(name.split(separator: " ").compactMap(\.first).prefix(2).map(String.init).joined())
                .font(.system(size: size * 0.38, weight: .semibold)).foregroundStyle(.white))
            .frame(width: size, height: size)
    }
}

// MARK: Messages

private struct MessagesWindow: View {
    let driver: DemoDriver

    private let chats: [(String, String, String)] = [
        ("Maya Chen", "Can you send the final copy?", "9:24"),
        ("Theo Park", "See you at 6!", "8:12"),
        ("Mum", "Call me when you're free x", "Mon"),
        ("Design team", "Jo: love the new logo", "Sun"),
    ]

    var body: some View {
        MacWindow {
            HStack(spacing: 0) {
                // Conversation list
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Spacer()
                        Image(systemName: "square.and.pencil").font(.system(size: 12)).foregroundStyle(Color(hex: 0x8E8E93))
                    }
                    .frame(height: 22).padding(.top, 9).padding(.trailing, 4)
                    HStack(spacing: 5) {
                        Image(systemName: "magnifyingglass").font(.system(size: 10))
                        Text("Search").font(.system(size: 11.5))
                        Spacer()
                    }
                    .foregroundStyle(Color(hex: 0x8E8E93))
                    .padding(.horizontal, 8).frame(height: 24)
                    .background(Color.black.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
                    .padding(.bottom, 6)
                    ForEach(Array(chats.enumerated()), id: \.offset) { i, c in
                        HStack(spacing: 8) {
                            Avatar(name: c.0, size: 30)
                            VStack(alignment: .leading, spacing: 1) {
                                HStack {
                                    Text(c.0).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                                    Spacer(minLength: 2)
                                    Text(c.2).font(.system(size: 9.5)).opacity(0.7)
                                }
                                Text(c.1).font(.system(size: 10.5)).opacity(0.75).lineLimit(1)
                            }
                        }
                        .foregroundStyle(i == 0 ? .white : Color(hex: 0x1D1D1F))
                        .padding(.horizontal, 7).padding(.vertical, 7)
                        .background(i == 0 ? Color(hex: 0x0A84FF) : .clear, in: RoundedRectangle(cornerRadius: 9))
                    }
                    Spacer()
                }
                .padding(.horizontal, 8)
                .frame(width: 186)
                .background(Color(hex: 0xF4F4F6))
                Rectangle().fill(Color(hex: 0xE3E3E6)).frame(width: 1)

                // Thread
                VStack(spacing: 0) {
                    VStack(spacing: 2) {
                        Avatar(name: "Maya Chen", size: 24)
                        HStack(spacing: 2) {
                            Text("Maya Chen").font(.system(size: 10.5, weight: .medium))
                            Image(systemName: "chevron.right").font(.system(size: 7, weight: .bold)).opacity(0.5)
                        }
                        .foregroundStyle(Color(hex: 0x1D1D1F))
                    }
                    .padding(.top, 8).padding(.bottom, 6)
                    Rectangle().fill(Color(hex: 0xEDEDF0)).frame(height: 1)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Today 9:24").font(.system(size: 9.5, weight: .medium)).foregroundStyle(Color(hex: 0x8E8E93)).frame(maxWidth: .infinity)
                            .padding(.bottom, 2)
                        bubble("Morning! Is the launch copy ready?", mine: false)
                        bubble("Can you send the final version before standup?", mine: false)
                        ForEach(Array(driver.sent.enumerated()), id: \.offset) { _, t in
                            bubble(t, mine: true)
                                .transition(.asymmetric(insertion: .scale(scale: 0.6, anchor: .bottomTrailing).combined(with: .opacity).combined(with: .offset(y: 18)),
                                                        removal: .opacity))
                            Text("Delivered").font(.system(size: 9.5, weight: .medium)).foregroundStyle(Color(hex: 0x8E8E93))
                                .frame(maxWidth: .infinity, alignment: .trailing)
                                .transition(.opacity)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .frame(maxHeight: .infinity, alignment: .top)
                    // Composer
                    HStack(alignment: .bottom, spacing: 8) {
                        Image(systemName: "plus").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(hex: 0x8E8E93))
                            .frame(width: 24, height: 24).background(Color.black.opacity(0.06), in: Circle())
                        LiveText(text: driver.composer, placeholder: "iMessage", selected: driver.selected, glow: driver.justInserted, size: 12)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .frame(minHeight: 26)
                            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Color(hex: 0xD1D1D6)))
                    }
                    .padding(10)
                }
                .background(.white)
            }
        }
    }

    private func bubble(_ text: String, mine: Bool) -> some View {
        HStack {
            if mine { Spacer(minLength: 40) }
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(mine ? .white : Color(hex: 0x1D1D1F))
                .padding(.horizontal, 11).padding(.vertical, 7)
                .background(mine ? Color(hex: 0x0A84FF) : Color(hex: 0xE9E9EB), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                .fixedSize(horizontal: false, vertical: true)
            if !mine { Spacer(minLength: 40) }
        }
    }
}

// MARK: Mail

private struct MailWindow: View {
    let driver: DemoDriver
    let userName: String
    var body: some View {
        MacWindow {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 16) {
                    Spacer().frame(width: 62)
                    Image(systemName: "paperplane.fill").font(.system(size: 13)).foregroundStyle(Color(hex: 0x0A84FF))
                    Spacer()
                    Text("Launch copy").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Color(hex: 0x3A3A3C))
                    Spacer()
                    ForEach(["paperclip", "textformat", "photo", "face.smiling"], id: \.self) {
                        Image(systemName: $0).font(.system(size: 12)).foregroundStyle(Color(hex: 0x6E6E73))
                    }
                }
                .padding(.horizontal, 14).frame(height: 40)
                .background(Color(hex: 0xF6F6F6))
                Rectangle().fill(Color(hex: 0xE5E5E7)).frame(height: 1)
                field("To:") {
                    Text("Maya Chen").font(.system(size: 11.5, weight: .medium)).foregroundStyle(Color(hex: 0x0A60D0))
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Color(hex: 0xE5F0FD), in: Capsule())
                }
                field("Cc:") { EmptyView() }
                field("Subject:") { Text("Launch copy").font(.system(size: 12)).foregroundStyle(Color(hex: 0x1D1D1F)) }
                LiveText(text: driver.composer, placeholder: "", selected: driver.selected, glow: driver.justInserted, size: 13)
                    .padding(.horizontal, 18).padding(.top, 14)
                Text("—\n\(userName)\nSent from my Mac").font(.system(size: 11.5)).foregroundStyle(Color(hex: 0x8E8E93))
                    .padding(.horizontal, 18).padding(.top, 14)
                Spacer(minLength: 0)
            }
        }
    }

    private func field<V: View>(_ label: String, @ViewBuilder _ value: () -> V) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(label).font(.system(size: 12)).foregroundStyle(Color(hex: 0x8E8E93))
                value()
                Spacer()
            }
            .padding(.horizontal, 18).frame(height: 32)
            Rectangle().fill(Color(hex: 0xEDEDEF)).frame(height: 1).padding(.leading, 18)
        }
    }
}

// MARK: Notes

private struct NotesWindow: View {
    let driver: DemoDriver
    var body: some View {
        MacWindow {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    Color.clear.frame(height: 36)
                    Text("iCloud").font(.system(size: 10, weight: .semibold)).foregroundStyle(Color(hex: 0x8E8E93)).padding(.leading, 8)
                    folder("All iCloud", count: 42)
                    folder("Notes", count: 18, selected: true)
                    folder("Ideas", count: 9)
                    folder("Recipes", count: 6)
                    Spacer()
                }
                .padding(.horizontal, 6)
                .frame(width: 118)
                .background(Color(hex: 0xF2F1EE))
                Rectangle().fill(Color(hex: 0xE3E2DF)).frame(width: 1)
                VStack(alignment: .leading, spacing: 2) {
                    Color.clear.frame(height: 36)
                    note("Ideas", "9:41  Podcast…", selected: true)
                    note("Groceries", "Yesterday  Oat milk…")
                    note("Lisbon trip", "Monday  Pastéis…")
                    Spacer()
                }
                .padding(.horizontal, 6)
                .frame(width: 132)
                .background(.white)
                Rectangle().fill(Color(hex: 0xEDECE9)).frame(width: 1)
                VStack(alignment: .leading, spacing: 10) {
                    Text("Today at 9:41").font(.system(size: 10)).foregroundStyle(Color(hex: 0xA0A0A6)).frame(maxWidth: .infinity)
                        .padding(.top, 14)
                    Text("Ideas").font(.system(size: 19, weight: .bold)).foregroundStyle(Color(hex: 0x1D1D1F))
                    LiveText(text: driver.composer, placeholder: "", selected: driver.selected, glow: driver.justInserted, size: 12.5)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .background(.white)
            }
        }
    }

    private func folder(_ title: String, count: Int, selected: Bool = false) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "folder").font(.system(size: 10.5)).foregroundStyle(Color(hex: 0xE0A800))
            Text(title).font(.system(size: 11))
            Spacer()
            Text("\(count)").font(.system(size: 10)).foregroundStyle(Color(hex: 0x8E8E93))
        }
        .foregroundStyle(Color(hex: 0x1D1D1F))
        .padding(.horizontal, 6).frame(height: 22)
        .background(selected ? Color.black.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 5))
    }

    private func note(_ title: String, _ sub: String, selected: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Color(hex: 0x1D1D1F))
            Text(sub).font(.system(size: 10)).foregroundStyle(Color(hex: 0x6E6E73)).lineLimit(1)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? Color(hex: 0xF9DE7A) : .clear, in: RoundedRectangle(cornerRadius: 6))
    }
}

// MARK: - Key

/// A real-looking Mac keycap (fn shows the globe glyph), physically pressing in sync with the demo.
struct KeyPress: View {
    let keys: [String]
    let down: Bool
    var taps = 0

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, k in cap(k) }
            if taps > 0 {
                Text("×\(taps)")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8).frame(height: 24)
                    .background(Brand.ink, in: Capsule())
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
                    .id(taps)
            }
        }
        .animation(Motion.pick(Motion.pop), value: down)
        .animation(Motion.pick(Motion.pop), value: taps)
    }

    private func cap(_ k: String) -> some View {
        let wide = k.count > 2 || k == "Space"
        return ZStack {
            if k == "fn" {
                Image(systemName: "globe").font(.system(size: 12, weight: .regular))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).padding(9)
                Text("fn").font(.system(size: 12.5, weight: .regular))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(9)
            } else {
                Text(k).font(.system(size: wide ? 13 : 17, weight: .regular))
            }
        }
        .foregroundStyle(Color(hex: 0x3A3A3C))
        .frame(width: wide ? 92 : 58, height: 54)
        .background {
            ZStack {
                // Key well / bottom edge
                RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color(hex: 0xC9C9CE)).offset(y: down ? 1 : 3.5)
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(LinearGradient(colors: [.white, Color(hex: 0xF0F0F3)], startPoint: .top, endPoint: .bottom))
                RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(.black.opacity(0.08), lineWidth: 0.6)
            }
        }
        .offset(y: down ? 2.5 : 0)
        .shadow(color: .black.opacity(down ? 0.1 : 0.22), radius: down ? 2 : 10, y: down ? 1 : 6)
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Brand.sun, lineWidth: 2.5)
                .padding(-4)
                .offset(y: down ? 2.5 : 0)
                .opacity(down ? 1 : 0)
                .scaleEffect(down ? 1 : 0.92)
        }
    }
}
