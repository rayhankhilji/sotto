import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The prompt coach's motion, in the overlay's Willow vocabulary (`OverlayMotion`, WILLOW-STUDY.md): the same glass,
/// the same rounded rectangle, timing curves only, nothing overshoots. A tiny pill appears in the corner while a
/// suggestion is written; it liquifies into a panel that grows from the pinned corner toward the middle of the
/// screen; typing again folds the panel back into the pill before it goes.
public enum CoachMotion {
    // MARK: Shape

    /// The tiny pill: the voice pill's height and radius, a little wider than square.
    public static let pillHeight = OverlayMotion.height
    public static let pillWidth = 56.0
    /// Held through every change, pill and panel alike: the shape stretches, its corners don't morph.
    public static let radius = OverlayMotion.radius
    public static let panelWidth = 380.0
    /// The narrowest the panel gets on a small screen, to stay clear of the voice overlay.
    public static let panelMinWidth = 300.0
    public static let panelMinHeight = 148.0
    public static let panelMaxHeight = 440.0
    /// From the corner's two screen edges, the same gap the voice pill keeps above the Dock.
    public static let inset = OverlayMotion.bottomGap
    /// Between the corner icon and the coach, when the icon is in the same corner.
    public static let iconGap = 8.0
    /// Kept clear around the voice overlay's card.
    public static let voiceClearance = 12.0

    // MARK: Thinking: the tiny pill

    /// A request still out after this long shows the pill.
    public static let thinkingDelay = 0.3
    /// A 34.5 square stretches to the pill's width…
    public static let pillGrow = OverlayMotion.expand
    /// …fading in (half-way at about 60 ms).
    public static let pillAppear = OverlayMotion.appear
    /// The activity cue, the voice pill's spinner, fades in after the pill has mostly formed.
    public static let cueDelay = 0.2
    public static let cueIn = OverlayMotion.spinnerIn

    // MARK: Ready: the pill liquifies into the panel

    /// Width and height grow from the pinned corner on (0, 0, 0.3, 1), the radius held.
    public static let liquify = TimingCurve(0, 0, 0.3, 1, duration: 0.8)
    /// The content arrives 37.5 % into the liquify…
    public static let contentDelay = 0.3
    /// …fading in and scaling from 0.98.
    public static let contentIn = OverlayMotion.cardContent
    public static let contentScale = OverlayMotion.contentScale
    /// The panel's height following its content (the prompt streaming in) uses the liquify curve too.

    // MARK: Typing again: back into the pill, then gone

    public static let contentOut = OverlayMotion.contentOut
    /// The panel narrows back to the pill on the dismiss curve, 140 ms after the content starts to go…
    public static let solidifyDelay = OverlayMotion.shrinkDelay
    public static let solidify = OverlayMotion.shrink
    /// …and once it's nearly there, the pill collapses to a point and fades, as the voice pill does.
    public static let pillOutDelay = 0.56
    public static let pillCollapse = OverlayMotion.collapse
    public static let pillFade = OverlayMotion.collapseFade

    // MARK: Esc, focus elsewhere, after a swap: the card's dismiss

    public static let shrinkDelay = OverlayMotion.shrinkDelay
    public static let shrink = OverlayMotion.shrink
    public static let shrinkFadeDelay = OverlayMotion.shrinkFadeDelay
    public static let shrinkFade = OverlayMotion.shrinkFade

    // MARK: Swapped

    /// The check draws in, then holds before the panel goes (`PromptCoach.Rules.swappedHold`).
    public static let checkIn = OverlayMotion.cardContent

    // MARK: Derived

    /// The content's arrival as a share of the liquify.
    public static var contentShare: Double { contentDelay / liquify.duration }
    /// From the result to the panel readable.
    public static var panelReadable: Double { contentDelay + contentIn.duration }
    /// From typing again to nothing on screen.
    public static var foldGone: Double { pillOutDelay + max(pillCollapse.duration, pillFade.duration) }
    /// From Esc to nothing on screen.
    public static var dismissGone: Double { OverlayMotion.cardGone }
    /// The longest exit: the panel's window stays up this long after it starts.
    public static var longestExit: Double { max(foldGone, dismissGone) }

