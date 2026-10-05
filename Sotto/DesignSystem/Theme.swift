import SwiftUI
import AppKit

// MARK: - Palette
//
// Sotto v4 "Daylight". One calm light theme, no dark mode. Neutral greys carry the structure, a single
// violet carries the brand (selection, primary actions, the voice), and painted skies carry the warmth.
// The overlay pill is the only dark object, so it reads instantly over any app.

enum Brand {
    /// Signature violet. Primary actions, selection, the logo.
    static let violet      = Color(hex: 0x5B4BE1)
    static let violetDeep  = Color(hex: 0x4536C4)
    static let violetSoft  = Color(hex: 0xDCD5FF)
    static let violetWash  = Color(hex: 0xF1EEFF)
    /// A warm spark, used sparingly (recording dot, destructive).
    static let ember       = Color(hex: 0xFF5A36)
    /// The overlay pill and other "hardware" surfaces.
    static let pill        = Color(hex: 0x0C0C0E)
    static let pillLine    = Color.white.opacity(0.13)
    static let onPill      = Color(hex: 0xF5F5F7)

    // Legacy names kept so older call sites compile against the new palette.
    static var iris: Color { violetSoft }
    static var irisDeep: Color { violet }
    static var ink: Color { pill }
    static var paper: Color { onPill }
    static var forest: Color { pill }
    static var forestDeep: Color { pill }
}

enum Theme {
    /// Window / sidebar background.
    static let canvas       = Color(hex: 0xF4F4F2)
    /// Cards and the content panel.
    static let surface      = Color(hex: 0xFFFFFF)
    /// Tracks, search pills, quiet fills.
    static let surfaceMuted = Color(hex: 0xF4F4F2)
    static let surfaceHover = Color(hex: 0xEDEDEA)
    /// Selected sidebar row.
    static let selection    = Color(hex: 0xE9E9E6)
    static let line         = Color(hex: 0xECECE9)
    static let lineStrong   = Color(hex: 0xDCDCD8)
    static let ink          = Color(hex: 0x1C1C1F)
    static let ink2         = Color(hex: 0x6C6C74)
    static let ink3         = Color(hex: 0xA4A4AB)
    static let accent       = Brand.violet
    static let accentWash   = Brand.violetWash
    static let accentSoft   = Brand.violetSoft
    static let accentInk    = Color(hex: 0x4A3BC9)
    static let success      = Color(hex: 0x1E9E66)
    static let successWash  = Color(hex: 0xE6F6EE)
    static let danger       = Color(hex: 0xE5484D)
    static let dangerWash   = Color(hex: 0xFDECEC)
    static let primary      = Brand.violet
    static let onPrimary    = Color.white

    // Legacy aliases.
    static var irisWash: Color { accentWash }
    static var irisInk: Color { accentInk }
    static var emberWash: Color { dangerWash }
    static var inkMuted: Color { ink2 }
    static var inkFaint: Color { ink3 }
    static var hairline: Color { line }
    static var surfaceSunk: Color { surfaceMuted }
    static var highlight: Color { accentWash }
    static var highlightInk: Color { accentInk }
    static var primaryFill: Color { primary }
    static var primaryInk: Color { onPrimary }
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

    /// Single-theme app: both values resolve to `light`. Kept for source compatibility.
    static func dynamic(light: UInt32, dark: UInt32) -> Color { Color(hex: light) }
}

// MARK: - Typography
//
// SF Pro only. Hierarchy comes from size and weight, never from novelty faces.

enum Typo {
    static func display(_ size: CGFloat = 40) -> Font { .system(size: size, weight: .semibold) }
    static func title(_ size: CGFloat = 24) -> Font { .system(size: size, weight: .semibold) }
    /// Big numbers (stats, percentages).
    static func number(_ size: CGFloat = 26) -> Font { .system(size: size, weight: .regular) }
    /// Legacy: the serif is gone; maps to the display face.
    static func serif(_ size: CGFloat, italic: Bool = false) -> Font { .system(size: size * 0.82, weight: .semibold) }
    static let headline = Font.system(size: 14, weight: .semibold)
    static let body = Font.system(size: 14)
    static let bodyMedium = Font.system(size: 14, weight: .medium)
    static let callout = Font.system(size: 13)
    static let caption = Font.system(size: 12)
    static let micro = Font.system(size: 11, weight: .medium)
    static let label = Font.system(size: 12.5, weight: .medium)
    static let key = Font.system(size: 11.5, weight: .medium, design: .rounded)

    static func registerFonts() {}
}

/// Tight tracking for large type.
extension View {
    func displayTracking(_ size: CGFloat) -> some View { tracking(-size * 0.022) }
}

// MARK: - Elevation

extension View {
    /// Soft, layered shadow (ambient + key light). 0 = flat.
    func elevation(_ level: Int = 1) -> some View {
        self
            .shadow(color: .black.opacity(level == 0 ? 0 : 0.035), radius: 1, y: 0.5)
            .shadow(color: .black.opacity(Double(level) * 0.04), radius: CGFloat(level) * 7, y: CGFloat(level) * 3)
    }
}
