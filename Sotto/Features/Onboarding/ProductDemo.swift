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

/// A believable little Mac: painted wallpaper, menu bar, an app window, the dock, and the Sotto pill
/// where it really lives (just above the dock).
struct ProductDemo: View {
    let driver: DemoDriver
    var app: DemoApp = .chat
    var plate: ArtPlate = .dusk
    var showKey = false
    var showDock = true
    var userName = "Alex"

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack(alignment: .top) {
                ArtBackdrop(plate: plate, drift: true)
                MenuBarStrip(appName: appName)
                window
                    .frame(width: min(w - 48, 520), height: min(h * 0.56, 380))
                    .padding(.top, 52)
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
                    .id(app)
                if showKey {
                    KeyPress(keys: driver.bar.talkKeys, down: driver.keyDown, taps: driver.tapCount)
                        .position(x: w / 2, y: 52 + min(h * 0.56, 380) + (h - 52 - min(h * 0.56, 380) - (showDock ? 64 : 0) - 70) / 2)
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
        case .chat: "Slack"
        case .mail: "Mail"
        case .notes: "Notes"
        }
    }
    private var activeApp: KnownApp {
        switch app {
        case .chat: KnownApp.slack.isInstalled ? .slack : .messages
        case .mail: .mail
        case .notes: .notes
        }
    }

    @ViewBuilder private var window: some View {
        switch app {
        case .chat: ChatWindow(driver: driver, userName: userName)
        case .mail: MailWindow(driver: driver)
        case .notes: NotesWindow(driver: driver)
        }
    }
}

// MARK: Menu bar & dock

private struct MenuBarStrip: View {
    let appName: String
    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: "apple.logo").font(.system(size: 12.5))
            Text(appName).font(.system(size: 12.5, weight: .bold))
            ForEach(["File", "Edit", "View", "Window"], id: \.self) { Text($0).font(.system(size: 12.5)) }
            Spacer()
            SottoMark(size: 13, tile: false).opacity(0.9)
            Image(systemName: "wifi").font(.system(size: 11.5, weight: .semibold))
            Image(systemName: "battery.75percent").font(.system(size: 13))
            Text("Tue 9:41").font(.system(size: 12.5, weight: .medium)).monospacedDigit()
        }
        .foregroundStyle(.white.opacity(0.95))
        .padding(.horizontal, 14)
        .frame(height: 26)
        .background(.black.opacity(0.12))
        .background(.ultraThinMaterial.opacity(0.35))
        .environment(\.colorScheme, .dark)
    }
}

private struct Dock: View {
    let active: KnownApp
    var body: some View {
        let apps = Array(([active] + KnownApp.pick([.slack, .mail, .notes, .messages, .chatgpt, .claude, .cursor, .safari], count: 7)
            .filter { $0 != active }).prefix(6))
        HStack(spacing: 7) {
            ForEach(apps) { app in
                VStack(spacing: 3) {
                    AppIconView(app: app, size: 38)
                    Circle().fill(.white.opacity(app == active ? 0.85 : 0)).frame(width: 3.5, height: 3.5)
                }
            }
        }
        .padding(.horizontal, 9).padding(.top, 6).padding(.bottom, 3)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(.white.opacity(0.3), lineWidth: 0.7))
        .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
        .environment(\.colorScheme, .light)
    }
}

// MARK: Window chrome

/// A macOS window: traffic lights, hairline frame, layered shadow.
private struct MacWindow<Content: View>: View {
    var title: String = ""
    var toolbarTint: Color = Color(hex: 0xF6F6F6)
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            content
        }
        .background(.white)
        .overlay(alignment: .topLeading) { TrafficLights().padding(.leading, 13).padding(.top, 13) }
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(.black.opacity(0.14), lineWidth: 0.6))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(.white.opacity(0.5), lineWidth: 0.6).padding(0.6))
        .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
        .shadow(color: .black.opacity(0.3), radius: 34, y: 18)
    }
}

private struct TrafficLights: View {
    var body: some View {
        HStack(spacing: 7) {
            ForEach([0xFF5F57, 0xFEBC2E, 0x28C840], id: \.self) { c in
                Circle().fill(Color(hex: UInt32(c)))
                    .overlay(Circle().strokeBorder(.black.opacity(0.12), lineWidth: 0.5))
                    .frame(width: 11, height: 11)
            }
        }
    }
}

