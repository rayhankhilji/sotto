import AppKit
import CoreText
import SottoKit
import SwiftUI

/// Brand tokens as SwiftUI values. Chrome uses SF Pro at the token sizes; prompts use Spline Sans Mono.
public enum Theme {
    public typealias C = SottoTokens.Colors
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
            .background(Theme.color(Theme.C.surfaceSunken), in: RoundedRectangle(cornerRadius: Theme.R.xs, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.R.xs, style: .continuous).strokeBorder(Theme.color(Theme.C.lineStrong), lineWidth: 0.5))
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
                    RoundedRectangle(cornerRadius: Theme.R.md, style: .continuous).strokeBorder(Theme.color(Theme.C.lineStrong), lineWidth: 0.5)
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
        case .secondary: Theme.color(Theme.C.surface)
        case .quiet: .clear
        }
    }
}

/// The Sotto mark (hairpin + point), drawn from the logo construction on its 64-unit grid.
public struct SottoMark: View {
    var pointColor: Color
    var strokeColor: Color
    /// The point's scale (the listening level meter: 1.0 to 1.6).
    var pointScale: CGFloat
    var pointOpacity: Double

    public init(stroke: Color = Theme.color(Theme.C.text), point: Color = Theme.color(Theme.C.signal),
                pointScale: CGFloat = 1, pointOpacity: Double = 1) {
        self.strokeColor = stroke
        self.pointColor = point
        self.pointScale = pointScale
        self.pointOpacity = pointOpacity
    }

    public var body: some View {
        Canvas { ctx, size in
            let s = min(size.width, size.height) / 64
            var hairpin = Path()
            hairpin.move(to: CGPoint(x: 8 * s, y: 19 * s))
            hairpin.addLine(to: CGPoint(x: 45.5 * s, y: 30.6 * s))
            hairpin.move(to: CGPoint(x: 8 * s, y: 45 * s))
            hairpin.addLine(to: CGPoint(x: 45.5 * s, y: 33.4 * s))
            ctx.stroke(hairpin, with: .color(strokeColor), style: StrokeStyle(lineWidth: 5.5 * s, lineCap: .round))
            let r = 4.75 * s * pointScale
            let point = Path(ellipseIn: CGRect(x: 55 * s - r, y: 32 * s - r, width: 2 * r, height: 2 * r))
            ctx.opacity = pointOpacity
            ctx.fill(point, with: .color(pointColor))
            // The edge keeps yellow readable on white glass; it is transparent in dark mode.
            ctx.stroke(point, with: .color(Theme.color(Theme.C.signalEdge)), lineWidth: 0.75)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

extension View {
    /// A sentence-case group of controls on a `surface` card with hairline border (SPEC §2.2).
    public func hairline(_ radius: CGFloat, color: SottoTokens.ColorPair = Theme.C.line) -> some View {
        overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.color(color), lineWidth: 0.5))
    }
}
