import Observation
import SottoKit
import SwiftUI

/// What the corner icon draws. The app owns one, docks it (`CornerDockPanel`) and mirrors the session into it.
@MainActor @Observable
public final class CornerBadgeModel {
    public var state: CornerBadgeState = .idle
    /// Where it's docked; its free corner (the one facing the screen's middle) is the rounded one.
    public var corner: ScreenCorner = .bottomLeft
    /// Following the pointer: a floating chip, every corner rounded, until it docks.
    public var dragging = false
    /// The voice's smoothed level while listening, 0…1.
    public var level = 0.0
    public var hovering = false

    public init() {}
}

/// Sotto's mark in a black tab (the overlay's surface) docked in a screen corner, like a window snapped there: square on the two screen
/// edges, rounded on the corner that faces the middle. Black in light and dark, like the overlay.
public struct CornerBadge: View {
    let model: CornerBadgeModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(model: CornerBadgeModel) { self.model = model }

    public static let size = CGSize(width: CornerDock.size.width, height: CornerDock.size.height)

    public var body: some View {
        let shape = CornerTab(corner: model.corner, floating: model.dragging)
        ZStack {
            shape.fill(Ink.surface)
            shape.strokeBorder(Ink.white(model.hovering || model.dragging ? 0.18 : 0.1), lineWidth: 1)
            mark
            if case .working = model.state { WorkingArc(reduceMotion: reduceMotion) }
            badgeDot
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .compositingGroup()
        .animation(Motion.settle(reduceMotion), value: model.dragging)
        .animation(Motion.settle(reduceMotion), value: model.corner)
        .animation(Motion.fade, value: model.state)
        .contentShape(shape)
        .help(model.state.help)
        .accessibilityElement()
        .accessibilityLabel(model.state.help)
        .accessibilityValue(model.corner.title)
        .accessibilityAddTraits(.isButton)
        .environment(\.colorScheme, .dark)
    }

    private var mark: some View {
        let listening = model.state == .listening
        let dim: Bool = { if case .setup = model.state { return true }; return false }()
        return SottoMark(color: Ink.white(dim ? 0.55 : 0.92), small: true)
            .frame(width: 20, height: 20)
            // The voice breathes the mark: up to 12% larger at full level. Reduce Motion keeps it still.
            .scaleEffect(listening && !reduceMotion ? 1 + 0.12 * min(max(model.level, 0), 1) : 1)
            .animation(.linear(duration: 0.05), value: model.level)
    }

    /// The empty state (set-up unfinished) adds a neutral dot, the error state a danger-coloured one. Both sit by the
    /// rounded corner, away from the screen edges.
    @ViewBuilder private var badgeDot: some View {
        let color: Color? = switch model.state {
        case .setup: Ink.secondary
        case .failed: Ink.danger
        default: nil
        }
        if let color {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
                .overlay(Circle().strokeBorder(Ink.surface, lineWidth: 1.5))
                .frame(maxWidth: .infinity, maxHeight: .infinity,
                       alignment: Alignment(horizontal: model.corner.isLeft ? .trailing : .leading,
                                            vertical: model.corner.isBottom ? .top : .bottom))
                .padding(9)
                .transition(.opacity)
        }
    }
}

/// The loading state: a quarter arc circling the mark. With Reduce Motion it stays still and pulses instead.
private struct WorkingArc: View {
    let reduceMotion: Bool

    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            Circle()
                .trim(from: 0, to: 0.28)
                .stroke(Ink.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .frame(width: 30, height: 30)
                .rotationEffect(.degrees(reduceMotion ? -90 : (t * 360).truncatingRemainder(dividingBy: 360)))
                .opacity(reduceMotion ? 0.55 + 0.35 * sin(t * 3) : 1)
        }
        .allowsHitTesting(false)
    }
}

/// A rectangle square on the corner's two screen edges and rounded on the free corner; floating (dragged), all
/// four corners round.
public struct CornerTab: InsettableShape {
    var corner: ScreenCorner
    var floating: Bool
    var inset: CGFloat = 0

    public init(corner: ScreenCorner, floating: Bool = false) {
        self.corner = corner
        self.floating = floating
    }

    public func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        if floating {
            return Path(roundedRect: r, cornerRadius: CornerDock.floatingRadius - inset, style: .continuous)
        }
        let free = max(CornerDock.innerRadius - inset, 0)
        // SwiftUI's space is top-left: a bottom-left dock rounds the top trailing corner, and so on.
        let radii = RectangleCornerRadii(topLeading: corner == .bottomRight ? free : 0,
                                         bottomLeading: corner == .topRight ? free : 0,
                                         bottomTrailing: corner == .topLeft ? free : 0,
                                         topTrailing: corner == .bottomLeft ? free : 0)
        return UnevenRoundedRectangle(cornerRadii: radii, style: .continuous).path(in: r)
    }

    public func inset(by amount: CGFloat) -> CornerTab {
        var s = self
        s.inset += amount
        return s
    }
}
