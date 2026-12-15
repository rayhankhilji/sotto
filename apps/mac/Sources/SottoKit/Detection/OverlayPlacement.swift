import Foundation

/// Where the pill goes (DIRECTION-v3 §1 "Position"): beside the text it will type into. All rects are in
/// Cocoa screen coordinates (origin bottom-left) except `grow`, which works in the panel's SwiftUI space
/// (origin top-left).
public enum OverlayPlacement {
    /// Between the pill and the text it sits beside.
    public static let gap = 12.0
    /// Inside the frontmost window's bottom-left corner when there is no text frame.
    public static let windowInset = 16.0
    /// Kept clear of the screen's edges.
    public static let screenInset = 8.0

    /// The pill's frame: 12 pt left of the caret (or the focused element), bottom-aligned with it; else 16 pt
    /// inside the frontmost window's bottom-left corner; else bottom-left of the screen's centre. Always on
    /// `screen` (a visible frame).
    public static func pill(size: CGSize, caret: CGRect?, focused: CGRect?, window: CGRect?, screen: CGRect) -> CGRect {
        let usable = { (r: CGRect?) -> CGRect? in
            guard let r, !r.isNull, r.width >= 0, r.height > 0, r.intersects(screen) else { return nil }
            return r
        }
        let origin: CGPoint
        if let text = usable(caret) ?? usable(focused) {
            origin = CGPoint(x: text.minX - gap - size.width, y: text.minY)
        } else if let window = usable(window) {
            origin = CGPoint(x: window.minX + windowInset, y: window.minY + windowInset)
        } else {
            origin = CGPoint(x: screen.midX - screen.width / 4, y: screen.minY + 24)
        }
        return clamp(CGRect(origin: origin, size: size), in: screen.insetBy(dx: screenInset, dy: screenInset))
    }

    /// The fixed panel's frame: the pill sits `margin` in from its bottom-left, so every card grown from the
    /// pill has room above and to the right; near a screen edge the panel slides back on screen instead.
    public static func panel(size: CGSize, around pill: CGRect, margin: Double, screen: CGRect) -> CGRect {
        clamp(CGRect(x: pill.minX - margin, y: pill.minY - margin, width: size.width, height: size.height), in: screen)
    }

    /// Where a shape of `width` and up to `maxHeight` grows from the pill inside the panel (SwiftUI space):
    /// its leading edge and bottom stay on the pill's unless that would leave the panel.
    public static func grow(width: Double, maxHeight: Double, from pill: CGRect, panel: CGSize, margin: Double)
        -> (leading: Double, bottom: Double) {
        (min(pill.minX, panel.width - margin - width), max(pill.maxY, min(margin + maxHeight, panel.height - margin)))
    }

    /// The panel-local pill rect in SwiftUI space.
    public static func local(_ pill: CGRect, in panel: CGRect) -> CGRect {
        CGRect(x: pill.minX - panel.minX, y: panel.maxY - pill.maxY, width: pill.width, height: pill.height)
    }

    /// AX reports frames from the primary screen's top-left; Cocoa counts from its bottom-left.
    public static func cocoa(fromAX r: CGRect, primaryHeight: Double) -> CGRect {
        CGRect(x: r.minX, y: primaryHeight - r.minY - r.height, width: r.width, height: r.height)
    }

    static func clamp(_ r: CGRect, in bounds: CGRect) -> CGRect {
        let x = min(max(r.minX, bounds.minX), max(bounds.minX, bounds.maxX - r.width))
        let y = min(max(r.minY, bounds.minY), max(bounds.minY, bounds.maxY - r.height))
        return CGRect(x: x, y: y, width: r.width, height: r.height)
    }
}
