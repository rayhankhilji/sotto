import SwiftUI

/// Plays a scripted performance of the real Sotto bar over a mock app window: the user "holds fn",
/// the bar listens, works, and the words type into the composer. Used in onboarding and Home.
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
    var selected = false
    var keyDown = false
    var script: Script
    private var task: Task<Void, Never>?

    init(_ script: Script) { self.script = script }

    func start() {
        task?.cancel()
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.perform(self.script)
                try? await Task.sleep(for: .seconds(1.6))
            }
        }
    }

    func stop() { task?.cancel(); task = nil }

    func setKeys(talk: [String], command: [String]) {
        bar.talkKeys = talk
        bar.commandKeys = command
    }

    private func set(_ change: () -> Void, _ animation: Animation = Motion.morph) {
        withAnimation(Motion.pick(animation)) { change() }
    }

    private func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }

    /// Fake voice levels for the listening phase.
    private func talk(for seconds: Double) async {
        let start = Date()
        while Date().timeIntervalSince(start) < seconds, !Task.isCancelled {
            let t = Date().timeIntervalSince(start)
            let syllable = abs(sin(t * 7.3)) * 0.6 + abs(sin(t * 2.1)) * 0.35
            bar.level = CGFloat(min(1, 0.15 + syllable * (0.75 + 0.25 * sin(t * 13))))
            try? await Task.sleep(for: .milliseconds(33))
        }
        bar.level = 0
    }

    private func type(_ text: String) async {
        for ch in text {
            guard !Task.isCancelled else { return }
            composer.append(ch)
            try? await Task.sleep(for: .milliseconds(ch == " " ? 26 : 16))
        }
    }

    private func perform(_ script: Script) async {
        set({ composer = ""; selected = false; bar.phase = .idle; bar.hovering = false; bar.hoveredTool = nil }, Motion.fade)
        await wait(0.9)
        switch script {
        case .dictate(_, let written):
            set { keyDown = true; bar.phase = .listening(mode: .dictate, handsFree: false) }
            await talk(for: 2.4)
            set { keyDown = false; bar.phase = .processing(mode: .dictate) }
            await wait(0.75)
            set { bar.phase = .done(words: written.split(separator: " ").count) }
            await type(written)
            await wait(0.5)
            set { bar.phase = .idle }
            await wait(2.4)

        case .handsFree(let written):
            set { keyDown = true }
            await wait(0.12)
            set { keyDown = false }
            await wait(0.12)
            set { keyDown = true; bar.phase = .listening(mode: .dictate, handsFree: true) }
            await wait(0.15)
            set { keyDown = false }
            await talk(for: 2.8)
            set { bar.phase = .processing(mode: .dictate) }
            await wait(0.7)
            set { bar.phase = .done(words: 6) }
            await type(written)
            await wait(0.6)
            set { bar.phase = .idle }
            await wait(2.2)

        case .command(let before, let after):
            composer = before
            await wait(0.4)
            set({ selected = true }, Motion.fade)
            await wait(0.6)
            set { keyDown = true; bar.phase = .listening(mode: .command, handsFree: false) }
            await talk(for: 1.8)
            set { keyDown = false; bar.phase = .processing(mode: .command) }
            await wait(0.9)
            set({ selected = false; composer = "" }, Motion.fade)
            set { bar.phase = .done(words: 0) }
            await type(after)
            await wait(0.5)
            set { bar.phase = .idle }
            await wait(2.4)

        case .hoverTools:
            set { bar.hovering = true }
            await wait(0.9)
            for tool in [BarModel.Tool.dictate, .command, .note] {
                set({ bar.hoveredTool = tool }, Motion.pop)
                await wait(0.9)
            }
            set { bar.hovering = false; bar.hoveredTool = nil }
            await wait(1.4)
        }
    }
}

/// A mock desktop: soft wallpaper, an app window with a composer, the Sotto bar at the bottom.
struct ProductDemo: View {
    let driver: DemoDriver
    var title = "# design-team"
    var thread: [(String, String)] = [("Maya", "Can someone send the final copy for the launch email?"),
                                      ("Theo", "I think Rayhan has it")]
    var showKey = false
    var compact = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                Wallpaper()
                VStack(spacing: 0) {
                    MockWindow(title: title, thread: thread, composer: driver.composer, selected: driver.selected, compact: compact)
                        .frame(width: min(geo.size.width - 56, 520))
                        .padding(.top, compact ? 22 : 40)
                    Spacer(minLength: 0)
                }
                if showKey {
                    KeyPress(keys: driver.bar.talkKeys, down: driver.keyDown)
                        .padding(.bottom, 74)
                }
                SottoBarView(model: driver.bar)
                    .frame(height: 140)
                    .allowsHitTesting(false)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .onAppear { driver.start() }
        .onDisappear { driver.stop() }
    }
}

