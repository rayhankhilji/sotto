import SwiftUI
import AppKit

/// Hosts the floating Sotto bar at the bottom-center of the active screen.
@MainActor
final class OverlayController {
    static let shared = OverlayController()
    private var panel: NSPanel?
    private let size = NSSize(width: 520, height: 150)

    func install(state: AppState) {
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let host = NSHostingView(rootView: SottoBar().environment(state))
        host.frame = NSRect(origin: .zero, size: size)
        panel.contentView = host
        self.panel = panel
        reposition()
        panel.orderFrontRegardless()

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { OverlayController.shared.reposition() }
        }
        observe(state)
    }

    /// Click-through, except while the bar shows buttons (hands-free, upgrade).
    private func observe(_ state: AppState) {
        withObservationTracking {
            _ = state.dictation.state
        } onChange: {
            Task { @MainActor in
                let s = state.dictation.state
                if case .listening = s { self.reposition() }
                switch s {
                case .listening(_, true), .upgrade: self.panel?.ignoresMouseEvents = false
                default: self.panel?.ignoresMouseEvents = true
                }
                self.observe(state)
            }
        }
    }

    func reposition() {
        guard let panel else { return }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.minY + 4))
    }
}

/// The bar: one capsule that morphs between states with springs.
struct SottoBar: View {
    @Environment(AppState.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var state: DictationController.State { app.dictation.state }
    private var level: CGFloat {
        let recent = app.recorder.levels.suffix(5)
        return CGFloat(recent.reduce(0, +) / Float(max(1, recent.count)))
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            ZStack {
                if isVisible {
                    capsule
                        .transition(.asymmetric(insertion: .scale(scale: 0.5, anchor: .bottom).combined(with: .opacity),
                                                removal: .scale(scale: 0.7, anchor: .bottom).combined(with: .opacity)))
                }
            }
            .padding(.bottom, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(Motion.pick(.spring(response: 0.42, dampingFraction: 0.74)), value: key)
    }

    private var isVisible: Bool {
        if case .idle = state { return app.prefs.showBarWhenIdle && app.prefs.onboardingComplete }
        return true
    }

    private var key: String {
        switch state {
        case .idle: "idle"
        case .listening(let m, let h): "listen-\(m)-\(h)"
        case .processing: "processing"
        case .done: "done"
        case .message(let m): "msg-\(m)"
        case .upgrade: "upgrade"
        }
    }

    private var capsule: some View {
        content
            .padding(.horizontal, isIdle ? 0 : 10)
            .frame(height: isIdle ? 8 : 42)
            .frame(minWidth: isIdle ? 42 : nil)
            .background {
                ZStack {
                    Capsule().fill(Brand.forest)
                    if case .listening = state {
                        // Lavender glow that breathes with your voice.
                        Capsule().strokeBorder(Brand.lavender.opacity(0.35 + Double(level) * 0.6), lineWidth: 1.5)
                            .blur(radius: 0.5)
                    } else {
                        Capsule().strokeBorder(Color.white.opacity(isIdle ? 0.25 : 0.14), lineWidth: 1)
                    }
                }
                .shadow(color: listeningGlow, radius: isIdle ? 0 : 16, y: isIdle ? 0 : 6)
            }
            .opacity(isIdle ? 0.85 : 1)
            .scaleEffect(isListening && !reduceMotion ? 1 + level * 0.03 : 1)
            .animation(.interactiveSpring(response: 0.18), value: level)
            .contentShape(Capsule())
    }

    private var isIdle: Bool { if case .idle = state { true } else { false } }
    private var isListening: Bool { state.isListening }
    private var listeningGlow: Color {
        isListening ? Color(hex: 0x7B5CC8).opacity(0.25 + Double(level) * 0.35) : .black.opacity(0.28)
    }

    @ViewBuilder private var content: some View {
        switch state {
        case .idle:
            EmptyView()
        case .listening(let mode, let handsFree):
            HStack(spacing: 10) {
                SottoMark(size: 26, animated: true, level: level)
                if mode == .command {
                    Text("Command").font(.system(size: 11, weight: .semibold)).foregroundStyle(Brand.forest)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Brand.lavender, in: Capsule())
                        .transition(.scale.combined(with: .opacity))
                } else if mode == .note {
                    Text("Note").font(.system(size: 11, weight: .semibold)).foregroundStyle(Brand.forest)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color(hex: 0xFBF8E4), in: Capsule())
                }
                Waveform(levels: app.recorder.levels, barCount: 24, color: mode == .command ? Color(hex: 0xFFB4A5) : Brand.lavender)
                    .frame(width: 120, height: 24)
                if handsFree {
                    Button { app.dictation.toggle() } label: {
                        Image(systemName: "stop.fill").font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(Brand.orange, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Finish")
                    .transition(.scale.combined(with: .opacity))
                }
                Keycap(text: "esc", dark: true)
            }
        case .processing(let mode):
            HStack(spacing: 10) {
                SottoMark(size: 26, animated: false)
                ShimmerLine().frame(width: 72, height: 4)
                Text(processingLabel(mode))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Brand.cream.opacity(0.85))
                    .contentTransition(.opacity)
            }
            .padding(.trailing, 6)
        case .done(let words):
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(Brand.lavender)
                    .symbolEffect(.bounce, value: words)
                Text("\(words) \(words == 1 ? "word" : "words")")
                    .font(.system(size: 12.5, weight: .medium)).foregroundStyle(Brand.cream)
                    .contentTransition(.numericText())
            }
            .padding(.horizontal, 6)
        case .message(let text):
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.circle").foregroundStyle(Color(hex: 0xFFB4A5))
                Text(text).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Brand.cream)
            }
            .padding(.horizontal, 8)
        case .upgrade:
            HStack(spacing: 10) {
                Text("Free cloud words used for this week")
                    .font(.system(size: 12.5, weight: .medium)).foregroundStyle(Brand.cream)
                Button("Upgrade") {
                    app.showPaywall = true
                    WindowManager.shared.showMain()
                }
                .buttonStyle(.sotto(.lavender, size: .small))
            }
            .padding(.horizontal, 6)
        }
    }

    private func processingLabel(_ mode: DictationController.Mode) -> String {
        switch mode {
        case .command: app.dictation.streamingText.isEmpty ? "Thinking…" : "Writing…"
        case .note: "Saving note…"
        case .dictate: "Polishing…"
        }
    }
}

/// A thin line with a lavender highlight sweeping across — "working on it".
struct ShimmerLine: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: reduceMotion)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let p = CGFloat((t / 1.1).truncatingRemainder(dividingBy: 1))
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.14))
                    Capsule()
                        .fill(LinearGradient(colors: [Brand.lavender.opacity(0), Brand.lavender, Brand.lavender.opacity(0)],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width * 0.45)
                        .offset(x: -geo.size.width * 0.45 + (geo.size.width * 1.45) * p)
                }
                .clipShape(Capsule())
            }
        }
    }
}

/// Three lavender dots breathing in sequence.
struct ThinkingDots: View {
    @State private var on = false
    var color: Color = Brand.lavender
    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { i in
                Circle().fill(color)
                    .frame(width: 5, height: 5)
                    .scaleEffect(on ? 1 : 0.5)
                    .opacity(on ? 1 : 0.4)
                    .animation(.easeInOut(duration: 0.5).repeatForever().delay(Double(i) * 0.15), value: on)
            }
        }
        .onAppear { on = true }
    }
}
