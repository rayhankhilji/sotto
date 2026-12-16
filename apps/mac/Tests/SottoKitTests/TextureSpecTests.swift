import Foundation
import Testing
@testable import SottoKit

@Suite struct TextureSpecTests {
    @Test func bayerMatrixIsAPermutationCentredInEachStep() {
        #expect(Set(TextureSpec.bayer8) == Set(0..<64))
        #expect(TextureSpec.bayer(x: 0, y: 0) == 0.5 / 64)
        #expect(TextureSpec.bayer(x: 1, y: 0) == 32.5 / 64)
        #expect(TextureSpec.bayer(x: 7, y: 7) == 21.5 / 64)
        // The matrix tiles: cell (8, 9) is cell (0, 1).
        #expect(TextureSpec.bayer(x: 8, y: 9) == TextureSpec.bayer(x: 0, y: 1))
    }

    @Test func ditherPushesAColourBetweenItsTwoNearestPaletteColours() {
        let spec = TextureSpec(kind: .dither, cell: 3, spread: 0.5, palette: [.init(0, 0, 0), .init(1, 1, 1)])
        let mid = (0.5, 0.5, 0.5)
        // A mid grey goes dark under a low threshold and light under a high one, so it reads as a 50% pattern.
        #expect(spec.ditherIndex(mid, threshold: 0.1) == 0)
        #expect(spec.ditherIndex(mid, threshold: 0.9) == 1)
        // Colours near a palette colour stay on it whatever the threshold.
        #expect(spec.ditherIndex((0.05, 0.05, 0.05), threshold: 0.99) == 0)
        #expect(spec.ditherIndex((0.95, 0.95, 0.95), threshold: 0.01) == 1)
    }

    @Test func brandPaletteMatchesTreatPy() {
        #expect(TextureSpec.brandPalette.count == 9)
        #expect(TextureSpec.brandPalette[1] == TextureSpec.cerulean)
        #expect(TextureSpec.brandPalette[0] == Tokens.RGBA(11.0 / 255, 26.0 / 255, 43.0 / 255))
        #expect(TextureSpec.preset(.dither).paletteFloats.count == 27)
        let many = TextureSpec(kind: .dither, cell: 3, palette: Array(repeating: .init(0, 0, 0), count: 40))
        #expect(many.paletteFloats.count == TextureSpec.maxPalette * 3)
    }

    @Test func halftoneStepsAndRadii() {
        #expect(TextureSpec.halftoneStep(darkness: 0.1) == 0)
        #expect(TextureSpec.halftoneStep(darkness: 0.35) == 1)
        #expect(TextureSpec.halftoneStep(darkness: 0.6) == 2)
        #expect(TextureSpec.halftoneStep(darkness: 0.72) == 3)
        #expect(TextureSpec.halftoneRadius(step: 0) == 0.34)
        #expect(abs(TextureSpec.halftoneRadius(step: 1) - 0.187) < 1e-9)
        #expect(TextureSpec.halftoneRadius(step: 3) == 0.34)
    }

    @Test func stretchMapsTheContrastRange() {
        let spec = TextureSpec(kind: .halftone, cell: 9, low: 0.2, high: 0.8)
        #expect(spec.stretched((0.1, 0.1, 0.1)) == 0)
        #expect(spec.stretched((0.9, 0.9, 0.9)) == 1)
        #expect(abs(spec.stretched((0.5, 0.5, 0.5)) - 0.5) < 1e-9)
    }

    @Test func glyphRampFollowsThePaper() {
        let n = TextureSpec.glyphs.count
        #expect(n == 11)
        #expect(TextureSpec.glyphIndex(luminance: 0, darkPaper: true) == 0)
        #expect(TextureSpec.glyphIndex(luminance: 1, darkPaper: true) == n - 1)
        #expect(TextureSpec.glyphIndex(luminance: 1, darkPaper: false) == 0)
        // Luminance is raised to 1.4 before it picks a glyph, so mid tones sit low on the ramp.
        #expect(TextureSpec.glyphIndex(luminance: 0.5, darkPaper: true) == Int(pow(0.5, 1.4) * Double(n)))
        #expect(TextureSpec.preset(.ascii).darkPaper)
        #expect(!TextureSpec.preset(.halftone).darkPaper)
    }

