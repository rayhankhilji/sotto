import Testing
@testable import SottoKit

@Suite struct SlotTreatmentTests {
    typealias T = SlotTreatment

    @Test func easeOutIsCubicAndReversesFromWhereItIs() {
        #expect(TextureTransition.ease(0) == 0 && TextureTransition.ease(1) == 1)
        #expect(abs(TextureTransition.ease(0.5) - 0.875) < 1e-12)
        var t = TextureTransition(at: 1).retargeted(0, at: 10, move: T.Move(0.32, delay: 0.06))
        #expect(t.value(at: 10.05) == 1)
        #expect(abs(t.value(at: 10.06 + 0.16) - (1 - 0.875)) < 1e-9)
        #expect(t.value(at: 11) == 0 && t.settled(at: 10.38) && !t.settled(at: 10.3))
        let mid = t.value(at: 10.2)
        t = t.retargeted(1, at: 10.2, move: T.Move(0.24))
        #expect(abs(t.value(at: 10.2) - mid) < 1e-12)
        #expect(t.value(at: 10.44) == 1 && t.end == 10.44)
        #expect(TextureTransition(at: 0.4).value(at: 99) == 0.4)
    }

    @Test func coversDissolveOnHoverAndStayRawOnceDone() {
        let cover = T.forSlot(.setupModel)
        #expect(cover.texture?.kind == .dither && cover.texture?.cell == 2)
        #expect(cover.veil(.init(), appeared: true) == 1)
        #expect(cover.veil(.init(hovered: true), appeared: true) == 0)
        #expect(cover.veil(.init(done: true), appeared: true) == 0)
        #expect(cover.startingVeil(.init(done: true)) == 0)
        let hoverIn = cover.move(from: .init(), to: .init(hovered: true), current: 1, target: 0)
        #expect(hoverIn == T.Move(0.32, delay: T.hoverIntent))
        #expect(cover.move(from: .init(hovered: true), to: .init(), current: 0, target: 1) == T.Move(0.24))
        #expect(cover.move(from: .init(), to: .init(done: true), current: 1, target: 0) == T.Move(0.6))
    }

    @Test func agentHeadersTurnToGlyphsOnHover() {
        let header = T.forSlot(.agentCodex)
        #expect(header.veil(.init(hovered: true), appeared: true) == 1)
        #expect(header.glyphVeil(.init(hovered: true)) == 1 && header.glyphVeil(.init()) == 0)
        #expect(header.hoverGlyphs?.cell == 6 && header.hoverGlyphs?.kind == .ascii)
        #expect(header.glyphMove(toward: 1) == T.Move(0.42, delay: T.hoverIntent))
        #expect(header.glyphMove(toward: 0) == T.Move(0.3))
    }

    @Test func stillSlotsAndAppearances() {
        #expect(T.forSlot(.plan).veil(.init(hovered: true), appeared: true) == 1)
        #expect(T.forSlot(.emptyLexicon).texture?.kind == .halftone)
        let empty = T.forSlot(.emptyHistory)
        #expect(empty.overPaper && empty.startingVeil(.init()) == 0 && empty.veil(.init(), appeared: true) == 1)
        #expect(empty.appear == T.Move(0.9))
        let onboarding = T.forSlot(.onboardWelcome)
        #expect(onboarding.texture?.cell == 3 && onboarding.startingVeil(.init()) == 1)
        #expect(onboarding.veil(.init(), appeared: true) == 0 && onboarding.appear == T.Move(0.9, delay: 0.15))
        #expect(T.forSlot(.agentGemini).glyphVeil(.init()) == 0)
    }

    @Test func theMicTestGrainsUpWithTheVoice() {
        let mic = T.forSlot(.onboardAccessibility, micTest: true)
        #expect(mic.drifts && !T.forSlot(.onboardAccessibility).drifts)
        #expect(mic.veil(.init(listening: 0.5), appeared: true) == 1)
        #expect(mic.veil(.init(), appeared: true) == 0)
        #expect(mic.move(from: .init(), to: .init(listening: 0.2), current: 0, target: 1) == T.Move(0.4))
        #expect(mic.move(from: .init(listening: 0.2), to: .init(), current: 1, target: 0) == T.Move(0.6))
        #expect(T.listeningSpread(level: 0) == 0.03 && abs(T.listeningSpread(level: 1) - 0.13) < 1e-12)
        #expect(T.listeningSpread(level: 4) == T.listeningSpread(level: 1))
    }
}
