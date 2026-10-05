import SwiftUI
import AppKit

/// Hosts the Sotto bar in a floating, non-activating panel at the bottom-center of the active screen.
/// The panel is click-through except while you're interacting (hover toolbar, hands-free, toasts).
@MainActor
final class OverlayController {
    static let shared = OverlayController()

    private var panel: NSPanel?
    private var app: AppState?
    private var mouseMonitors: [Any] = []
    private var hoverEnter: DispatchWorkItem?
    private var hoverExit: DispatchWorkItem?
    let size = NSSize(width: 520, height: 150)

    /// Observable bits the bar view reads.
    let ui = OverlayUI()

    func install(state: AppState) {
        app = state
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.isMovable = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let host = NSHostingView(rootView: LiveBar().environment(state).environment(ui))
        // The panel never resizes, so skip SwiftUI's window-size bookkeeping on every update.
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: size)
        host.wantsLayer = true
        panel.contentView = host
        self.panel = panel
        reposition()
        panel.orderFrontRegardless()

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { OverlayController.shared.reposition() }
        }
        let track: (NSEvent) -> Void = { _ in MainActor.assumeIsolated { OverlayController.shared.mouseMoved() } }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: track) { mouseMonitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved], handler: { e in track(e); return e }) { mouseMonitors.append(m) }
        observe()
    }

    // MARK: Hover

    /// Screen rect that counts as "on the bar".
    private var hotZone: NSRect {
        guard let panel else { return .zero }
        let f = panel.frame
        // Generous while open so moving between the buttons and the tooltip never collapses it.
        let w: CGFloat = ui.hovering ? 220 : 120
        let h: CGFloat = ui.hovering ? 90 : 30
        return NSRect(x: f.midX - w / 2, y: f.minY, width: w, height: h)
    }

    private func mouseMoved() {
        guard let app, app.prefs.onboardingComplete else { return }
        let inside = hotZone.contains(NSEvent.mouseLocation)
        let idle = app.dictation.state == .idle
        if inside && idle && !ui.hovering {
            hoverExit?.cancel()
            guard hoverEnter == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.hoverEnter = nil
                withAnimation(Motion.pick(Motion.liquid)) { self.ui.hovering = true }
                self.updateInteractivity()
            }
            hoverEnter = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: work)
        } else if !inside {
            hoverEnter?.cancel(); hoverEnter = nil
            guard ui.hovering, hoverExit == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.hoverExit = nil
                withAnimation(Motion.pick(Motion.settle)) { self.ui.hovering = false; self.ui.hoveredTool = nil }
                self.updateInteractivity()
            }
            hoverExit = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
        } else {
            hoverExit?.cancel(); hoverExit = nil
        }
    }

    func collapseHover() {
        hoverEnter?.cancel(); hoverEnter = nil
        hoverExit?.cancel(); hoverExit = nil
        ui.hovering = false
        ui.hoveredTool = nil
        updateInteractivity()
    }

    // MARK: State

    private func observe() {
        withObservationTracking {
            _ = app?.dictation.state
        } onChange: {
            Task { @MainActor in
                guard let app = self.app else { return }
                if app.dictation.state != .idle { self.collapseHover() }
                if case .listening = app.dictation.state { self.reposition() }
                self.updateInteractivity()
                self.observe()
            }
        }
    }

    private func updateInteractivity() {
        guard let app, let panel else { return }
        let interactive: Bool
        switch app.dictation.state {
        case .listening(_, true): interactive = true
        case .toast(let t): interactive = t.kind == .cancelled || t.kind == .upgrade || t.kind == .failed
        case .idle: interactive = ui.hovering
        default: interactive = false
        }
        panel.ignoresMouseEvents = !interactive
    }

    func reposition() {
        guard let panel else { return }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        panel.setFrameOrigin(NSPoint(x: (frame.midX - size.width / 2).rounded(), y: frame.minY + 2))
    }
}

@MainActor @Observable
final class OverlayUI {
    var hovering = false
    var hoveredTool: BarModel.Tool?
}

/// The bar bound to live app state.
private struct LiveBar: View {
    @Environment(AppState.self) private var app
    @Environment(OverlayUI.self) private var ui

    var body: some View {
        // The waveform reads the live meter itself at display rate; audio never re-renders this view.
        SottoBarView(model: model, actions: actions)
            .environment(\.levelMeter, app.recorder.meter)
    }

    private var model: BarModel {
        var m = BarModel()
        switch app.dictation.state {
        case .idle: m.phase = .idle
        case .listening(let mode, let hf): m.phase = .listening(mode: mode, handsFree: hf)
        case .processing(let mode): m.phase = .processing(mode: mode)
        case .done(let w): m.phase = .done(words: w)
        case .toast(let t): m.phase = .toast(t)
        }
        m.hovering = ui.hovering
        m.hoveredTool = ui.hoveredTool
        m.micNotice = app.dictation.micNotice
        m.talkKeys = app.prefs.shortcuts.glyphs(.pushToTalk)
        m.commandKeys = app.prefs.shortcuts.glyphs(.commandMode)
        m.noteKeys = app.prefs.shortcuts.glyphs(.quickNote)
        m.showIdle = app.prefs.showBarWhenIdle && app.prefs.onboardingComplete
        return m
    }

    private var actions: BarActions {
        BarActions(
            dictate: { OverlayController.shared.collapseHover(); app.dictation.toggle(mode: .dictate) },
            command: { OverlayController.shared.collapseHover(); app.dictation.toggle(mode: .command) },
            note: { OverlayController.shared.collapseHover(); app.dictation.toggle(mode: .note) },
            cancel: { app.dictation.cancel(silently: false) },
            finish: { app.dictation.finish() },
            undo: { app.dictation.undoCancel() },
            upgrade: { app.dictation.dismissToast(); app.showPaywall = true; WindowManager.shared.showMain() },
            retry: { app.dictation.retryLast() },
            hoverTool: { tool in
                if let tool {
                    withAnimation(Motion.pick(Motion.morph)) { ui.hoveredTool = tool }
                } else {
                    // Moving between buttons fires exit-then-enter; wait a beat so the tooltip doesn't flicker.
                    let leaving = ui.hoveredTool
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        if ui.hoveredTool == leaving { withAnimation(Motion.pick(Motion.morph)) { ui.hoveredTool = nil } }
                    }
                }
            })
    }
}
