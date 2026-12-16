import AppKit
import SottoKit
import SwiftUI

/// Direction v4 "Measured" (design/DIRECTION-v4.md): every colour, radius, gap and type size in the window
/// comes from `Tokens` (SottoKit/Theme/Tokens.generated.swift, generated from design/tokens.json) through
/// here, and `TokenLintTests` fails on any literal outside `Theme/`. Depth comes only from surface steps, one
/// hairline and spacing: no glow, gradient wash, coloured shadow or display font.
public enum Theme {
    private typealias C = Tokens.Colors

    // MARK: Surfaces (§1). The hierarchy is fixed: base < panel < raised < control < selected.

    /// The window, the sidebar, and recessed wells inside the panel (the set-up strip).
    public static let base = C.bgBase.color
    /// The content panel and flat cards that only have a hairline.
    public static let panel = C.bgPanel.color
    /// Raised cards: set-up cards, menus, popovers.
    public static let raised = C.bgRaised.color
    /// Keycaps, icon buttons, segmented controls, and an image slot that has no photograph yet.
    public static let control = C.bgControl.color
    /// The selected sidebar row and segment.
    public static let selected = C.bgSelected.color
    /// A hovered row.
    public static let hover = C.bgHover.color
    /// The one hairline (`Theme.hairline` wide): panel edge, card edges, dividers.
    public static let line = C.line.color
    /// The edge of a raised card.
    public static let lineRaised = C.lineRaised.color

    // MARK: Text

    /// Titles, body, values, nav.
    public static let text = C.textPrimary.color
    /// Labels, units, previews, descriptions, placeholders.
    public static let textSecondary = C.textSecondary.color
    /// Times, day headers, meta lines.
    public static let textTertiary = C.textTertiary.color

    // MARK: The one accent (§2): the primary action, progress, the set-up check, focus rings, the added-term
    // underline. Never a background, heading or decoration. Provisional while `Tokens.accentIsProvisional`.

    public static let accent = C.accent.color
    /// Text on the accent: white, at 4.5:1 or better.
    public static let onAccent = C.onAccent.color

    // MARK: Status roles v4 has no tokens for yet (asked of design in docs/status/mac.md): failures, a status
    // dot that is on, the sheet's dimming. The v3 values, until they land.

    public static let danger = pair(light: .init(0.745, 0.2, 0.157), dark: .init(1, 0.451, 0.4))
    public static let dangerTint = pair(light: .init(0.745, 0.2, 0.157, 0.102), dark: .init(1, 0.451, 0.4, 0.122))
    public static let success = pair(light: .init(0.141, 0.541, 0.239), dark: .init(0.188, 0.82, 0.345))
    public static let successTint = pair(light: .init(0.086, 0.467, 0.29, 0.102), dark: .init(0.298, 0.839, 0.561, 0.122))
    public static let scrim = pair(light: .init(0, 0, 0, 0.2), dark: .init(0, 0, 0, 0.702))

    /// The hairline: `Tokens.Stroke.hairline` (0.5 pt, one pixel on Retina), never thinner than one device pixel.
    public static var hairline: CGFloat {
        let scale: CGFloat = NSScreen.main?.backingScaleFactor ?? 2
        return max(CGFloat(Tokens.Stroke.hairline), 1 / max(1, scale))
    }

    // MARK: Radii (§3), spacing (§4) and window measures, straight from the tokens.

    /// xs 6 (chips, keycap inners), sm 10 (rows, icon buttons), md 14 (cards), lg 20 (panel, sheet, wells),
    /// and the concentric rule `nested(in:inset:)`: `outer − inset`, never below xs.
    public typealias Radius = Tokens.Radius
    /// The 4 pt grid: pt2 … pt48. Nothing else.
    public typealias Space = Tokens.Space
    /// Every §4 measure: sidebar, panel, sections, cards, the set-up well, History, icons, sheet.
    public typealias Layout = Tokens.Layout

