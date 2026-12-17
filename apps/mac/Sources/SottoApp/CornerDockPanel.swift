import AppKit
import QuartzCore
import SottoKit
import SottoUI
import SwiftUI

/// The corner icon's window: a 44 pt borderless non-activating panel, docked flush in a corner of a screen's
/// visible frame (`CornerDock`). Dragged, it follows the pointer as a floating chip; released, it docks in the
/// nearest corner of the screen it was dropped on and stays there. Screen changes (a display unplugged, the Dock
/// moved or hidden) re-dock it in its corner, so it never ends up anywhere but a corner. A click opens Sotto;
/// right-click offers the corners and Hide.
@MainActor
final class CornerDockPanel: NSPanel {
    struct Actions {
        /// A click (a press that didn't move): open Sotto, or onboarding while set-up is unfinished.
        var open: () -> Void = {}
        /// Docked somewhere new: save it.
        var docked: (ScreenCorner, String?) -> Void = { _, _ in }
        /// The menu's Hide.
        var hide: () -> Void = {}
    }

    let model: CornerBadgeModel
    var actions = Actions()
    private(set) var corner: ScreenCorner = .bottomLeft
    private(set) var screenID: String?
    private var observers: [NSObjectProtocol] = []

    init(model: CornerBadgeModel) {
        self.model = model
        super.init(contentRect: CGRect(origin: .zero, size: CornerDock.size), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        isFloatingPanel = true
        // Under the overlay (also .floating, ordered later) and over ordinary windows.
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false // on only while dragged (the chip lifts off the edge); a SwiftUI shadow would clip at 44 pt
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovable = false // moved by hand, so a drag can never leave it between corners
        animationBehavior = .none
        let host = CornerHostingView(rootView: CornerBadge(model: model))
        host.panel = self
        host.sizingOptions = []
        contentView = host
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Shows the icon docked in `corner` of the screen with `screenID` (the main screen when it's gone).
    func show(corner: ScreenCorner, screenID: String?) {
        self.corner = corner
        self.screenID = screenID
        redock(animated: false)
        orderFrontRegardless()
        if observers.isEmpty { observeScreens() }
    }

    func hideIcon() {
        orderOut(nil)
        for o in observers {
            NotificationCenter.default.removeObserver(o)
            NSWorkspace.shared.notificationCenter.removeObserver(o)
        }
        observers.removeAll()
    }

    /// Back into the saved corner of the saved screen, or the same corner of the main screen.
    func redock(animated: Bool) {
        let screens = Self.screens()
        guard let target = CornerDock.redock(corner: corner, screenID: screenID, screens: screens.map { ($0.id, $0.visible) }) else { return }
        model.corner = corner
        move(to: target.frame, animated: animated)
    }

    // MARK: Dragging

    private var drag = CornerDrag()

    fileprivate func pressed(at pointer: CGPoint) {
        drag.press(at: pointer, frame: frame)
    }

    fileprivate func dragged(to pointer: CGPoint) {
        let desktop = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        guard let origin = drag.move(to: pointer, desktop: desktop) else { return }
        if !model.dragging {
            model.dragging = true
            hasShadow = true
        }
        setFrameOrigin(origin)
        // The chip previews the corner it would dock in.
        let screens = Self.screens()
        if let drop = CornerDock.dock(dropCenter: CGPoint(x: frame.midX, y: frame.midY), frames: screens.map(\.frame),
                                      visible: screens.map(\.visible)) {
            model.corner = drop.corner
        }
    }

    fileprivate func released(at pointer: CGPoint) {
        let screens = Self.screens()
        let release = drag.release(frame: frame, frames: screens.map(\.frame), visible: screens.map(\.visible))
        let wasDragging = model.dragging
        model.dragging = false
        hasShadow = false
        switch release {
        case .click:
            actions.open()
        case .dock(let screen, let corner, let target):
            self.corner = corner
            screenID = screens[screen].id
            model.corner = corner
            move(to: target, animated: true)
            actions.docked(corner, screenID)
        case .none:
            if wasDragging { redock(animated: true) }
        }
    }

    fileprivate func menu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: "Open Sotto", action: #selector(menuOpen), keyEquivalent: "").target = self
        menu.addItem(.separator())
        for c in ScreenCorner.allCases {
            let item = NSMenuItem(title: c.title, action: #selector(menuCorner(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = c.rawValue
            item.state = c == corner ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Hide corner icon", action: #selector(menuHide), keyEquivalent: "").target = self
        return menu
    }

    @objc private func menuOpen() { actions.open() }

    @objc private func menuHide() { actions.hide() }

    @objc private func menuCorner(_ item: NSMenuItem) {
        guard let raw = item.representedObject as? String, let c = ScreenCorner(rawValue: raw) else { return }
        corner = c
        redock(animated: true)
        actions.docked(c, screenID)
    }

    // MARK: Placement

    private func move(to target: CGRect, animated: Bool) {
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            setFrame(target, display: true)
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.28
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            animator().setFrame(target, display: true)
        } completionHandler: { [weak self] in
            // Land exactly on the corner even if the animation was interrupted.
            MainActor.assumeIsolated { self?.setFrame(target, display: true) }
        }
    }

    private func observeScreens() {
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.redock(animated: false) }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification,
                                                                           object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.redock(animated: false) }
        })
    }

    /// Every screen: its display number (stable while it's connected), full frame and visible frame.
    private static func screens() -> [(id: String, frame: CGRect, visible: CGRect)] {
        NSScreen.screens.map { screen in
            let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            return (number?.stringValue ?? screen.localizedName, screen.frame, screen.visibleFrame)
        }
    }
}

/// Takes the panel's mouse: a press, a drag that moves it, a release that docks it or clicks; right-click for
/// the menu. Takes the first click, so it works without activating Sotto.
private final class CornerHostingView: NSHostingView<CornerBadge> {
    weak var panel: CornerDockPanel?
    private var tracking: NSTrackingArea?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) { panel?.pressed(at: NSEvent.mouseLocation) }

    override func mouseDragged(with event: NSEvent) { panel?.dragged(to: NSEvent.mouseLocation) }

    override func mouseUp(with event: NSEvent) { panel?.released(at: NSEvent.mouseLocation) }

    override func rightMouseDown(with event: NSEvent) {
        guard let menu = panel?.menu() else { return }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { panel?.model.hovering = true }

    override func mouseExited(with event: NSEvent) { panel?.model.hovering = false }
}
