import SwiftUI
import AppKit
import CoreText

// MARK: - Palette
//
// Sotto v5. Built the way Wispr Flow builds theirs (a warm light, an ink, one deep colour, a few bright
// sparks), with our own colours:
//   Cream    the canvas. Yellowy and warm, so the app feels like paper, not a dashboard.
//   Ink      text, primary buttons and the pill. The moment you speak is the darkest thing on screen.
//   Leaf     an alive green: "on", success, selection ticks, the logo's voice dot.
//   Sun      a bright yellow: the logo, keycaps, highlights. Pure joy, used in small doses.
//   Blossom  a pink and Haze, a sky blue: playful washes for cards, art and tone previews.
//   Coral    recording and destructive only.
// No purple, no gradients-for-the-sake-of-it. Colour is a reward, not wallpaper.

enum Brand {
    static let ink        = Color(hex: 0x1C1B16)
    static let cream      = Color(hex: 0xFBF8EC)
    static let leaf       = Color(hex: 0x2E9B57)
    static let leafDeep   = Color(hex: 0x1D6E3E)
    static let leafWash   = Color(hex: 0xE2F1E1)
    static let sun        = Color(hex: 0xFFD23F)
    static let sunDeep    = Color(hex: 0xC99A00)
    static let sunWash    = Color(hex: 0xFFF3C2)
    static let blossom    = Color(hex: 0xF7B8CF)
    static let blossomWash = Color(hex: 0xFCE7EF)
    static let haze       = Color(hex: 0xB7D3EE)
    static let hazeWash   = Color(hex: 0xE6F0FA)
    static let coral      = Color(hex: 0xFF6B47)

    /// The overlay pill: warm black glass.
    static let pill       = Color(hex: 0x121210)
    static let onPill     = Color(hex: 0xFBF8EC)

    // Legacy aliases so older call sites resolve into the new palette.
    static var violet: Color { ink }
    static var violetDeep: Color { Color(hex: 0x34322A) }
    static var violetSoft: Color { sun }
    static var violetWash: Color { sunWash }
    static var ember: Color { coral }
    static var iris: Color { sun }
    static var irisDeep: Color { leaf }
    static var paper: Color { onPill }
    static var forest: Color { pill }
    static var forestDeep: Color { pill }
    static var pillLine: Color { Color.white.opacity(0.13) }
}

enum Theme {
    /// Window and sidebar.
    static let canvas       = Color(hex: 0xF7F3E3)
    /// Content panel.
    static let panel        = Color(hex: 0xFFFDF4)
    /// Cards on the panel.
    static let surface      = Color(hex: 0xFFFFFF)
    /// Quiet fills: tracks, search pills, inputs.
    static let surfaceMuted = Color(hex: 0xF4F0E0)
    static let surfaceHover = Color(hex: 0xEDE8D4)
    /// Selected sidebar row.
    static let selection    = Color(hex: 0xEBE5CD)
    static let line         = Color(hex: 0xEAE4CF)
    static let lineStrong   = Color(hex: 0xD9D2B9)
    static let ink          = Brand.ink
    static let ink2         = Color(hex: 0x6B675A)
    static let ink3         = Color(hex: 0xA39E8B)
    static let accent       = Brand.leaf
    static let accentWash   = Brand.leafWash
    static let accentInk    = Brand.leafDeep
    static let success      = Brand.leaf
    static let successWash  = Brand.leafWash
    static let danger       = Color(hex: 0xD9472B)
    static let dangerWash   = Color(hex: 0xFDE9E3)
    static let primary      = Brand.ink
    static let onPrimary    = Brand.cream

    // Legacy aliases.
    static var accentSoft: Color { Brand.sun }
    static var irisWash: Color { accentWash }
    static var irisInk: Color { accentInk }
    static var emberWash: Color { dangerWash }
    static var inkMuted: Color { ink2 }
    static var inkFaint: Color { ink3 }
    static var hairline: Color { line }
    static var surfaceSunk: Color { surfaceMuted }
    static var highlight: Color { Brand.sunWash }
    static var highlightInk: Color { ink }
    static var primaryFill: Color { primary }
    static var primaryInk: Color { onPrimary }
    static var sidebar: Color { canvas }

