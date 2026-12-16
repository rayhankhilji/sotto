import Foundation

/// A texture over an image slot (design/treatment/TEXTURES.md): an ordered dither on a coarse grid mapped to the
/// image's own colours, a halftone of dots and rings, or the image redrawn in glyphs. The Metal shaders
/// (apps/mac/Shaders/Textures.metal) do the same arithmetic as the functions here, which are the tested
/// reference. Which slot carries what, and how it moves, is `SlotTreatment`.
public struct TextureSpec: Sendable, Equatable {
    public enum Kind: String, Sendable, CaseIterable {
        case dither, halftone, ascii
    }

    public var kind: Kind
    /// The grid cell in points (a glyph cell is `cell` tall and 0.6 `cell` wide), anchored at the slot's corner.
    public var cell: Double
    /// Dither: how far the threshold pushes a colour, in 0…1 colour units (TEXTURES.md §2.3: 20 of 255).
    public var spread: Double
    /// Dither: the image's own colours, dark to light (palettes.json).
    public var palette: [Tokens.RGBA]
    /// Halftone ink and the paper behind halftone and glyphs: `accent` on `bgRaised`, per theme.
    public var ink: Tokens.ColorPair
    public var paper: Tokens.ColorPair
    /// Halftone: dots where the image is light instead of dark.
    public var invert: Bool
    /// The image's 2nd and 98th luminance percentiles, mapped to 0 and 1 (palettes.json).
    public var low: Double
    public var high: Double

    public init(kind: Kind, cell: Double, spread: Double = TextureSpec.defaultSpread, palette: [Tokens.RGBA] = TextureSpec.brandPalette,
                ink: Tokens.ColorPair = Tokens.Colors.accent, paper: Tokens.ColorPair = Tokens.Colors.bgRaised, invert: Bool = false,
                low: Double = 0, high: Double = 1) {
        self.kind = kind
        self.cell = cell
        self.spread = spread
        self.palette = palette
        self.ink = ink
        self.paper = paper
        self.invert = invert
        self.low = low
        self.high = high
    }

    static func hex(_ v: UInt32) -> Tokens.RGBA {
        Tokens.RGBA(Double((v >> 16) & 0xFF) / 255, Double((v >> 8) & 0xFF) / 255, Double(v & 0xFF) / 255)
    }

    /// treat.py's BRAND colours, used only when an image has no palette of its own.
    public static let brandPalette: [Tokens.RGBA] = [0x0B1A2B, 0x1767E6, 0x2F8CF0, 0x9AD6FF, 0xC8C2F4, 0xF5B9CB, 0xFFD8C2,
                                                     0xFFF1DA, 0xF7FAFF].map(hex)
    public static let defaultSpread = 20.0 / 255
    /// The glyphs by brightness, darkest first (TEXTURES.md §2.5).
    public static let glyphs = " .·:-=+*%#@"
    /// The most palette colours the dither shader loops over (TEXTURES.md §2.3).
    public static let maxPalette = 24

    /// A kind of texture over a slot's painting, in its palette and contrast range (palettes.json).
    public static func make(_ kind: Kind, cell: Double, for slot: ImageCatalog.Slot) -> TextureSpec {
        let image = TexturePalettes.bySlot[slot.rawValue]
        return TextureSpec(kind: kind, cell: cell, palette: image.map { $0.palette.map(hex) } ?? brandPalette,
                           low: image?.low ?? 0, high: image?.high ?? 1)
    }

    /// Each kind at TEXTURES.md's cell: dither 2 pt, halftone 9, glyphs 7.
    public static func preset(_ kind: Kind, for slot: ImageCatalog.Slot) -> TextureSpec {
        make(kind, cell: kind == .dither ? 2 : kind == .halftone ? 9 : 7, for: slot)
    }

    // MARK: The arithmetic the shaders share

    /// The 8 × 8 Bayer matrix (treat.py's BAYER8).
    public static let bayer8: [Int] = [
        0, 32, 8, 40, 2, 34, 10, 42, 48, 16, 56, 24, 50, 18, 58, 26,
        12, 44, 4, 36, 14, 46, 6, 38, 60, 28, 52, 20, 62, 30, 54, 22,
        3, 35, 11, 43, 1, 33, 9, 41, 51, 19, 59, 27, 49, 17, 57, 25,
        15, 47, 7, 39, 13, 45, 5, 37, 63, 31, 55, 23, 61, 29, 53, 21,
    ]

