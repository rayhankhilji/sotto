import XCTest
import Carbon.HIToolbox
@testable import Sotto

final class ShortcutTests: XCTestCase {
    func testExactMatchOnGenericModifiers() {
        XCTAssertTrue(Mods.fn.isSatisfied(by: [.fn]))
        XCTAssertFalse(Mods.fn.isSatisfied(by: [.fn, .control]), "fn must not fire when fn+⌃ (command mode) is held")
        XCTAssertTrue(Mods([.fn, .control]).isSatisfied(by: [.fn, .control]))
    }

    func testSideSpecificModifiers() {
        XCTAssertTrue(Mods.rightOption.isSatisfied(by: [.rightOption]))
        XCTAssertFalse(Mods.rightOption.isSatisfied(by: [.option]), "left ⌥ must not trigger a right-⌥ binding")
        XCTAssertTrue(Mods.option.isSatisfied(by: [.rightOption]), "generic ⌥ accepts either side")
    }

    func testHoldStaysAliveWithExtraModifiers() {
        XCTAssertTrue(Mods.fn.isContained(in: [.fn, .control]))
        XCTAssertFalse(Mods.fn.isContained(in: [.control]))
    }

    func testFlagsDecodeRightOption() {
        // maskAlternate + device bit for right option (0x40).
        let flags = CGEventFlags(rawValue: CGEventFlags.maskAlternate.rawValue | 0x40)
        XCTAssertEqual(Mods.from(cgFlags: flags), [.rightOption])
    }

    func testPlaceholdersNeverFire() {
        var set = ShortcutSet.defaults
        set.bindings[.pasteLast, default: []].append(KeyCombo(mods: [], keyCode: nil))
        XCTAssertEqual(set.combos(.pasteLast).count, 1)
        XCTAssertEqual(set.editableCombos(.pasteLast).count, 2)
    }

    func testConflictDetection() {
        let set = ShortcutSet.defaults
        XCTAssertEqual(set.conflict(for: .pasteLast, excluding: .quickNote), .pasteLast)
        XCTAssertNil(set.conflict(for: KeyCombo(mods: [.command, .shift], keyCode: UInt16(kVK_ANSI_K)), excluding: .quickNote))
    }

    func testLabelsAndPersistence() throws {
        XCTAssertEqual(KeyCombo.pasteLast.labels, ["⌃ Ctrl", "⌘ Cmd", "V"])
        XCTAssertEqual(KeyCombo.fnSpace.glyphs, ["fn", "Space"])
        let data = try JSONEncoder().encode(ShortcutSet.defaults)
        XCTAssertEqual(try JSONDecoder().decode(ShortcutSet.self, from: data), .defaults)
    }
}
