import Foundation
import Testing
@testable import SottoKit

@Suite struct CornerDockTests {
    // A 1440 × 900 laptop screen: menu bar 24 at the top, Dock 70 at the bottom.
    let laptop = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let laptopVisible = CGRect(x: 0, y: 70, width: 1440, height: 806)

    @Test func dockedFramesAreFlushWithBothEdgesOfEachCorner() {
        let v = laptopVisible
        let s = CornerDock.size
        #expect(CornerDock.frame(.bottomLeft, in: v) == CGRect(x: 0, y: 70, width: s.width, height: s.height))
        #expect(CornerDock.frame(.bottomRight, in: v) == CGRect(x: 1440 - s.width, y: 70, width: s.width, height: s.height))
        #expect(CornerDock.frame(.topLeft, in: v) == CGRect(x: 0, y: 876 - s.height, width: s.width, height: s.height))
        #expect(CornerDock.frame(.topRight, in: v) == CGRect(x: 1440 - s.width, y: 876 - s.height, width: s.width, height: s.height))
    }

    /// The "done when": dragging the icon towards each corner docks it exactly there, whatever the drop point in
    /// that quadrant, including drops right beside the middle. It is never left in the middle.
    @Test func everyDropDocksInACornerNeverTheMiddle() {
        let v = laptopVisible
        let drops: [(CGPoint, ScreenCorner)] = [
            (CGPoint(x: 30, y: 100), .bottomLeft), (CGPoint(x: 700, y: 450), .bottomLeft),
            (CGPoint(x: 1400, y: 90), .bottomRight), (CGPoint(x: 730, y: 460), .bottomRight),
            (CGPoint(x: 10, y: 860), .topLeft), (CGPoint(x: 719, y: 474), .topLeft),
            (CGPoint(x: 1430, y: 870), .topRight), (CGPoint(x: 721, y: 474), .topRight),
        ]
        for (point, corner) in drops {
            let docked = CornerDock.dock(dropCenter: point, frames: [laptop], visible: [v])
            #expect(docked?.corner == corner, "\(point)")
            #expect(docked?.frame == CornerDock.frame(corner, in: v), "\(point)")
        }
        // A random sweep: every docked frame is one of the four corner frames.
        let corners = Set(ScreenCorner.allCases.map { CornerDock.frame($0, in: v) }.map { "\($0)" })
        var seed: UInt64 = 42
        for _ in 0..<2000 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let p = CGPoint(x: Double((seed >> 33) % 1440), y: Double((seed >> 13) % 900))
            let docked = CornerDock.dock(dropCenter: p, frames: [laptop], visible: [v])
            #expect(docked.map { corners.contains("\($0.frame)") } == true)
        }
    }

    @Test func aDropOnTheMenuBarOrDockStillCountsForThatScreen() {
        let onMenuBar = CornerDock.dock(dropCenter: CGPoint(x: 1300, y: 890), frames: [laptop], visible: [laptopVisible])
        #expect(onMenuBar?.corner == .topRight)
        let onDock = CornerDock.dock(dropCenter: CGPoint(x: 100, y: 20), frames: [laptop], visible: [laptopVisible])
        #expect(onDock?.corner == .bottomLeft)
        #expect(onDock?.frame.minY == 70) // above the Dock, not under it
    }

    @Test func dropsGoToTheScreenUnderThemOrTheNearestOne() {
        // A 2560 × 1440 display to the right of the laptop, top-aligned.
        let external = CGRect(x: 1440, y: -540, width: 2560, height: 1440)
        let externalVisible = CGRect(x: 1440, y: -540, width: 2560, height: 1416)
        let frames = [laptop, external], visible = [laptopVisible, externalVisible]
        let right = CornerDock.dock(dropCenter: CGPoint(x: 3900, y: -500), frames: frames, visible: visible)
        #expect(right?.screen == 1)
        #expect(right?.corner == .bottomRight)
        #expect(right?.frame == CornerDock.frame(.bottomRight, in: externalVisible))
        // Below the laptop, where there's no screen: the nearest screen is the laptop.
        let gap = CornerDock.dock(dropCenter: CGPoint(x: 200, y: -300), frames: frames, visible: visible)
        #expect(gap?.screen == 0)
        #expect(gap?.corner == .bottomLeft)
        #expect(CornerDock.dock(dropCenter: .zero, frames: [], visible: []) == nil)
    }

    @Test func screenChangesKeepTheCornerAndNeverStrandTheIcon() {
        let screens: [(id: String, visible: CGRect)] = [("1", laptopVisible), ("2", CGRect(x: 1440, y: 0, width: 1920, height: 1055))]
        let onExternal = CornerDock.redock(corner: .topRight, screenID: "2", screens: screens)
        #expect(onExternal?.screenID == "2")
        #expect(onExternal?.frame == CornerDock.frame(.topRight, in: screens[1].visible))
        // The external display unplugged: same corner, first screen.
        let unplugged = CornerDock.redock(corner: .topRight, screenID: "2", screens: [screens[0]])
        #expect(unplugged?.screenID == "1")
        #expect(unplugged?.frame == CornerDock.frame(.topRight, in: laptopVisible))
        // The Dock hidden: the bottom corners follow the visible frame down to the screen edge.
        let dockHidden = CornerDock.redock(corner: .bottomLeft, screenID: "1", screens: [("1", CGRect(x: 0, y: 4, width: 1440, height: 872))])
        #expect(dockHidden?.frame.minY == 4)
        #expect(CornerDock.redock(corner: .bottomLeft, screenID: nil, screens: []) == nil)
    }

    /// Small and large screens (a 1024 × 640 scaled display, a 6K display, and a phone-narrow 390 pt frame as the
    /// extreme): the tab stays its size and flush in every corner.
    @Test func smallAndLargeScreens() {
        let screens = [CGRect(x: 0, y: 0, width: 1024, height: 616), CGRect(x: 0, y: 80, width: 6016, height: 3280),
                       CGRect(x: 0, y: 0, width: 390, height: 800)]
        for v in screens {
            for corner in ScreenCorner.allCases {
                let f = CornerDock.frame(corner, in: v)
                #expect(f.size == CornerDock.size)
                #expect(v.contains(f))
                #expect(corner.isLeft ? f.minX == v.minX : f.maxX == v.maxX)
                #expect(corner.isBottom ? f.minY == v.minY : f.maxY == v.maxY)
                let center = CGPoint(x: f.midX, y: f.midY)
                #expect(CornerDock.nearest(to: center, in: v) == corner)
            }
        }
    }

    @Test func clicksAreNotDragsAndDragsStayOnTheDesktop() {
        #expect(!CornerDock.isDrag(from: .zero, to: CGPoint(x: 2, y: 2)))
        #expect(CornerDock.isDrag(from: .zero, to: CGPoint(x: 4, y: 0)))
        let desktop = laptop
        let inside = CornerDock.dragOrigin(pointer: CGPoint(x: 500, y: 400), grab: CGPoint(x: 10, y: 12), desktop: desktop)
        #expect(inside == CGPoint(x: 490, y: 388))
        let past = CornerDock.dragOrigin(pointer: CGPoint(x: -300, y: 5000), grab: CGPoint(x: 10, y: 12), desktop: desktop)
        #expect(past == CGPoint(x: 0, y: 900 - CornerDock.size.height))
    }

    @Test func badgeStatesCoverEmptyLoadingAndError() {
        #expect(CornerBadgeState.from(phase: .idle, missing: nil) == .idle)
        #expect(CornerBadgeState.from(phase: .idle, missing: "Turn on Accessibility") == .setup("Turn on Accessibility"))
        #expect(CornerBadgeState.from(phase: .transcribing(answering: nil), missing: nil) == .working)
        let failure = DictationSession.Failure(error: .nothingHeard, words: nil, text: nil)
        #expect(CornerBadgeState.from(phase: .failed(failure), missing: nil) == .failed(SottoError.nothingHeard.title))
        // An error outranks a missing permission while it's showing; idle with a gap is the empty state.
        #expect(CornerBadgeState.from(phase: .failed(failure), missing: "Turn on Accessibility") == .failed(SottoError.nothingHeard.title))
        #expect(!CornerBadgeState.idle.help.isEmpty)
    }

    @Test func settingsDefaultToBottomLeftAndOlderSettingsStillLoad() throws {
        let d = AppSettings.default
        // Opt-in: nothing is on screen until the talk key is down.
        #expect(!d.cornerIcon.shown)
        #expect(d.cornerIcon.corner == .bottomLeft)
        #expect(d.cornerIcon.screenID == nil)
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"onboardingComplete": true}"#.utf8))
        #expect(old.cornerIcon == d.cornerIcon)
        var moved = d
        moved.cornerIcon = CornerIcon(shown: true, corner: .topRight, screenID: "2")
        let round = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(moved))
        #expect(round.cornerIcon.corner == .topRight)
        #expect(round.cornerIcon.screenID == "2")
        #expect(round.cornerIcon.shown)
        // A build that showed it by default wrote `shown: true`; that doesn't opt in.
        let earlier = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"cornerIcon": {"shown": true, "corner": "topRight"}}"#.utf8))
        #expect(!earlier.cornerIcon.shown)
        #expect(earlier.cornerIcon.corner == .topRight)
    }

    /// Plays a whole gesture: press on the tab, move the pointer along `path` in steps, release. Returns where the
    /// tab ends up.
    func play(from start: CGRect, to end: CGPoint, frames: [CGRect], visible: [CGRect], steps: Int = 24) -> (CornerDrag.Release, CGRect) {
        var drag = CornerDrag()
        var frame = start
        let pointer0 = CGPoint(x: start.midX, y: start.midY)
        drag.press(at: pointer0, frame: frame)
        let desktop = frames.reduce(CGRect.null) { $0.union($1) }
        for i in 1...steps {
            let t = Double(i) / Double(steps)
            let p = CGPoint(x: pointer0.x + (end.x - pointer0.x) * t, y: pointer0.y + (end.y - pointer0.y) * t)
            if let origin = drag.move(to: p, desktop: desktop) { frame.origin = origin }
        }
        let release = drag.release(frame: frame, frames: frames, visible: visible)
        if case .dock(_, _, let docked) = release { frame = docked }
        return (release, frame)
    }

    /// The "done when", as gestures: from its home corner, drag the icon to each corner of the screen (and back
    /// again from each), and it docks flush there; the docked frame is a corner frame, never in between.
    @Test func draggingToEachCornerDocksItThere() {
        let v = laptopVisible
        let home = CornerDock.frame(.bottomLeft, in: v)
        let targets: [(CGPoint, ScreenCorner)] = [(CGPoint(x: 1380, y: 120), .bottomRight), (CGPoint(x: 60, y: 840), .topLeft),
                                                   (CGPoint(x: 1400, y: 850), .topRight), (CGPoint(x: 80, y: 110), .bottomLeft)]
        for (end, corner) in targets {
            let (release, frame) = play(from: home, to: end, frames: [laptop], visible: [v])
            #expect(release == .dock(screen: 0, corner: corner, frame: CornerDock.frame(corner, in: v)), "\(corner)")
            #expect(frame == CornerDock.frame(corner, in: v), "\(corner)")
            // And from that corner to every other corner.
            for (end2, corner2) in targets {
                let (_, frame2) = play(from: frame, to: end2, frames: [laptop], visible: [v])
                #expect(frame2 == CornerDock.frame(corner2, in: v), "\(corner) → \(corner2)")
            }
        }
    }

    @Test func letGoNearTheMiddleStillDocksInACorner() {
        let v = laptopVisible
        let (release, frame) = play(from: CornerDock.frame(.bottomLeft, in: v), to: CGPoint(x: 735, y: 480), frames: [laptop], visible: [v])
        guard case .dock(_, let corner, _) = release else { Issue.record("didn't dock"); return }
        #expect(corner == .topRight)
        #expect(frame == CornerDock.frame(.topRight, in: v))
    }

    @Test func aPressThatBarelyMovesIsAClickAndLeavesTheIconDocked() {
        let v = laptopVisible
        let home = CornerDock.frame(.bottomLeft, in: v)
        var drag = CornerDrag()
        drag.press(at: CGPoint(x: 20, y: 90), frame: home)
        #expect(drag.move(to: CGPoint(x: 22, y: 91), desktop: laptop) == nil)
        #expect(!drag.dragging)
        #expect(drag.release(frame: home, frames: [laptop], visible: [v]) == .click)
        // Released without a press: nothing.
        #expect(drag.release(frame: home, frames: [laptop], visible: [v]) == .none)
    }

    @Test func draggingAcrossToASecondDisplayDocksInItsCorner() {
        let external = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let externalVisible = CGRect(x: 1440, y: 0, width: 1920, height: 1055)
        let (release, frame) = play(from: CornerDock.frame(.bottomLeft, in: laptopVisible), to: CGPoint(x: 3300, y: 1000),
                                    frames: [laptop, external], visible: [laptopVisible, externalVisible])
        #expect(release == .dock(screen: 1, corner: .topRight, frame: CornerDock.frame(.topRight, in: externalVisible)))
        #expect(frame.maxX == externalVisible.maxX)
        #expect(frame.maxY == externalVisible.maxY)
    }
}