    /// The threshold of cell (x, y), in (0, 1).
    public static func bayer(x: Int, y: Int) -> Double {
        (Double(bayer8[(y & 7) * 8 + (x & 7)]) + 0.5) / 64
    }

    /// The threshold once drift has turned it.
    public static func drifted(_ threshold: Double, by drift: Double) -> Double {
        let t = threshold + drift
        return t - t.rounded(.down)
    }

    /// Dissolve: whether the cell with this (undrifted) threshold already shows the painting.
    public static func showsPainting(threshold: Double, progress: Double) -> Bool {
        threshold < progress
    }

    /// The palette colour nearest `colour` once the cell's threshold has pushed it (treat.py's dither).
    public func ditherIndex(_ colour: (Double, Double, Double), threshold: Double) -> Int {
        let t = (threshold - 0.5) * spread
        let p = (colour.0 + t, colour.1 + t, colour.2 + t)
        var best = 0, bestDistance = Double.infinity
        for (i, c) in palette.prefix(Self.maxPalette).enumerated() {
            let d = (p.0 - c.red) * (p.0 - c.red) + (p.1 - c.green) * (p.1 - c.green) + (p.2 - c.blue) * (p.2 - c.blue)
            if d < bestDistance { best = i; bestDistance = d }
        }
        return best
    }

    /// Luminance stretched by `low`/`high` (Rec. 601 weights, as PIL's "L").
    public func stretched(_ colour: (Double, Double, Double)) -> Double {
        let l = 0.299 * colour.0 + 0.587 * colour.1 + 0.114 * colour.2
        return min(max((l - low) / max(high - low, 0.001), 0), 1)
    }

    /// Halftone: darkness in four designed steps (ring, small, medium, full dot).
    public static func halftoneStep(darkness: Double) -> Int {
        darkness < 0.35 ? 0 : darkness < 0.55 ? 1 : darkness < 0.72 ? 2 : 3
    }

    /// Halftone: the dot's radius for a step, as a fraction of the cell; step 0 is a ring at the full radius.
    public static func halftoneRadius(step: Int) -> Double {
        let full = 0.34
        return step == 0 ? full : full * [0.55, 0.8, 1.0][min(max(step, 1), 3) - 1]
    }

    /// Halftone ring width as a fraction of the cell.
    public static let ringWidth = 0.045

    /// ASCII: the glyph for a stretched luminance (raised to 1.4, as treat.py), brightest last on dark paper.
    public static func glyphIndex(luminance: Double, darkPaper: Bool, count: Int = glyphs.count) -> Int {
        let l = pow(min(max(luminance, 0), 1), 1.4)
        let v = darkPaper ? l : 1 - l
        return min(count - 1, Int(v * Double(count)))
    }

    /// Whether the paper is dark (treat.py: channel sum under 384 of 765), which flips the glyph ramp.
    public static func isDark(_ c: Tokens.RGBA) -> Bool { c.red + c.green + c.blue < 384.0 / 255 }

    /// ASCII: a glyph's colour, the cell's own colour with its saturation lifted 1.8 times, brightened with the
    /// glyph on dark paper (`value` is the ramp position, 0…1).
    public static func glyphColour(_ colour: (Double, Double, Double), value: Double, darkPaper: Bool) -> (Double, Double, Double) {
        let grey = (colour.0 + colour.1 + colour.2) / 3
        let k = darkPaper ? 0.55 + 0.75 * value : 0.75
        func lift(_ c: Double) -> Double { min(max(min(max(grey + (c - grey) * 1.8, 0), 1) * k, 0), 1) }
        return (lift(colour.0), lift(colour.1), lift(colour.2))
    }

    /// The stitchable function in Textures.metallib that draws this kind.
    public var function: String {
        switch kind {
        case .dither: "sottoDither"
        case .halftone: "sottoHalftone"
        case .ascii: "sottoGlyphs"
        }
    }

    /// The glyph cell, 0.6 as wide as tall; the other kinds use square cells.
    public var cellSize: (width: Double, height: Double) {
        kind == .ascii ? (cell * 0.6, cell) : (cell, cell)
    }

    /// The palette as the dither shader takes it: r, g, b per colour, at most `maxPalette` colours.
    public var paletteFloats: [Float] {
        palette.prefix(Self.maxPalette).flatMap { [Float($0.red), Float($0.green), Float($0.blue)] }
    }
}