    static let radiusS: CGFloat = 8
    static let radiusM: CGFloat = 12
    static let radiusL: CGFloat = 16
    static let radiusXL: CGFloat = 22
}

/// Spacing scale (4pt grid).
enum Space {
    static let xxs: CGFloat = 4
    static let xs: CGFloat = 8
    static let s: CGFloat = 12
    static let m: CGFloat = 16
    static let l: CGFloat = 24
    static let xl: CGFloat = 32
    static let xxl: CGFloat = 48
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }

    /// Single-theme app: always the light value. Kept for source compatibility.
    static func dynamic(light: UInt32, dark: UInt32) -> Color { Color(hex: light) }
}

// MARK: - Typography
//
// Parkinsans (OFL, 2024): warm, rounded, characterful, and almost nobody ships it in an app. It carries
// the brand: wordmark, titles, numbers, buttons. SF Pro does the reading work at small sizes.

enum Typo {
    /// Brand face at any weight (variable font, 300–800).
    static func brand(_ size: CGFloat, _ weight: CGFloat = 600) -> Font {
        Font(BrandFont.nsFont(size: size, weight: weight) as CTFont)
    }
    static func display(_ size: CGFloat = 40) -> Font { brand(size, 650) }
    static func title(_ size: CGFloat = 26) -> Font { brand(size, 620) }
    static func number(_ size: CGFloat = 28) -> Font { brand(size, 560) }
    /// Legacy name: the serif is gone; routes to the brand face.
    static func serif(_ size: CGFloat, italic: Bool = false) -> Font { brand(size * 0.8, 620) }
    static let headline = Font.system(size: 14, weight: .semibold)
    static let body = Font.system(size: 14)
    static let bodyMedium = Font.system(size: 14, weight: .medium)
    static let callout = Font.system(size: 13)
    static let caption = Font.system(size: 12)
    static let micro = Font.system(size: 11, weight: .medium)
    static let label = Font.system(size: 12.5, weight: .medium)
    static let key = Font.system(size: 11.5, weight: .medium, design: .rounded)

    static func registerFonts() {
        if let url = Bundle.main.url(forResource: "Parkinsans", withExtension: "ttf") {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }
}

/// Builds weighted instances of the variable brand font (cached).
enum BrandFont {
    @MainActor private static var cache: [String: NSFont] = [:]
    private static let descriptor: CTFontDescriptor? = {
        guard let url = Bundle.main.url(forResource: "Parkinsans", withExtension: "ttf"),
              let descs = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor] else { return nil }
        return descs.first
    }()

    static func nsFont(size: CGFloat, weight: CGFloat) -> NSFont {
        let key = "\(size)-\(weight)"
        if Thread.isMainThread, let f = MainActor.assumeIsolated({ cache[key] }) { return f }
        guard let base = descriptor else { return .systemFont(ofSize: size, weight: weight >= 600 ? .semibold : .regular) }
        let d = CTFontDescriptorCreateCopyWithAttributes(base, [kCTFontVariationAttribute: [0x77676874: weight]] as CFDictionary)
        let f = CTFontCreateWithFontDescriptor(d, size, nil) as NSFont
        if Thread.isMainThread { MainActor.assumeIsolated { cache[key] = f } }
        return f
    }
}

extension View {
    func displayTracking(_ size: CGFloat) -> some View { tracking(-size * 0.02) }
}

// MARK: - Elevation

extension View {
    /// Soft, warm, layered shadow. 0 = flat.
    func elevation(_ level: Int = 1) -> some View {
        self
            .shadow(color: Color(hex: 0x4A3F10).opacity(level == 0 ? 0 : 0.05), radius: 1, y: 0.5)
            .shadow(color: Color(hex: 0x4A3F10).opacity(Double(level) * 0.045), radius: CGFloat(level) * 8, y: CGFloat(level) * 3)
    }
}
