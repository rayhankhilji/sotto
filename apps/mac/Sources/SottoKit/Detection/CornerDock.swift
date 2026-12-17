import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// A corner of a screen's visible frame (below the menu bar, beside the Dock).
public enum ScreenCorner: String, Codable, Sendable, CaseIterable {
    case bottomLeft, bottomRight, topLeft, topRight

    public var isLeft: Bool { self == .bottomLeft || self == .topLeft }
    public var isBottom: Bool { self == .bottomLeft || self == .bottomRight }

    /// What VoiceOver and the menu call it.
    public var title: String {
        switch self {
        case .bottomLeft: "Bottom left"
        case .bottomRight: "Bottom right"
        case .topLeft: "Top left"
        case .topRight: "Top right"
        }
    }
}

/// The corner icon: Sotto's mark in a black tab flush with two screen edges, its one free corner rounded (the
/// corner facing the middle of the screen). It starts bottom left; dragged, it follows the pointer and on release
/// docks in the nearest corner of the screen it was dropped on. It is never left anywhere but a corner. All rects
/// are Cocoa screen coordinates (origin bottom-left).
public enum CornerDock {
    /// The tab, square; flush with both edges of its corner.
    public static let size = CGSize(width: 44, height: 44)
    /// The rounded free corner. The two corners on the screen's edges stay square, like a window snapped to a
    /// corner.
    public static let innerRadius = 16.0
    /// While dragged it's a floating chip: every corner rounded by this.
    public static let floatingRadius = 12.0
    /// A press that moves less than this is a click, not a drag.
    public static let dragThreshold = 4.0

    /// The tab's frame docked in `corner` of `visible` (a screen's visible frame): flush with both edges.
    public static func frame(_ corner: ScreenCorner, in visible: CGRect, size: CGSize = size) -> CGRect {
        let x = corner.isLeft ? visible.minX : visible.maxX - size.width
        let y = corner.isBottom ? visible.minY : visible.maxY - size.height
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    /// The corner whose quadrant holds `point`. A point dead in the middle goes bottom left (the home corner).
    public static func nearest(to point: CGPoint, in visible: CGRect) -> ScreenCorner {
        let left = point.x <= visible.midX
        let bottom = point.y <= visible.midY
        switch (left, bottom) {
        case (true, true): return .bottomLeft
        case (false, true): return .bottomRight
        case (true, false): return .topLeft
        case (false, false): return .topRight
        }
    }

    /// The screen a drop at `point` belongs to: the one containing it, else the nearest by distance to its frame
    /// (a drop past the edge of the desktop). Nil only when there are no screens.
    public static func screen(for point: CGPoint, frames: [CGRect]) -> Int? {
        if let i = frames.firstIndex(where: { $0.contains(point) }) { return i }
        return frames.indices.min { distance(point, frames[$0]) < distance(point, frames[$1]) }
    }

    /// Where a drop lands: the screen under the tab's centre and that screen's nearest corner. `frames` decide the
    /// screen (the full frames, so a drop on the menu bar or Dock still counts); `visible` are the same screens'
    /// visible frames, which decide the corner and the docked frame.
    public static func dock(dropCenter: CGPoint, frames: [CGRect], visible: [CGRect]) -> (screen: Int, corner: ScreenCorner, frame: CGRect)? {
        guard frames.count == visible.count, let i = screen(for: dropCenter, frames: frames) else { return nil }
        let corner = nearest(to: dropCenter, in: visible[i])
        return (i, corner, frame(corner, in: visible[i]))
    }

    /// The docked frame after the screens change (a display unplugged, the Dock moved or hidden): the saved
    /// corner on the saved screen when it's still there, else the same corner on the first screen. Nil without
    /// screens.
    public static func redock(corner: ScreenCorner, screenID: String?, screens: [(id: String, visible: CGRect)]) -> (screenID: String, frame: CGRect)? {
        guard let target = screens.first(where: { $0.id == screenID }) ?? screens.first else { return nil }
        return (target.id, frame(corner, in: target.visible))
    }

    /// True once a press has moved far enough to be a drag.
    public static func isDrag(from start: CGPoint, to point: CGPoint) -> Bool {
        hypot(point.x - start.x, point.y - start.y) >= dragThreshold
    }

    /// The tab's origin while dragged: under the pointer at the offset where it was grabbed, kept on the union of
    /// the screens so it can't be lost off the desktop.
    public static func dragOrigin(pointer: CGPoint, grab: CGPoint, desktop: CGRect, size: CGSize = size) -> CGPoint {
        let x = min(max(pointer.x - grab.x, desktop.minX), desktop.maxX - size.width)
        let y = min(max(pointer.y - grab.y, desktop.minY), desktop.maxY - size.height)
        return CGPoint(x: x, y: y)
    }

    private static func distance(_ p: CGPoint, _ r: CGRect) -> Double {
        let dx = max(r.minX - p.x, 0, p.x - r.maxX)
        let dy = max(r.minY - p.y, 0, p.y - r.maxY)
        return hypot(dx, dy)
    }
}

/// One press on the corner icon, from mouse-down to mouse-up: a click if it barely moved, else a drag that moves
/// the tab with the pointer and docks it on release. The panel feeds it screen points and applies what it returns.
public struct CornerDrag: Sendable {
    public enum Release: Equatable, Sendable {
        /// Pressed and let go in place.
        case click
        /// Dropped: dock here.
        case dock(screen: Int, corner: ScreenCorner, frame: CGRect)
        /// No press was in progress, or there are no screens.
        case none
    }