    /// The shape's size `t` seconds into a liquify from `from` to `to`.
    public static func liquifying(from: CGSize, to: CGSize, at t: Double) -> CGSize {
        let p = liquify.progress(at: t)
        return CGSize(width: from.width + (to.width - from.width) * p, height: from.height + (to.height - from.height) * p)
    }

    /// The content's opacity `t` seconds into a liquify: nothing until `contentDelay`, then the `contentIn` curve.
    public static func contentOpacity(at t: Double) -> Double {
        t < contentDelay ? 0 : contentIn.progress(at: t - contentDelay)
    }

    /// The panel's height for content `content` tall, within `limit`.
    public static func panelHeight(content: Double, limit: Double) -> Double {
        min(max(panelMinHeight, content), max(panelMinHeight, limit))
    }

    public static var pill: CGSize { CGSize(width: pillWidth, height: pillHeight) }
    public static var square: CGSize { CGSize(width: pillHeight, height: pillHeight) }
}

/// Where the coach sits: in the corner the corner icon uses (`AppSettings.cornerIcon.corner`, bottom left until the
/// icon is dragged), whether or not the icon is shown, and clear of the voice overlay at the bottom centre. All
/// rects are Cocoa screen coordinates (origin bottom-left).
public enum CoachPlacement {
    public struct Layout: Sendable, Equatable {
        public var corner: ScreenCorner
        /// The shape's pinned corner: every size grows from here toward the middle of the screen.
        public var anchor: CGPoint
        /// The largest the panel may be here.
        public var maxSize: CGSize

        /// The shape's frame at `size`.
        public func frame(_ size: CGSize) -> CGRect {
            CGRect(x: corner.isLeft ? anchor.x : anchor.x - size.width, y: corner.isBottom ? anchor.y : anchor.y - size.height,
                   width: size.width, height: size.height)
        }

        /// The coach's window: the largest panel, pinned at the anchor. It never moves or resizes while shown.
        public var window: CGRect { frame(maxSize) }
    }

    /// - Parameters:
    ///   - visible: the screen's visible frame (below the menu bar, beside the Dock).
    ///   - iconShown: the corner icon is docked in this corner of this screen; the coach sits beside it, along
    ///     the screen's side edge, instead of under it.
    public static func layout(corner: ScreenCorner, visible: CGRect, iconShown: Bool) -> Layout {
        let inset = CoachMotion.inset
        let x = corner.isLeft ? visible.minX + inset : visible.maxX - inset
        let fromEdge = iconShown ? CornerDock.size.height + CoachMotion.iconGap : inset
        let y = corner.isBottom ? visible.minY + fromEdge : visible.maxY - fromEdge
        var layout = Layout(corner: corner, anchor: CGPoint(x: x, y: y),
                            maxSize: CGSize(width: CoachMotion.panelWidth, height: min(CoachMotion.panelMaxHeight, visible.height * 0.5)))
        let voice = voiceZone(visible).insetBy(dx: -CoachMotion.voiceClearance, dy: -CoachMotion.voiceClearance)
        guard layout.window.intersects(voice) else { return layout }
        // Narrower, so it ends before the voice overlay's column…
        // A point short of it, so the two never share an edge.
        let room = (corner.isLeft ? voice.minX - x : x - voice.maxX) - 1
        layout.maxSize.width = max(CoachMotion.panelMinWidth, min(CoachMotion.panelWidth, room))
        // …and from a top corner, shorter, so it ends above the card.
        if layout.window.intersects(voice), !corner.isBottom {
            layout.maxSize.height = max(CoachMotion.panelMinHeight, min(layout.maxSize.height, y - voice.maxY))
        }
        return layout
    }

    /// Where the voice pill and card can be: the card's column at the bottom centre, from the gap above the Dock to
    /// its tallest.
    public static func voiceZone(_ visible: CGRect) -> CGRect {
        let width = OverlayMotion.cardWidth
        return CGRect(x: visible.midX - width / 2, y: visible.minY + OverlayMotion.bottomGap, width: width,
                      height: OverlayMotion.cardMaxHeight(visibleHeight: visible.height))
    }
}
