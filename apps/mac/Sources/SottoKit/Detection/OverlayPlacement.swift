import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Where the pill goes (SPEC §1.1): beside the text it will type into. All rects are in
/// Cocoa screen coordinates (origin bottom-left) except `grow`, which works in the panel's SwiftUI space
/// (origin top-left).
public enum OverlayPlacement {
    /// Between the pill and the text it sits beside.
    public static let gap = 12.0
    /// Inside the frontmost window's bottom-left corner when there is no text frame.
    public static let windowInset = 16.0
    /// Kept clear of the screen's edges.
    public static let screenInset = 8.0

    /// A text view taller than this is a big editor: bottom-align with the caret line, not its bottom.
    public static let tallElement = 200.0

    /// The pill's frame (SPEC §1.1): 12 pt left of the focused element, bottom-aligned with it (with the
    /// caret line when the element is taller than 200 pt); else 16 pt inside the frontmost window's
    /// bottom-left corner; else bottom-left of the screen's centre. Always 8 pt inside `screen` (a
    /// visible frame).
    public static func pill(size: CGSize, caret: CGRect?, focused: CGRect?, window: CGRect?, screen: CGRect) -> CGRect {
        let usable = { (r: CGRect?) -> CGRect? in
            guard let r, !r.isNull, r.width >= 0, r.height > 0, r.intersects(screen) else { return nil }
            return r
        }
        let origin: CGPoint
        if let field = usable(focused) ?? usable(caret) {
            let line = field.height > tallElement ? usable(caret) : nil
            origin = CGPoint(x: field.minX - gap - size.width, y: (line ?? field).minY)
        } else if let window = usable(window) {
            origin = CGPoint(x: window.minX + windowInset, y: window.minY + windowInset)
        } else {
            origin = CGPoint(x: screen.midX - 220, y: screen.minY + 24)
        }
        return clamp(CGRect(origin: origin, size: size), in: screen.insetBy(dx: screenInset, dy: screenInset))
    }

    /// The fixed panel's frame: the pill sits `margin` in from its bottom-left, so every card grown from the
    /// pill has room above and to the right; near a screen edge the panel slides back on screen instead.
    public static func panel(size: CGSize, around pill: CGRect, margin: Double, screen: CGRect) -> CGRect {
        clamp(CGRect(x: pill.minX - margin, y: pill.minY - margin, width: size.width, height: size.height), in: screen)
    }

    /// Where a shape of `width` and up to `maxHeight` sits in the panel (SwiftUI space). It grows up and
    /// right from the pill's bottom-left; if the card wouldn't fit above, every shape in this presentation
    /// hangs down from the pill's top-left instead (`fromTop`), so the alignment never flips mid-morph. Its
    /// leading edge moves left by however much it would overflow the panel.
    public struct Growth: Equatable, Sendable {
        public var leading: Double
        /// The bottom edge (growing up) or the top edge (`fromTop`), from the panel's top.
        public var edge: Double
        public var fromTop: Bool
    }

    public static func grow(width: Double, cardHeight: Double, from pill: CGRect, panel: CGSize, margin: Double) -> Growth {
        let leading = max(margin, min(pill.minX, panel.width - margin - width))
        if pill.maxY - cardHeight >= margin { return Growth(leading: leading, edge: pill.maxY, fromTop: false) }
        return Growth(leading: leading, edge: min(pill.minY, max(margin, panel.height - margin - cardHeight)), fromTop: true)
    }

    /// The fixed panel's frame for the bottom-centre overlay (WILLOW-STUDY §1): centred on `screen` (a visible
    /// frame, so above the Dock), with the shape's bottom edge `gap` above the screen's bottom and `margin` above
    /// the panel's. Not clamped: the margin below can run under the Dock, where the panel is transparent.
    public static func bottomCentre(size: CGSize, screen: CGRect, gap: Double, margin: Double) -> CGRect {
        CGRect(x: screen.midX - size.width / 2, y: screen.minY + gap - margin, width: size.width, height: size.height)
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
