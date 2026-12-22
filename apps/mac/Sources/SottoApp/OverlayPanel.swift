import AppKit
import SottoKit
import SottoUI
import SwiftUI

/// The overlay's window: created once, a fixed transparent non-activating panel the size of the largest
/// card, at the bottom centre of the active screen, above the Dock (`OverlayPlacement.bottomCentre`). The frame never
/// animates; every morph is SwiftUI inside it. It becomes key only while a card wants keys, so it never
/// takes focus while the user talks.
@MainActor
final class OverlayPanel: NSPanel {
    private let host: ShapeHostingView
    private let model: OverlayModel
    private var hide: Task<Void, Never>?
    /// Whether the panel may become key.
    var acceptsKey = false

    init(model: OverlayModel) {
        self.model = model
        host = ShapeHostingView(rootView: OverlayRoot(model: model))
        super.init(contentRect: CGRect(origin: .zero, size: OverlayRoot.size), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false // SwiftUI draws the instrument's shadow
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = false
        isMovable = false
        animationBehavior = .none
        host.sizingOptions = []
        host.rootView = OverlayRoot(model: model) { [weak host] rect in host?.shape = rect }
        contentView = host
    }

    override var canBecomeKey: Bool { acceptsKey }
    override var canBecomeMain: Bool { false }

    /// Shows the panel. `key` makes it the key window so the card's keys reach it. The place is chosen only
    /// when the panel appears; it stays put for the rest of the utterance.
    func present(key: Bool, at anchor: ContextProbe.Anchor?) {
        hide?.cancel()
        hide = nil
        if !isVisible {
            place(anchor)
            orderFrontRegardless()
        }
        acceptsKey = key
        // A pill never takes the mouse: clicks go to whatever is under it. Cards hit-test their shape.
        ignoresMouseEvents = !key
        if key, !isKeyWindow { makeKey() }
    }

    /// Gives keyboard focus back (before pasting into the target app) but stays on screen.
    func relinquishKey() {
        acceptsKey = false
        guard isKeyWindow else { return }
        orderOut(nil)
        orderFrontRegardless()
    }

    /// Orders out once the instrument's exit transition has played.
    func dismiss() {
        // Give keyboard focus back now: until the panel is gone it would swallow what the user types.
        relinquishKey()
        guard isVisible, hide == nil else { return }
        hide = Task { [weak self] in
            // The card folding away is the longest exit (590 ms).
            try? await Task.sleep(for: .seconds(OverlayMotion.cardGone + 0.05))
            guard let self, !Task.isCancelled else { return }
            self.orderOut(nil)
            self.hide = nil
        }
    }

    /// Bottom centre of the screen the user is working on (the focused window's, else the pointer's), the shape's
    /// bottom edge a small gap above the Dock.
    private func place(_ anchor: ContextProbe.Anchor?) {
        let probe = anchor?.caret ?? anchor?.focused ?? anchor?.window
        guard let screen = Self.screen(for: probe)?.visibleFrame else { return }
        let frame = OverlayPlacement.bottomCentre(size: OverlayRoot.size, screen: screen, gap: OverlayMotion.bottomGap,
                                                  margin: OverlayRoot.margin)
        setFrameOrigin(frame.origin)
        model.maxCardHeight = OverlayMotion.cardMaxHeight(visibleHeight: screen.height)
    }

    private static func screen(for windowFrame: CGRect?) -> NSScreen? {
        if let windowFrame {
            let best = NSScreen.screens.max { a, b in
                a.frame.intersection(windowFrame).area < b.frame.intersection(windowFrame).area
            }
            if let best, best.frame.intersects(windowFrame) { return best }
        }
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
    }
}

/// Hit-tests only the instrument's visible shapes; the transparent rest of the panel never takes a click.
final class ShapeHostingView: NSHostingView<OverlayRoot> {
    /// In SwiftUI's top-left space.
    var shape: CGRect = .zero

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        let flipped = CGPoint(x: local.x, y: isFlipped ? local.y : bounds.height - local.y)
        guard shape.insetBy(dx: -4, dy: -4).contains(flipped) else { return nil }
        return super.hitTest(point)
    }
}

private extension CGRect {
    var area: CGFloat { isNull ? 0 : width * height }
}