/// Composer text with a blinking caret, selection highlight and an "inserted" glow.
private struct LiveText: View {
    let text: String
    let placeholder: String
    var selected = false
    var glow = false
    var size: CGFloat = 12.5

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            if text.isEmpty {
                Caret(height: size + 3)
                Text(placeholder).foregroundStyle(Color(hex: 0xA0A0A6))
            } else {
                (Text(text))
                    .foregroundStyle(Color(hex: 0x1D1D1F))
                    .padding(.horizontal, selected || glow ? 1 : 0)
                    .background(
                        RoundedRectangle(cornerRadius: 3).fill(selected ? Color(hex: 0xB3D7FF) : Brand.violetSoft.opacity(glow ? 0.75 : 0))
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

/// Soft gradient avatar with initials.
private struct Avatar: View {
    let name: String
    var size: CGFloat = 26
    var body: some View {
        let palette: [(UInt32, UInt32)] = [(0xFFB199, 0xFF7A8A), (0x9CC3FF, 0x6F7BF7), (0xA7E3C5, 0x48B694), (0xF9D68A, 0xF29E4C), (0xD3B8FF, 0x9B7BF2)]
        let p = palette[name.unicodeScalars.reduce(0) { $0 + Int($1.value) } % palette.count]
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(LinearGradient(colors: [Color(hex: p.0), Color(hex: p.1)], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(Text(String(name.prefix(1))).font(.system(size: size * 0.44, weight: .semibold)).foregroundStyle(.white))
            .frame(width: size, height: size)
    }
}

// MARK: Chat app

private struct ChatWindow: View {
    let driver: DemoDriver
    let userName: String

    private let thread: [(String, String, String)] = [
        ("Maya Chen", "9:24", "Can someone send the final copy for the launch email?"),
        ("Theo Park", "9:26", "I think it's nearly done 👀"),
    ]

    var body: some View {
        MacWindow {
            HStack(spacing: 0) {
                // Sidebar
                VStack(alignment: .leading, spacing: 3) {
                    Color.clear.frame(height: 30)
                    Text("Northwind").font(.system(size: 12.5, weight: .bold)).foregroundStyle(.white).padding(.bottom, 8)
                    ForEach(["general", "launch", "design", "random"], id: \.self) { ch in
                        HStack(spacing: 5) {
                            Text("#").foregroundStyle(.white.opacity(0.55))
                            Text(ch).foregroundStyle(.white.opacity(ch == "launch" ? 1 : 0.7))
                        }
                        .font(.system(size: 11.5, weight: ch == "launch" ? .semibold : .regular))
                        .padding(.horizontal, 7).frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
                        .background(ch == "launch" ? Color.white.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 5))
                    }
                    Text("Direct messages").font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.5)).padding(.top, 10)
                    ForEach(["Maya Chen", "Theo Park"], id: \.self) { n in
                        HStack(spacing: 6) { Avatar(name: n, size: 15); Text(n).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.7)) }
                            .padding(.horizontal, 7).frame(height: 22)
                    }
                    Spacer()
                }
                .padding(.horizontal, 8)
                .frame(width: 128)
                .background(LinearGradient(colors: [Color(hex: 0x3B2A63), Color(hex: 0x2D2050)], startPoint: .top, endPoint: .bottom))

                // Channel
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        Text("# launch").font(.system(size: 12.5, weight: .bold)).foregroundStyle(Color(hex: 0x1D1D1F))
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(Color(hex: 0x86868B))
                        Spacer()
                        Image(systemName: "person.2").font(.system(size: 10.5)).foregroundStyle(Color(hex: 0x86868B))
                        Text("12").font(.system(size: 11)).foregroundStyle(Color(hex: 0x86868B))
                    }
                    .padding(.horizontal, 14).frame(height: 38)
                    Rectangle().fill(Color(hex: 0xEBEBED)).frame(height: 1)
                    VStack(alignment: .leading, spacing: 11) {
                        ForEach(Array(thread.enumerated()), id: \.offset) { _, m in message(m.0, m.1, m.2) }
                        ForEach(Array(driver.sent.enumerated()), id: \.offset) { _, t in
                            message(userName, "9:41", t)
                                .transition(.opacity.combined(with: .offset(y: 10)))
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(14)
                    .frame(maxHeight: .infinity, alignment: .top)
                    // Composer
                    VStack(alignment: .leading, spacing: 8) {
                        LiveText(text: driver.composer, placeholder: "Message #launch", selected: driver.selected, glow: driver.justInserted)
                            .frame(minHeight: 30, alignment: .topLeading)
                        HStack(spacing: 11) {
                            ForEach(["plus", "bold", "link", "face.smiling", "at"], id: \.self) {
                                Image(systemName: $0).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Color(hex: 0x8E8E93))
                            }
                            Spacer()
                            Image(systemName: "paperplane.fill").font(.system(size: 10))
                                .foregroundStyle(driver.composer.isEmpty ? Color(hex: 0xB8B8BD) : .white)
                                .frame(width: 26, height: 22)
                                .background(driver.composer.isEmpty ? Color.clear : Color(hex: 0x1F7A5A), in: RoundedRectangle(cornerRadius: 5))
                        }
                    }
                    .padding(10)
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color(hex: 0xD8D8DC)))
                    .padding([.horizontal, .bottom], 12)
                }
                .background(.white)
            }
        }
    }

    private func message(_ name: String, _ time: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Avatar(name: name, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(name).font(.system(size: 12, weight: .bold)).foregroundStyle(Color(hex: 0x1D1D1F))
                    Text(time).font(.system(size: 10)).foregroundStyle(Color(hex: 0x8E8E93))
                }
                Text(text).font(.system(size: 12.5)).foregroundStyle(Color(hex: 0x2C2C2E)).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: Mail app

private struct MailWindow: View {
    let driver: DemoDriver
    var body: some View {
        MacWindow {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Spacer()
                    Text("Launch copy").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Color(hex: 0x3A3A3C))
                    Spacer()
                    Image(systemName: "paperplane").font(.system(size: 12, weight: .medium)).foregroundStyle(Color(hex: 0x6E6E73))
                }
                .padding(.horizontal, 14).frame(height: 38)
                .background(Color(hex: 0xF6F6F6))
                Rectangle().fill(Color(hex: 0xE5E5E7)).frame(height: 1)
                field("To:") {
                    HStack(spacing: 5) {
                        Avatar(name: "Maya Chen", size: 15)
                        Text("Maya Chen").font(.system(size: 11.5, weight: .medium)).foregroundStyle(Color(hex: 0x0A60D0))
                    }
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color(hex: 0xE8F1FD), in: Capsule())
                }
                field("Subject:") { Text("Launch copy").font(.system(size: 12)).foregroundStyle(Color(hex: 0x1D1D1F)) }
                LiveText(text: driver.composer, placeholder: "", selected: driver.selected, glow: driver.justInserted, size: 13)
                    .padding(16)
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
            .padding(.horizontal, 16).frame(height: 34)
            Rectangle().fill(Color(hex: 0xEDEDEF)).frame(height: 1).padding(.leading, 16)
        }
    }
}

