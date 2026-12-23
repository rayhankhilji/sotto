import AppKit
import SottoKit
import SottoUI
import SwiftUI

/// The prompt coach's window: a transparent non-activating panel the size of the largest panel, pinned in the
/// corner the corner icon uses (`CoachPlacement`). It never becomes key, so the user's typing stays in their agent's
/// input; Tab and Esc reach the coach through the event tap. The frame never animates: the pill and its liquify are
/// SwiftUI inside it.
@MainActor
final class CoachPanel: NSPanel {
    private let host: CoachHostingView
    private let model: CoachModel
    private var hide: Task<Void, Never>?

    init(model: CoachModel) {
        self.model = model
        host = CoachHostingView(rootView: CoachRoot(model: model))
        super.init(contentRect: CGRect(x: 0, y: 0, width: CoachMotion.panelWidth, height: CoachMotion.panelMaxHeight),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = true
        isMovable = false
        animationBehavior = .none
        acceptsMouseMovedEvents = true
        host.sizingOptions = []
        host.rootView = CoachRoot(model: model) { [weak host] rect in host?.shape = rect }
        contentView = host
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Shows the panel in `corner` of the screen holding `field` (else the pointer's), beside the corner icon when
    /// `icon` (its frame) is in that corner of that screen. The place is chosen when the panel appears and kept
    /// until it goes.
    func present(corner: ScreenCorner, near field: CGRect?, icon: CGRect?) {
        hide?.cancel()
        hide = nil
        guard !isVisible else { return }
        guard let screen = Self.screen(for: field) else { return }
        let iconHere = icon.map { screen.frame.contains(CGPoint(x: $0.midX, y: $0.midY)) } ?? false
        let layout = CoachPlacement.layout(corner: corner, visible: screen.visibleFrame, iconShown: iconHere)
        model.corner = corner
        model.maxSize = layout.maxSize
        setFrame(layout.window, display: false)
        orderFrontRegardless()
    }

    /// Orders out once the shape's exit has played (`CoachMotion.longestExit`).
    func dismiss() {
        guard isVisible, hide == nil else { return }
        hide = Task { [weak self] in
            try? await Task.sleep(for: .seconds(CoachMotion.longestExit + 0.05))
            guard let self, !Task.isCancelled else { return }
            self.orderOut(nil)
            self.hide = nil
        }
    }

    private static func screen(for frame: CGRect?) -> NSScreen? {
        if let frame {
            let best = NSScreen.screens.max { a, b in
                a.frame.intersection(frame).width * a.frame.intersection(frame).height
                    < b.frame.intersection(frame).width * b.frame.intersection(frame).height
            }
            if let best, best.frame.intersects(frame) { return best }
        }
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
    }
}

/// Hit-tests only the coach's shape; the transparent rest of the window never takes a click. Clicks work without
/// activating Sotto (`acceptsFirstMouse`), and hover reaches the upgrade marks while another app is active.
final class CoachHostingView: NSHostingView<CoachRoot> {
    /// In SwiftUI's top-left space.
    var shape: CGRect = .zero
    private var tracking: NSTrackingArea?

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        let flipped = CGPoint(x: local.x, y: isFlipped ? local.y : bounds.height - local.y)
        guard shape.insetBy(dx: -2, dy: -2).contains(flipped) else { return nil }
        return super.hitTest(point)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }
}
