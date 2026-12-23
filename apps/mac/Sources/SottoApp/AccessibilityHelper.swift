import AppKit
import ApplicationServices
import SottoKit
import SottoUI
import SwiftUI

/// The drag helper (ONBOARDING.md §3.4, as Rectangle and Raycast do it): while onboarding waits for
/// Accessibility, a small borderless panel floats 16 pt below System Settings' window (above it when there's no
/// room) with Sotto's icon as a drag source, so dropping it in the list adds Sotto. It follows the window by its
/// bounds from the window list, which needs no permission, and closes once Sotto is trusted, when onboarding
/// moves on, or from its own close button. It never takes key.
@MainActor
final class AccessibilityHelper {
    private var panel: NSPanel?
    private var follow: Timer?

    static let size = CGSize(width: Tokens.Layout.onboardingHelperWidth, height: 72)
    static let gap: CGFloat = 16
    static let settingsBundleId = "com.apple.systempreferences"

    func show() {
        let panel = self.panel ?? make()
        self.panel = panel
        place(panel)
        follow?.invalidate()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        follow = timer
    }

    func close() {
        follow?.invalidate()
        follow = nil
        panel?.orderOut(nil)
    }

    private func tick() {
        guard let panel else { return }
        if AXIsProcessTrusted() {
            close()
            return
        }
        place(panel)
    }

    /// Beside System Settings' frontmost window; hidden while it has none on screen.
    private func place(_ panel: NSPanel) {
        guard let frame = Self.settingsWindowFrame() else {
            panel.orderOut(nil)
            return
        }
        let size = Self.size
        let visible = (NSScreen.screens.first { $0.frame.intersects(frame) } ?? NSScreen.main)?.visibleFrame ?? frame
        var origin = CGPoint(x: frame.minX, y: frame.minY - Self.gap - size.height)
        if origin.y < visible.minY { origin.y = frame.maxY + Self.gap }
        origin.x = min(max(origin.x, visible.minX + Self.gap), visible.maxX - size.width - Self.gap)
        origin.y = min(max(origin.y, visible.minY), visible.maxY - size.height)
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    /// System Settings' frontmost normal window, in AppKit's bottom-left screen coordinates.
    static func settingsWindowFrame() -> CGRect? {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: settingsBundleId).first?.processIdentifier,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        // The window list's origin is the top left of the primary display.
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        for info in list {
            guard (info[kCGWindowOwnerPID as String] as? Int32) == pid,
                  (info[kCGWindowLayer as String] as? Int) == 0,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  rect.width > 200, rect.height > 200
            else { continue }
            return CGRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height)
        }
        return nil
    }

    private func make() -> NSPanel {
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: Self.size), styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: AccessibilityHelperView { [weak self] in self?.close() })
        return panel
    }
}

/// The helper's face: the app icon to drag, what to do with it, and a close button.
struct AccessibilityHelperView: View {
    let close: () -> Void

    var body: some View {
        HStack(spacing: Theme.Space.pt12) {
            BundleDragSource()
                .frame(width: 48, height: 48)
                .help("Drag Sotto into the Accessibility list")
            VStack(alignment: .leading, spacing: Theme.Space.pt2) {
                Text("Drag Sotto into the list").textStyle(.title).foregroundStyle(Theme.text).lineLimit(1)
                Text("Then switch it on.").textStyle(.meta).foregroundStyle(Theme.textSecondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.Space.pt12)
        .frame(width: AccessibilityHelper.size.width, height: AccessibilityHelper.size.height)
        .background(Theme.raised, in: Theme.shape(Theme.Radius.md))
        .hairline(Theme.Radius.md, color: Theme.lineRaised)
        .overlay(alignment: .topTrailing) {
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(Theme.font(.caption, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
            .padding(Theme.Space.pt8)
        }
    }
}

/// Sotto's icon as a drag source: the app bundle's file URL, which the Accessibility list accepts.
struct BundleDragSource: NSViewRepresentable {
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) {}

    final class DragView: NSView, NSDraggingSource {
        private var icon: NSImage { NSApp.applicationIconImage ?? NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath) }

        override func draw(_ dirtyRect: NSRect) {
            icon.draw(in: bounds)
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        // Taking the press is what lets the drag that follows reach this view.
        override func mouseDown(with event: NSEvent) {}

        override func mouseDragged(with event: NSEvent) {
            let item = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL)
            item.setDraggingFrame(bounds, contents: icon)
            _ = beginDraggingSession(with: [item], event: event, source: self)
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            .copy
        }
    }
}
