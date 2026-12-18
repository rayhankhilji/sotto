import Foundation
import Testing
@testable import SottoKit

/// The overlay's motion against the measurements in design/app/motion/WILLOW-STUDY.md §1–§5.
@Suite struct OverlayMotionTests {
    @Test func sizesAndShape() {
        #expect(OverlayMotion.height == 34.5)
        #expect(OverlayMotion.listeningWidth == 363)
        #expect(OverlayMotion.processingWidth == 96)
        #expect(OverlayMotion.cardWidth == 364)
        #expect(OverlayMotion.radius == 12)
        #expect(OverlayMotion.cardRadius == 22.4)
        // At least 331 tall, never past the screen's limit.
        #expect(OverlayMotion.cardHeight(content: 200, limit: 520) == 331)
        #expect(OverlayMotion.cardHeight(content: 400, limit: 520) == 400)
        #expect(OverlayMotion.cardHeight(content: 900, limit: 520) == 520)
    }

    /// §2's table: the width every 50–100 ms, within 2 pt.
    @Test func theStretchMatchesTheMeasuredWidths() {
        let table: [(Double, Double)] = [(0, 34.5), (0.05, 90), (0.1, 134), (0.15, 172), (0.2, 205), (0.25, 234), (0.3, 259),
                                         (0.4, 299), (0.5, 328), (0.6, 348), (0.7, 359), (0.8, 363)]
        for (t, width) in table {
            let w = OverlayMotion.expandingWidth(at: t)
            #expect(abs(w - width) <= 2, "at \(t) s: \(w) against \(width)")
        }
    }

    @Test func nothingOvershoots() {
        let curves = [OverlayMotion.expand, OverlayMotion.appear, OverlayMotion.release, OverlayMotion.collapse,
                      OverlayMotion.cardGrow, OverlayMotion.cardRound, OverlayMotion.shrink, OverlayMotion.wordsWipe]
        for c in curves {
            let peak = (0...100).map { c.progress(at: c.duration * Double($0) / 100) }.max() ?? 0
            #expect(peak <= 1 + 1e-9)
        }
    }

    @Test func keyMomentsMatchTheStudy() {
        // Release: half-way at 38 ms, 90% at 157 ms.
        #expect(abs(OverlayMotion.release.time(toReach: 0.5) - 0.038) <= 0.003)
        #expect(abs(OverlayMotion.release.time(toReach: 0.9) - 0.157) <= 0.004)
        // The stretch: half-way by 190 ms, 90% by 508 ms.
        #expect(abs(OverlayMotion.expand.time(toReach: 0.5) - 0.190) <= 0.004)
        #expect(abs(OverlayMotion.expand.time(toReach: 0.9) - 0.508) <= 0.006)
        // The card's growth: half at 250 ms, 90% at 454 ms.
        #expect(abs(OverlayMotion.cardGrow.time(toReach: 0.5) - 0.250) <= 0.004)
        #expect(abs(OverlayMotion.cardGrow.time(toReach: 0.9) - 0.454) <= 0.006)
        // The opacity is half-way at about 60 ms.
        #expect(abs(OverlayMotion.appear.time(toReach: 0.5) - 0.06) <= 0.015)
    }

    /// The UI's share between the result arriving and the card: collapse (220 ms) and gap (110 ms), then the card
    /// starts; its content is in 300 + 500 ms later. No waits beyond those.
    @Test func fromResultToCard() {
        #expect(abs(OverlayMotion.cardStart - 0.33) < 1e-9)
        #expect(abs(OverlayMotion.cardReadable - 1.13) < 1e-9)
        // Dismiss: gone 590 ms in (140 + 150 + 300), long before the 800 ms shrink would end.
        #expect(abs(OverlayMotion.cardGone - 0.59) < 1e-9)
        #expect(OverlayMotion.cardGone < OverlayMotion.shrinkDelay + OverlayMotion.shrink.duration)
    }

    @Test func theWaveformStaysInItsRangeAndFlattensOnRelease() {
        #expect(abs(PillWave.width - (14 * 3.45 + 1.72)) < 1e-9)
        var bands = BandTrail()
        var env = EnvelopeBands()
        for i in 0..<30 {
            env.push(1, dt: 1 / 30)
            bands.push(env, at: Double(i) / 30)
        }
        let loud = (0..<PillWave.bars).map { PillWave.height($0, bands: bands, at: 1) }
        #expect(loud.allSatisfy { $0 >= PillWave.minHeight && $0 <= PillWave.maxHeight })
        #expect(loud[7] > loud[0])
        let flat = (0..<PillWave.bars).map { PillWave.height($0, bands: bands, at: 1, flat: PillWave.flatness(sinceRelease: 0.162)) }
        #expect(flat.allSatisfy { $0 == PillWave.minHeight })
        #expect(PillWave.flatness(sinceRelease: 0.081) == 0.5)
    }

    @Test func thePanelSitsAtTheBottomCentreAboveTheDock() {
        let visible = CGRect(x: 0, y: 70, width: 1440, height: 805) // above a 70 pt Dock
        let panel = OverlayPlacement.bottomCentre(size: CGSize(width: 560, height: 660), screen: visible, gap: 16, margin: 48)
        #expect(panel.midX == visible.midX)
        // The shape's bottom edge (48 up from the panel's) is 16 above the Dock.
        let shapeBottom: Double = panel.minY + 48
        #expect(shapeBottom == 86)
        let second = CGRect(x: 1440, y: 0, width: 1920, height: 1055)
        #expect(OverlayPlacement.bottomCentre(size: CGSize(width: 560, height: 660), screen: second, gap: 16, margin: 48).midX == 2400)
    }
}
