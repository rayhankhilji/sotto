import AppKit
import SottoUI
import SwiftUI

/// The overlay's window (SPEC §1): a non-activating floating panel, centred on the screen with the
/// frontmost window, its card's bottom 40 pt above the Dock. It becomes key only while a card shows, so
/// it never takes focus while the user is talking.
@MainActor
final class OverlayPanel: NSPanel {
    private var host: NSHostingView<OverlayRoot>?
    private var size = CGSize(width: 600, height: 120)
    private var screenFrame: CGRect?
    private var shrink: Task<Void, Never>?
    private var hide: Task<Void, Never>?
    /// Whether the panel may become key (a card is showing).
    var acceptsKey = false

    init(model: OverlayModel) {
        super.init(contentRect: CGRect(x: 0, y: 0, width: 600, height: 120), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false // SwiftUI draws the token shadow
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = false
        isMovable = false
        animationBehavior = .none
        let host = NSHostingView(rootView: OverlayRoot(model: model) { [weak self] size in self?.contentSizeChanged(size) })
        host.sizingOptions = []
        contentView = host
        self.host = host
    }

    override var canBecomeKey: Bool { acceptsKey }
    override var canBecomeMain: Bool { false }

    /// Shows the panel. `key` makes it the key window so card shortcuts, arrows and Tab reach it.
    func present(key: Bool, near windowFrame: CGRect?) {
        hide?.cancel()
        hide = nil
        if !isVisible {
            screenFrame = Self.screen(for: windowFrame)?.visibleFrame
            alphaValue = 1
            place()
            orderFrontRegardless()
        }
        acceptsKey = key
        if key, !isKeyWindow { makeKey() }
    }

    /// Gives keyboard focus back (before pasting into the target app) but stays on screen.
    func relinquishKey() {
        guard isKeyWindow else {
            acceptsKey = false
            return
        }
        acceptsKey = false
        orderOut(nil)
        orderFrontRegardless()
    }

    /// Fades out after the card's own exit (`Duration.fast`).
    func dismiss() {
        // Give keyboard focus back now, not when the fade ends: until then the panel would stay key and
        // the card's key handler would swallow what the user types into their app.
        relinquishKey()
        guard isVisible, hide == nil else { return }
        hide = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(SottoTokens.Duration.fast * 1000)))
            guard let self, !Task.isCancelled else { return }
            NSAnimationContext.current.duration = SottoTokens.Duration.fast
            self.animator().alphaValue = 0
            try? await Task.sleep(for: .milliseconds(Int(SottoTokens.Duration.fast * 1000)))
            guard !Task.isCancelled else {
                self.alphaValue = 1
                return
            }
            self.orderOut(nil)
            self.hide = nil
        }
    }

    /// The SwiftUI root reports its size; grow at once (the card animates upward inside), shrink after the
    /// card's own resize animation so nothing is clipped mid-flight.
    private func contentSizeChanged(_ new: CGSize) {
        guard new.width > 0, new.height > 0 else { return }
        shrink?.cancel()
        if new.height >= size.height || new.width != size.width {
            size = new
            place()
        } else {
            shrink = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(Int(SottoTokens.Duration.base * 1000) + 20))
                guard let self, !Task.isCancelled else { return }
                self.size = new
                self.place()
            }
        }
    }

    private func place() {
        guard let visible = screenFrame ?? NSScreen.main?.visibleFrame else { return }
        let frame = CGRect(x: (visible.midX - size.width / 2).rounded(), y: visible.minY, width: size.width, height: size.height)
        setFrame(frame, display: true)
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

private extension CGRect {
    var area: CGFloat { isNull ? 0 : width * height }
}