/// Deep forest with a slow iris aurora. Purely decorative: never influences layout.
struct Wallpaper: View {
    var body: some View {
        LinearGradient(colors: [Color(hex: 0x173A2F), Brand.forest, Brand.forestDeep], startPoint: .top, endPoint: .bottom)
            .overlay {
                TimelineView(.animation(minimumInterval: 1 / 20, paused: Motion.reduced)) { tl in
                    let t = tl.date.timeIntervalSinceReferenceDate
                    GeometryReader { geo in
                        let w = geo.size.width, h = geo.size.height
                        ZStack {
                            Circle()
                                .fill(RadialGradient(colors: [Brand.iris.opacity(0.42), .clear], center: .center, startRadius: 0, endRadius: 260))
                                .frame(width: 520, height: 520)
                                .position(x: w / 2 + CGFloat(sin(t * 0.22)) * w * 0.25, y: h * 0.95 + CGFloat(cos(t * 0.17)) * 30)
                            Circle()
                                .fill(RadialGradient(colors: [Color(hex: 0x3F8F72).opacity(0.35), .clear], center: .center, startRadius: 0, endRadius: 240))
                                .frame(width: 480, height: 480)
                                .position(x: w * 0.2 + CGFloat(cos(t * 0.19)) * 60, y: h * 0.1)
                        }
                        .blur(radius: 30)
                    }
                }
            }
            .clipped()
    }
}

/// A clean chat-app window with a live composer.
private struct MockWindow: View {
    let title: String
    let thread: [(String, String)]
    let composer: String
    let selected: Bool
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                ForEach([0xFF5F57, 0xFEBC2E, 0x28C840], id: \.self) { c in Circle().fill(Color(hex: UInt32(c))).frame(width: 9, height: 9) }
                Spacer()
                Text(title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Color(hex: 0x3D4743))
                Spacer()
                Color.clear.frame(width: 39)
            }
            .padding(.horizontal, 12).frame(height: 32)
            .background(Color(hex: 0xF7F6F3))
            Rectangle().fill(Color(hex: 0xECE9E2)).frame(height: 1)
            VStack(alignment: .leading, spacing: 12) {
                if !compact {
                    ForEach(Array(thread.enumerated()), id: \.offset) { i, msg in
                        HStack(alignment: .top, spacing: 9) {
                            Circle().fill(i == 0 ? Color(hex: 0xE9DFFF) : Color(hex: 0xDDEEE5))
                                .frame(width: 24, height: 24)
                                .overlay(Text(String(msg.0.prefix(1))).font(.system(size: 11, weight: .bold)).foregroundStyle(Color(hex: 0x2B3531)))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(msg.0).font(.system(size: 11.5, weight: .bold)).foregroundStyle(Color(hex: 0x1D2622))
                                Text(msg.1).font(.system(size: 12)).foregroundStyle(Color(hex: 0x3D4743))
                            }
                        }
                    }
                }
                // Composer
                HStack(alignment: .top, spacing: 0) {
                    Group {
                        if composer.isEmpty {
                            Text("Message \(title)").foregroundStyle(Color(hex: 0xA3A9A6))
                        } else {
                            Text(composer)
                                .foregroundStyle(Color(hex: 0x1D2622))
                                .background(selected ? Brand.iris.opacity(0.45) : .clear)
                        }
                    }
                    .font(.system(size: 12.5))
                    .fixedSize(horizontal: false, vertical: true)
                    Caret()
                    Spacer(minLength: 0)
                }
                .padding(10)
                .frame(minHeight: 56, alignment: .topLeading)
                .background(.white, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color(hex: 0xDCD8CF)))
            }
            .padding(14)
        }
        .background(.white)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.black.opacity(0.08)))
        .shadow(color: .black.opacity(0.35), radius: 30, y: 16)
    }
}

private struct Caret: View {
    @State private var on = true
    var body: some View {
        Rectangle().fill(Brand.irisDeep).frame(width: 1.5, height: 15)
            .opacity(on ? 1 : 0)
            .padding(.leading, 1)
            .onAppear { withAnimation(.easeInOut(duration: 0.55).repeatForever()) { on = false } }
    }
}

/// A big keycap that physically presses, synced with the demo.
struct KeyPress: View {
    let keys: [String]
    let down: Bool
    var body: some View {
        HStack(spacing: 8) {
            ForEach(keys, id: \.self) { k in
                Text(k)
                    .font(.system(size: k.count > 2 ? 15 : 20, weight: .medium, design: .rounded))
                    .foregroundStyle(Brand.forest)
                    .frame(minWidth: 58, minHeight: 54)
                    .padding(.horizontal, k.count > 2 ? 10 : 0)
                    .background {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(LinearGradient(colors: [.white, Color(hex: 0xEFECE4)], startPoint: .top, endPoint: .bottom))
                            .shadow(color: .black.opacity(down ? 0.12 : 0.3), radius: down ? 1 : 0, y: down ? 1 : 5)
                    }
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color(hex: 0xD6D1C4)))
                    .offset(y: down ? 4 : 0)
                    .overlay {
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .stroke(Brand.iris, lineWidth: 2.5)
                            .padding(-5)
                            .opacity(down ? 1 : 0)
                            .scaleEffect(down ? 1 : 0.9)
                            .offset(y: down ? 4 : 0)
                    }
            }
        }
        .animation(Motion.pick(Motion.pop), value: down)
    }
}
