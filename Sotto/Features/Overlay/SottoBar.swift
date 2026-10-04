import SwiftUI
import AppKit

/// Hosts the floating Sotto bar at the bottom-center of the active screen.
@MainActor
final class OverlayController {
    static let shared = OverlayController()
    private var panel: NSPanel?
    private let size = NSSize(width: 460, height: 120)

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

    /// Clicks only land on the bar while it shows buttons (hands-free / errors); otherwise it's click-through.
    private func observe(_ state: AppState) {
        withObservationTracking {
            _ = state.dictation.state
        } onChange: {
            Task { @MainActor in
                let s = state.dictation.state
                if case .listening = s { self.reposition() }
                if case .listening(_, true) = s { self.panel?.ignoresMouseEvents = false }
                else { self.panel?.ignoresMouseEvents = true }
                self.observe(state)
            }
        }
    }

    func reposition() {
        guard let panel else { return }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.minY + 6))
    }
}

/// The bar itself: idle sliver → listening pill with live waveform → processing → done.
struct SottoBar: View {
    @Environment(AppState.self) private var app
    @Namespace private var ns
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var state: DictationController.State { app.dictation.state }

    var body: some View {
        VStack {
            Spacer(minLength: 0)
            content
                .animation(Motion.pick(Motion.bouncy), value: stateKey)
                .padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var stateKey: String {
        switch state {
        case .idle: "idle"
        case .listening(let m, let h): "listen-\(m)-\(h)"
        case .processing: "processing"
        case .done: "done"
        case .message(let m): "msg-\(m)"
        case .upgrade: "upgrade"
        }
    }

    @ViewBuilder private var content: some View {
        switch state {
        case .idle:
            if app.prefs.showBarWhenIdle && app.prefs.onboardingComplete {
                Capsule()
                    .fill(Brand.forest.opacity(0.88))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
                    .matchedGeometryEffect(id: "bar", in: ns)
                    .frame(width: 44, height: 9)
                    .transition(.opacity)
            }
        case .listening(let mode, let handsFree):
            listening(mode: mode, handsFree: handsFree)
        case .processing(let mode):
            pill {
                HStack(spacing: 10) {
                    ThinkingDots()
                    Text(mode == .command ? (app.dictation.streamingText.isEmpty ? "Working on it…" : "Writing…") : "Transcribing…")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Brand.cream.opacity(0.85))
                }
                .padding(.horizontal, 16)
            }
        case .done(let words):
            pill {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Brand.lavender)
                    Text("\(words) \(words == 1 ? "word" : "words")")
                        .font(.system(size: 12.5, weight: .medium)).foregroundStyle(Brand.cream)
                }
                .padding(.horizontal, 16)
            }
        case .upgrade:
            pill {
                Text("Free cloud words used up · Open Sotto to upgrade")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Brand.cream)
                    .padding(.horizontal, 18)
            }
        case .message(let text):
            pill {
                Text(text)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Brand.cream)
                    .padding(.horizontal, 18)
            }
        }
    }

    private func listening(mode: DictationController.Mode, handsFree: Bool) -> some View {
        pill {
            HStack(spacing: 10) {
                Image("LogoMark")
                    .resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .frame(width: 22, height: 22)
                    .padding(.leading, 4)
                if mode == .command {
                    Text("Command").font(.system(size: 11, weight: .semibold)).foregroundStyle(Brand.forest)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Brand.lavender, in: Capsule())
                }
                Waveform(levels: app.recorder.levels, barCount: 22,
                         color: mode == .command ? Brand.orange : Brand.lavender)
                    .frame(width: 112, height: 22)
                if handsFree {
                    Button { app.dictation.toggle() } label: {
                        Image(systemName: "stop.fill").font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Brand.forest)
                            .frame(width: 22, height: 22)
                            .background(Brand.orange, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Finish")
                }
                Keycap(text: "esc", dark: true)
                    .padding(.trailing, 2)
            }
            .padding(.horizontal, 8)
        }
    }

    private func pill<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        c()
            .frame(height: 40)
            .background(
                Capsule().fill(Brand.forest)
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
                    .matchedGeometryEffect(id: "bar", in: ns)
                    .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
            )
            .transition(.scale(scale: 0.6, anchor: .bottom).combined(with: .opacity))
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
