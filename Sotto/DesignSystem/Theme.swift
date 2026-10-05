import SwiftUI
import AppKit
import CoreText

// MARK: - Palette
//
// "Quiet Forest". Warm paper, deep forest ink, one signature accent: Iris, the colour of voice and AI.
// Ember appears only as a spark (record dot, the logo ticks, destructive). Everything else is neutral,
// so the moments that matter (listening, rewriting) are the only colourful things on screen.

enum Brand {
    static let forest     = Color(hex: 0x102A22)
    static let forestDeep = Color(hex: 0x0A1A15)
    static let paper      = Color(hex: 0xF6F4EF)
    static let iris       = Color(hex: 0xB9A4FF)
    static let irisDeep   = Color(hex: 0x6A52D9)
    static let ember      = Color(hex: 0xFF5B3D)
    /// Overlay chrome: near-black with a green undertone, always dark regardless of appearance.
    static let ink        = Color(hex: 0x0B1310)
}

enum Theme {
    static let canvas       = Color.dynamic(light: 0xF6F4EF, dark: 0x0E1412)
    static let surface      = Color.dynamic(light: 0xFFFFFF, dark: 0x151D1A)
    static let surfaceMuted = Color.dynamic(light: 0xF2EFE8, dark: 0x1A2420)
    static let surfaceHover = Color.dynamic(light: 0xEDE9E1, dark: 0x202B27)
    static let line         = Color.dynamic(light: 0xE7E3DA, dark: 0x25302C)
    static let lineStrong   = Color.dynamic(light: 0xD8D3C8, dark: 0x33403B)
    static let ink          = Color.dynamic(light: 0x14201B, dark: 0xEEF1EC)
    static let ink2         = Color.dynamic(light: 0x56625D, dark: 0xA8B3AE)
    static let ink3         = Color.dynamic(light: 0x8D9691, dark: 0x6E7B76)
    static let irisWash     = Color.dynamic(light: 0xF0EBFF, dark: 0x231E3A)
    static let irisInk      = Color.dynamic(light: 0x5A43C6, dark: 0xCBBDFF)
    static let emberWash    = Color.dynamic(light: 0xFFEDE8, dark: 0x3A1E17)
    static let success      = Color.dynamic(light: 0x2E8B62, dark: 0x5CC896)
    /// Primary buttons: ink on light, paper on dark.
    static let primary      = Color.dynamic(light: 0x14201B, dark: 0xEEF1EC)
    static let onPrimary    = Color.dynamic(light: 0xF6F4EF, dark: 0x0E1412)

    // Back-compat names used by older call sites.
    static var inkMuted: Color { ink2 }
    static var inkFaint: Color { ink3 }
    static var hairline: Color { line }
    static var surfaceSunk: Color { surfaceMuted }
    static var highlight: Color { irisWash }
    static var highlightInk: Color { irisInk }
    static var primaryFill: Color { primary }
    static var primaryInk: Color { onPrimary }
    static var accent: Color { Brand.ember }
    static var sidebar: Color { canvas }

    static let radiusS: CGFloat = 8
    static let radiusM: CGFloat = 12
    static let radiusL: CGFloat = 16
    static let radiusXL: CGFloat = 22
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

/// Instrument Serif carries the brand voice (headlines, numbers); SF Pro does the work.
enum Typo {
    static func serif(_ size: CGFloat, italic: Bool = false) -> Font {
        .custom(italic ? "InstrumentSerif-Italic" : "InstrumentSerif-Regular", size: size)
    }
    static func display(_ size: CGFloat) -> Font { serif(size) }
    static func title(_ size: CGFloat = 20) -> Font { .system(size: size, weight: .semibold) }
    static let headline = Font.system(size: 13.5, weight: .semibold)
    static let body = Font.system(size: 13.5)
    static let bodyMedium = Font.system(size: 13.5, weight: .medium)
    static let callout = Font.system(size: 12.5)
    static let caption = Font.system(size: 12)
    static let micro = Font.system(size: 11, weight: .medium)
    static let label = Font.system(size: 10.5, weight: .semibold)
    static let key = Font.system(size: 11.5, weight: .medium, design: .rounded)
    static func hand(_ size: CGFloat) -> Font { .custom("Caveat", size: size).weight(.medium) }

    static func registerFonts() {
        for name in ["Caveat", "InstrumentSerif-Regular", "InstrumentSerif-Italic"] {
            guard let url = Bundle.main.url(forResource: name, withExtension: "ttf") else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }
}

// MARK: - Elevation

extension View {
    /// Soft, layered card shadow (ambient + key light).
    func elevation(_ level: Int = 1) -> some View {
        self
            .shadow(color: .black.opacity(level == 0 ? 0 : 0.04), radius: 1, y: 1)
            .shadow(color: .black.opacity(Double(level) * 0.05), radius: CGFloat(level) * 8, y: CGFloat(level) * 4)
    }
}