    /// A continuous-corner rectangle at one of the radii.
    public static func shape(_ radius: CGFloat) -> RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }

    // MARK: Type (§5): SF Pro only, one scale, tabular figures everywhere.

    public enum Style: CaseIterable, Sendable {
        /// 20/26 medium: the page headline.
        case headline
        /// 24/28 regular: stat numbers.
        case value
        /// 15/20 medium: section, card and sheet titles.
        case title
        /// 14/20 regular: nav, rows, body.
        case body
        /// 13/18 regular: stat labels, units, descriptions, previews.
        case label
        /// 12/16 regular: meta lines, day headers.
        case meta
        /// 11/14 medium: times, keycaps, chip text.
        case caption

        public var token: Tokens.TextStyle {
            switch self {
            case .headline: Tokens.Typography.headline
            case .value: Tokens.Typography.value
            case .title: Tokens.Typography.title
            case .body: Tokens.Typography.body
            case .label: Tokens.Typography.label
            case .meta: Tokens.Typography.meta
            case .caption: Tokens.Typography.caption
            }
        }
    }

    /// A style's font. `weight` emphasises within a style (a medium label on a button); it never changes size.
    public static func font(_ style: Style, weight: Font.Weight? = nil) -> Font {
        style.token.font(weight: weight)
    }

    /// SF Mono at a style's size: code, and keycaps that show code. `Tokens.Typography.code` for code blocks.
    public static func code(_ style: Style, weight: Font.Weight? = nil) -> Font {
        .system(size: style.token.size, weight: weight ?? style.token.fontWeight, design: .monospaced)
    }

    /// The extra leading that brings a style to its line height.
    public static func leading(_ style: Style) -> CGFloat { max(0, style.token.lineSpacing) }
}

// MARK: SwiftUI and AppKit forms of the plain token values.

extension Tokens.RGBA {
    public var nsColor: NSColor {
        NSColor(srgbRed: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: CGFloat(alpha))
    }

    public var color: Color { Color(nsColor: nsColor) }
}

extension Tokens.ColorPair {
    /// Resolves per appearance, so it follows the system and per-window overrides.
    public var nsColor: NSColor { Theme.dynamic(light: light, dark: dark) }

    public var color: Color { Color(nsColor: nsColor) }
}

extension Theme {
    /// An appearance-following colour from two token values.
    static func dynamic(light: Tokens.RGBA, dark: Tokens.RGBA) -> NSColor {
        let light = light.nsColor, dark = dark.nsColor
        return NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        }
    }

    static func pair(light: Tokens.RGBA, dark: Tokens.RGBA) -> Color { Color(nsColor: dynamic(light: light, dark: dark)) }
}

extension Tokens.TextStyle {
    public var fontWeight: Font.Weight {
        switch weight {
        case ..<350: .light
        case ..<450: .regular
        case ..<550: .medium
        case ..<650: .semibold
        default: .bold
        }
    }

    /// SF Pro (Text or Display by size, which the system font picks itself) or SF Mono, tabular figures.
    public func font(weight: Font.Weight? = nil) -> Font {
        .system(size: size, weight: weight ?? fontWeight, design: face == .mono ? .monospaced : .default).monospacedDigit()
    }
}

extension Tokens.SpringParams {
    public var animation: Animation { .spring(duration: duration, bounce: bounce) }
}

extension View {
    /// Sets text in one of the type styles: its font and its line height.
    public func textStyle(_ style: Theme.Style, weight: Font.Weight? = nil) -> some View {
        font(Theme.font(style, weight: weight)).lineSpacing(Theme.leading(style))
    }

    /// A one-device-pixel hairline around a continuous-corner shape of `radius`.
    public func hairline(_ radius: CGFloat, color: Color = Theme.line) -> some View {
        overlay(Theme.shape(radius).strokeBorder(color, lineWidth: Theme.hairline).allowsHitTesting(false))
    }

    /// A card on a darker surface: its fill and one hairline, in one continuous shape.
    public func surface(_ fill: Color = Theme.raised, radius: CGFloat = Theme.Radius.md, edge: Color = Theme.lineRaised) -> some View {
        background(fill, in: Theme.shape(radius)).hairline(radius, color: edge)
    }
}

public struct Keycap: View {
    let key: String
    public init(_ key: String) { self.key = key }

    public var body: some View {
        Text(key)
            .font(Theme.font(.caption))
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, Theme.Space.pt4)
            .frame(minWidth: 20, minHeight: 18, maxHeight: 18)
            .surface(Theme.control, radius: Theme.Radius.xs, edge: Theme.line)
            .accessibilityHidden(true)
    }
}

