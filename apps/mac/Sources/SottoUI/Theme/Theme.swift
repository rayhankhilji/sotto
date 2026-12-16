import AppKit
import CoreText
import SottoKit
import SwiftUI

/// Brand tokens as SwiftUI values. Chrome uses SF Pro at the token sizes; prompts use Spline Sans Mono.
public enum Theme {
    public typealias C = SottoTokens.Window
    public typealias T = SottoTokens.Typography
    public typealias S = SottoTokens.Space
    public typealias R = SottoTokens.Radius

    /// Registers the bundled Spline Sans Mono and Host Grotesk (Contents/Resources/Fonts). Returns false when the fonts
    /// aren't in the bundle (a `swift run` dev build); prompts then fall back to SF Mono.
    @discardableResult
    public static func registerFonts(in bundle: Bundle = .main) -> Bool {
        guard let dir = bundle.resourceURL?.appendingPathComponent("Fonts"),
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return false }
        let fonts = files.filter { ["ttf", "otf"].contains($0.pathExtension.lowercased()) }
        for url in fonts { CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) }
        monoAvailable = NSFontManager.shared.availableMembers(ofFontFamily: SottoTokens.FontFamily.mono) != nil
        displayAvailable = NSFontManager.shared.availableMembers(ofFontFamily: SottoTokens.FontFamily.ui) != nil
        return monoAvailable
    }

    /// Written once at launch, before any view exists; read-only afterwards.
    nonisolated(unsafe) static var monoAvailable = false
    nonisolated(unsafe) static var displayAvailable = false

    /// A chrome style: SF Pro at the token's size and weight.
    public static func ui(_ style: SottoTokens.TextStyle) -> Font {
        .system(size: style.size, weight: style.fontWeight)
    }

    /// A mono style (prompt, promptSmall, keycap): Spline Sans Mono when bundled, else SF Mono.
    public static func mono(_ style: SottoTokens.TextStyle) -> Font {
        monoAvailable ? style.font : .system(size: style.size, weight: style.fontWeight, design: .monospaced)
    }

    /// Host Grotesk for the few editorial moments (the question, what you said in History), else SF Pro.
    public static func display(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        displayAvailable ? .custom(SottoTokens.FontFamily.ui, fixedSize: size).weight(weight) : .system(size: size, weight: weight)
    }

    /// Spline Sans Mono at an explicit size (gloss term, history chips), else SF Mono.
    public static func mono(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        monoAvailable ? .custom(SottoTokens.FontFamily.mono, fixedSize: size).weight(weight) : .system(size: size, weight: weight, design: .monospaced)
    }

    public static func lineSpacing(_ style: SottoTokens.TextStyle) -> CGFloat { max(0, style.lineSpacing) }

    public static func color(_ pair: SottoTokens.ColorPair) -> Color { pair.color }
}

public struct Keycap: View {
    let key: String
    public init(_ key: String) { self.key = key }

    public var body: some View {
        Text(key)
            .font(Theme.mono(Theme.T.keycap))
            .foregroundStyle(Theme.color(Theme.C.textSecondary))
            .padding(.horizontal, 5)
            .frame(minWidth: 20, minHeight: 18, maxHeight: 18)
            .background(Theme.color(Theme.C.control), in: RoundedRectangle(cornerRadius: Theme.R.xs, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.R.xs, style: .continuous).strokeBorder(Theme.color(Theme.C.line), lineWidth: 0.5))
            .accessibilityHidden(true)
    }
}

/// Primary (graphite/paper) and quiet buttons. Yellow is never a button colour.
public struct SottoButtonStyle: ButtonStyle {
    public enum Kind { case primary, secondary, quiet }
    let kind: Kind
    public init(_ kind: Kind = .secondary) { self.kind = kind }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13))
            .padding(.horizontal, Theme.S.pt12)
            .frame(minHeight: 28)
            .foregroundStyle(foreground)
            .background(background, in: RoundedRectangle(cornerRadius: Theme.R.md, style: .continuous))
            .overlay {
                if kind == .secondary {
                    RoundedRectangle(cornerRadius: Theme.R.md, style: .continuous).strokeBorder(Theme.color(Theme.C.line), lineWidth: 0.5)
                }
            }
            .opacity(configuration.isPressed ? 0.75 : 1)
    }

    private var foreground: Color {
        switch kind {
        case .primary: Theme.color(Theme.C.onPrimary)
        case .secondary, .quiet: Theme.color(Theme.C.text)
        }
    }

    private var background: Color {
        switch kind {
        case .primary: Theme.color(Theme.C.primary)
        case .secondary: Theme.color(Theme.C.card)
        case .quiet: .clear
        }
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

    public init(stroke: Color = Theme.color(Theme.C.text), point: Color = Theme.color(Theme.C.accent),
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
        // The edge keeps yellow readable on white glass; it is transparent in dark mode.
        pointCtx.stroke(dot, with: .color(Theme.color(Theme.C.signalEdge)), lineWidth: 0.75)
    }
}

/// The mark and the outlined lowercase wordmark (design/logo/lockup-on-dark.svg). The wordmark is drawn from
/// its outlines, never set in live type.
public struct Lockup: View {
    var height: CGFloat

    public init(height: CGFloat = 28) { self.height = height }

    public var body: some View {
        let text = Theme.color(Theme.C.text)
        Canvas { ctx, size in
            let s = size.height / Logo.lockupSize.height
            SottoMark.draw(in: &ctx, scale: s, origin: .zero, small: false, stroke: text,
                           point: Theme.color(Theme.C.accent))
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
            .onAppear { withAnimation(SottoTokens.Spring.appear.delay(0.05)) { drawn = 1 } }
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