    @Test func glyphColourLiftsSaturationAndClamps() {
        let c = TextureSpec.glyphColour((0.6, 0.4, 0.4), value: 1, darkPaper: true)
        // Grey 0.4667: red lifts to 0.7067, then k = 1.3 brightens it.
        #expect(abs(c.0 - min((0.4667 + 0.1333 * 1.8) * 1.3, 1)) < 1e-3)
        #expect(c.1 < c.0)
        let grey = TextureSpec.glyphColour((0.5, 0.5, 0.5), value: 0, darkPaper: false)
        #expect(abs(grey.0 - 0.375) < 1e-9)
    }

    @Test func driftTurnsTheThresholdAndReduceMotionHoldsIt() {
        let spec = TextureSpec(kind: .dither, cell: 3, motion: .drift(period: 8))
        #expect(spec.animates(reduceMotion: false))
        #expect(!spec.animates(reduceMotion: true))
        #expect(spec.drift(at: 2, reduceMotion: false) == 0.25)
        #expect(spec.drift(at: 10, reduceMotion: false) == 0.25)
        #expect(spec.drift(at: 2, reduceMotion: true) == 0)
        #expect(abs(TextureSpec.drifted(0.9, by: 0.25) - 0.15) < 1e-9)
        #expect(!spec.settled(after: 100, reduceMotion: false))
        #expect(spec.settled(after: 0, reduceMotion: true))
    }

    @Test func dissolveRevealsCellsInBayerOrder() {
        let spec = TextureSpec(kind: .halftone, cell: 9, motion: .dissolve(duration: 2, delay: 1))
        #expect(spec.dissolve(after: 0.5, reduceMotion: false) == 0)
        #expect(spec.dissolve(after: 2, reduceMotion: false) == 0.5)
        #expect(spec.dissolve(after: 9, reduceMotion: false) == 1)
        #expect(spec.dissolve(after: 0, reduceMotion: true) == 1)
        #expect(spec.settled(after: 3, reduceMotion: false))
        #expect(!spec.settled(after: 2, reduceMotion: false))
        // Halfway, exactly half the cells of an 8 × 8 tile show the painting.
        let shown = (0..<8).flatMap { y in (0..<8).map { x in TextureSpec.bayer(x: x, y: y) } }
            .filter { TextureSpec.showsPainting(threshold: $0, progress: 0.5) }
        #expect(shown.count == 32)
        #expect(TextureSpec(kind: .ascii, cell: 7).settled(after: 0, reduceMotion: false))
    }

    @Test func slotsStayUntreatedUntilAssignedOrPreviewed() {
        for slot in ImageCatalog.Slot.allCases { #expect(TextureSpec.forSlot(slot) == TextureSpec.assigned[slot]) }
        #expect(TextureSpec.forSlot(.plan, preview: "halftone")?.kind == .halftone)
        #expect(TextureSpec.forSlot(.plan, preview: "sepia") == TextureSpec.assigned[.plan])
        #expect(TextureSpec.preset(.ascii).function == "sottoGlyphs")
        #expect(TextureSpec.preset(.ascii).cellSize.width == 7 * 0.6)
    }

    /// Every stitchable function the specs name exists in the Metal source, with the arguments in the order
    /// SottoUI passes them.
    @Test func metalSourceDeclaresEachFunction() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Shaders/Textures.metal")
        let source = try String(contentsOf: url, encoding: .utf8)
        for kind in TextureSpec.Kind.allCases {
            #expect(source.contains("[[ stitchable ]] half4 \(TextureSpec.preset(kind).function)(float2 position, SwiftUI::Layer layer"))
        }
        let matrix = try #require(source.range(of: "bayer8[64] = {").flatMap { start in
            source.range(of: "};", range: start.upperBound..<source.endIndex).map { source[start.upperBound..<$0.lowerBound] }
        })
        let values = matrix.split(whereSeparator: { ", \n".contains($0) }).compactMap { Int($0) }
        #expect(values == TextureSpec.bayer8)
    }
}