/// The three button styles (§2): primary is the accent capsule with white text, 32 tall, one per screen;
/// secondary a `control` capsule; tertiary text only, medium.
public struct SottoButtonStyle: ButtonStyle {
    public enum Kind { case primary, secondary, tertiary }
    let kind: Kind
    var fullWidth = false
    public init(_ kind: Kind = .secondary, fullWidth: Bool = false) {
        self.kind = kind
        self.fullWidth = fullWidth
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.font(.label, weight: .medium))
            .lineLimit(1)
            .padding(.horizontal, kind == .tertiary ? 0 : Theme.Space.pt16)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .frame(height: Theme.Layout.control)
            .foregroundStyle(kind == .primary ? Theme.onAccent : Theme.text)
            .background {
                switch kind {
                case .primary: Capsule().fill(Theme.accent)
                case .secondary: Capsule().fill(Theme.control)
                case .tertiary: EmptyView()
                }
            }
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

extension Path {
    /// Design's path data (`Logo`), mapped from its SVG units by `map`.
    init(logo d: String, map: (Logo.Point) -> CGPoint) {
        self.init()
        for segment in Logo.parse(d) {
            switch segment {
            case .move(let p): move(to: map(p))
            case .line(let p): addLine(to: map(p))
            case .quad(let p, let c): addQuadCurve(to: map(p), control: map(c))
            case .cubic(let p, let c1, let c2): addCurve(to: map(p), control1: map(c1), control2: map(c2))
            case .close: closeSubpath()
            }
        }
    }
}

/// Design's mark "Settle": a voice line that swings once and settles into a yellow point, on its 64-unit grid
/// (design/logo/mark-on-dark.svg). `small` is the heavier cut design draws for 16 and 32 px.
public struct SottoMark: View {
    var pointColor: Color
    var strokeColor: Color
    var small: Bool
    /// The point's scale (the listening level meter: 1.0 to 1.6).
    var pointScale: CGFloat
    var pointOpacity: Double

    public init(stroke: Color = Theme.text, point: Color = Theme.accent,
                small: Bool = false, pointScale: CGFloat = 1, pointOpacity: Double = 1) {
        self.strokeColor = stroke
        self.pointColor = point
        self.small = small
        self.pointScale = pointScale
        self.pointOpacity = pointOpacity
    }

    public var body: some View {
        Canvas { ctx, size in
            SottoMark.draw(in: &ctx, scale: min(size.width, size.height) / 64, origin: .zero, small: small,
                           stroke: strokeColor, point: pointColor, pointScale: pointScale, pointOpacity: pointOpacity)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    static func draw(in ctx: inout GraphicsContext, scale s: CGFloat, origin: CGPoint, small: Bool, stroke: Color,
                     point: Color, pointScale: CGFloat = 1, pointOpacity: Double = 1) {
        let line = Path(logo: Logo.line) { CGPoint(x: origin.x + $0.x * s, y: origin.y + $0.y * s) }
        let width = (small ? Logo.smallLineWidth : Logo.lineWidth) * s
        ctx.stroke(line, with: .color(stroke), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        let r = (small ? Logo.smallPointRadius : Logo.point.r) * s * pointScale
        let center = CGPoint(x: origin.x + Logo.point.x * s, y: origin.y + Logo.point.y * s)
        let dot = Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r))
        var pointCtx = ctx
        pointCtx.opacity = pointOpacity
        pointCtx.fill(dot, with: .color(point))
    }
}

/// The mark and the outlined lowercase wordmark (design/logo/lockup-on-dark.svg). The wordmark is drawn from
/// its outlines, never set in live type.
public struct Lockup: View {
    var height: CGFloat

    public init(height: CGFloat = 28) { self.height = height }

    public var body: some View {
        let text = Theme.text
        Canvas { ctx, size in
            let s = size.height / Logo.lockupSize.height
            SottoMark.draw(in: &ctx, scale: s, origin: .zero, small: false, stroke: text,
                           point: Theme.accent)
            let t = Logo.wordmarkTransform
            let word = Path(logo: Logo.wordmark) {
                CGPoint(x: (t.x + $0.x * t.scale) * s, y: (t.y + $0.y * t.scale) * s)
            }
            ctx.fill(word, with: .color(text))
        }
        .frame(width: height * Logo.lockupSize.width / Logo.lockupSize.height, height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sotto")
    }
}

/// A check that draws itself (DIRECTION-v3 §15): its stroke runs out on the appear spring when it appears.
/// Reduce Motion shows it drawn.
struct CheckMark: View {
    var color: Color
    var lineWidth: CGFloat = 2
    @State private var drawn = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        CheckShape(progress: reduceMotion ? 1 : drawn)
            .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            .onAppear { withAnimation(Tokens.Springs.appear.animation.delay(0.05)) { drawn = 1 } }
            .accessibilityHidden(true)
    }
}

/// The check's two strokes as one path, trimmed to `progress`.
struct CheckShape: Shape {
    var progress: Double
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.55))
        p.addLine(to: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        return p.trimmedPath(from: 0, to: progress)
    }
}