    public private(set) var dragging = false
    private var start: CGPoint?
    private var grab: CGPoint?

    public init() {}

    public mutating func press(at pointer: CGPoint, frame: CGRect) {
        start = pointer
        grab = CGPoint(x: pointer.x - frame.minX, y: pointer.y - frame.minY)
        dragging = false
    }

    /// The tab's new origin while dragging (nil until the press has moved far enough to be a drag).
    public mutating func move(to pointer: CGPoint, desktop: CGRect) -> CGPoint? {
        guard let start, let grab else { return nil }
        if !dragging {
            guard CornerDock.isDrag(from: start, to: pointer) else { return nil }
            dragging = true
        }
        return CornerDock.dragOrigin(pointer: pointer, grab: grab, desktop: desktop)
    }

    /// Ends the press. `frame` is where the tab is now; a drag docks by its centre.
    public mutating func release(frame: CGRect, frames: [CGRect], visible: [CGRect]) -> Release {
        defer { start = nil; grab = nil; dragging = false }
        guard start != nil else { return .none }
        guard dragging else { return .click }
        guard let d = CornerDock.dock(dropCenter: CGPoint(x: frame.midX, y: frame.midY), frames: frames, visible: visible) else { return .none }
        return .dock(screen: d.screen, corner: d.corner, frame: d.frame)
    }
}

/// What the corner icon shows. `setup` is the empty state (Sotto can't work yet: a permission or model is
/// missing), `working` the loading state (transcribing or compiling), `failed` the error state.
public enum CornerBadgeState: Equatable, Sendable {
    case idle
    case setup(String)
    case listening
    case working
    case failed(String)

    /// The tooltip and VoiceOver label.
    public var help: String {
        switch self {
        case .idle: "Sotto. Hold your talk key to speak. Drag to another corner."
        case .setup(let why): why
        case .listening: "Sotto is listening"
        case .working: "Sotto is writing your prompt"
        case .failed(let message): message
        }
    }

    /// The state for a session phase. `missing` names what stops Sotto working (a permission, a model), or nil.
    public static func from(phase: DictationSession.Phase, missing: String?) -> CornerBadgeState {
        switch phase {
        case .listening: return .listening
        case .transcribing, .compiling: return .working
        case .failed(let f): return .failed(f.error.title)
        case .idle, .cancelled, .question, .ready, .inserted:
            if let missing { return .setup(missing) }
            return .idle
        }
    }
}