// MARK: Notes app

private struct NotesWindow: View {
    let driver: DemoDriver
    var body: some View {
        MacWindow {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    Color.clear.frame(height: 30)
                    note("Ideas", "Today", selected: true)
                    note("Groceries", "Yesterday")
                    note("Trip to Lisbon", "Monday")
                    note("Book notes", "Sep 28")
                    Spacer()
                }
                .padding(.horizontal, 7)
                .frame(width: 140)
                .background(Color(hex: 0xF3F2F0))
                Rectangle().fill(Color(hex: 0xE3E2DF)).frame(width: 1)
                VStack(alignment: .leading, spacing: 10) {
                    Text("Today at 9:41").font(.system(size: 10.5)).foregroundStyle(Color(hex: 0xA0A0A6)).frame(maxWidth: .infinity)
                        .padding(.top, 12)
                    Text("Ideas").font(.system(size: 19, weight: .bold)).foregroundStyle(Color(hex: 0x1D1D1F))
                    LiveText(text: driver.composer, placeholder: "", selected: driver.selected, glow: driver.justInserted, size: 13)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 18)
                .background(.white)
            }
        }
    }

    private func note(_ title: String, _ date: String, selected: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Color(hex: 0x1D1D1F))
            Text(date).font(.system(size: 10)).foregroundStyle(Color(hex: 0x8E8E93))
        }
        .padding(.horizontal, 9).padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? Color(hex: 0xF8D86A) : .clear, in: RoundedRectangle(cornerRadius: 6))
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
                    .background(Brand.violet, in: Capsule())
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
                .stroke(Brand.violetSoft, lineWidth: 2.5)
                .padding(-4)
                .offset(y: down ? 2.5 : 0)
                .opacity(down ? 1 : 0)
                .scaleEffect(down ? 1 : 0.92)
        }
    }
}
