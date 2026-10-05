import SwiftUI
import AppKit
import CoreText

/// Sotto brand tokens. Raw brand colors are fixed; semantic colors adapt to light (cream) / dark (forest).
enum Brand {
    static let forest   = Color(hex: 0x0E2F26)
    static let cream    = Color(hex: 0xF8F6EE)
    static let lavender = Color(hex: 0xDCCBFF)
    static let orange   = Color(hex: 0xFF5B3D)
    static let lilac    = Color(hex: 0xF1E8FF)
    static let forestDeep = Color(hex: 0x0A241D)
    static let forestRaised = Color(hex: 0x163D32)
}

enum Theme {
    static let canvas    = Color.dynamic(light: 0xF8F6EE, dark: 0x0B2620)
    static let sidebar   = Color.dynamic(light: 0xF1EEE3, dark: 0x0E2F26)
    static let surface   = Color.dynamic(light: 0xFFFFFF, dark: 0x133A30)
    static let surfaceSunk = Color.dynamic(light: 0xF3F0E6, dark: 0x0F3128)
    static let ink       = Color.dynamic(light: 0x0E2F26, dark: 0xF8F6EE)
    static let inkMuted  = Color.dynamic(light: 0x5B6D66, dark: 0xA9BAB3)
    static let inkFaint  = Color.dynamic(light: 0x95A39D, dark: 0x6F8A81)
    static let hairline  = Color.dynamic(light: 0xE6E1D3, dark: 0x1F4A3E)
    static let accent    = Brand.orange
    static let highlight = Color.dynamic(light: 0xF1E8FF, dark: 0x2A2648)
    static let highlightInk = Color.dynamic(light: 0x5B3FA8, dark: 0xDCCBFF)
    static let primaryFill = Color.dynamic(light: 0x0E2F26, dark: 0xF8F6EE)
    static let primaryInk  = Color.dynamic(light: 0xF8F6EE, dark: 0x0E2F26)
    static let success   = Color(hex: 0x2F9E6E)

    static let radiusS: CGFloat = 8
    static let radiusM: CGFloat = 12
    static let radiusL: CGFloat = 18
    static let radiusXL: CGFloat = 24
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }

    static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(Color(hex: isDark ? dark : light))
        })
    }
}

// MARK: - Typography

/// Display type is Instrument Serif (editorial, calm, a nod to Wispr's polish); UI is SF Pro;
/// Caveat is reserved for tiny handwritten annotations from the brand board.
enum Typo {
    static func serif(_ size: CGFloat, italic: Bool = false) -> Font {
        .custom(italic ? "InstrumentSerif-Italic" : "InstrumentSerif-Regular", size: size)
    }
    /// Screen titles and hero numbers.
    static func display(_ size: CGFloat) -> Font { serif(size) }
    static func title(_ size: CGFloat = 20) -> Font { .system(size: size, weight: .semibold) }
    static let headline = Font.system(size: 14, weight: .semibold)
    static let body = Font.system(size: 13.5)
    static let bodyMedium = Font.system(size: 13.5, weight: .medium)
    static let caption = Font.system(size: 12)
    static let micro = Font.system(size: 11, weight: .medium)
    static func hand(_ size: CGFloat) -> Font { .custom("Caveat", size: size).weight(.medium) }

    static func registerFonts() {
        for name in ["Caveat", "InstrumentSerif-Regular", "InstrumentSerif-Italic"] {
            guard let url = Bundle.main.url(forResource: name, withExtension: "ttf") else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }
}
