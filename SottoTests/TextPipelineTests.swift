import XCTest
@testable import Sotto

@MainActor
final class TextPipelineTests: XCTestCase {
    func testCleanupRemovesFillersAndArtifacts() {
        XCTAssertEqual(Cleanup.apply("um so [BLANK_AUDIO] I think uh we should go"), "So I think we should go")
        XCTAssertEqual(Cleanup.apply("first line new line second line"), "First line\nSecond line")
        XCTAssertEqual(Cleanup.apply("hello , world"), "Hello, world")
    }

    func testDictionaryFixesMisspellingsAndCasing() {
        let entries: [DictionaryApplier.Entry] = [.init(word: "in my opinion", misspelling: "imo"), .init(word: "Sotto", misspelling: nil)]
        XCTAssertEqual(DictionaryApplier.apply("imo sotto is great", entries: entries), "in my opinion Sotto is great")
        XCTAssertEqual(DictionaryApplier.apply("imovie stays", entries: entries), "imovie stays")
    }

    func testSnippetExpansion() {
        let s = [SnippetExpander.Item(trigger: "my email", expansion: "alex@sotto.app")]
        XCTAssertEqual(SnippetExpander.apply("My email.", snippets: s), "alex@sotto.app")
        XCTAssertEqual(SnippetExpander.apply("send it to my email please", snippets: s), "send it to alex@sotto.app please")
    }

    func testToneFormatting() {
        XCTAssertEqual(ToneFormatter.apply("See you soon.", tone: .casual), "See you soon")
        XCTAssertEqual(ToneFormatter.apply("See you soon. Bye.", tone: .veryCasual), "see you soon bye")
        XCTAssertEqual(ToneFormatter.apply("That was great.", tone: .excited), "That was great!")
    }

    func testPolishSanityRejectsAnswers() {
        XCTAssertTrue(DictationController.isSanePolish(original: "lets meet at two no three", polished: "Let's meet at 3."))
        XCTAssertFalse(DictationController.isSanePolish(original: "what is the capital of France",
            polished: "The capital of France is Paris. It is known for the Eiffel Tower, the Louvre, fine cuisine and much more besides."))
    }

    func testJoinWithExistingText() {
        XCTAssertEqual(DictationController.joinWithExisting("And then we left.", before: "We ate"), " and then we left.")
        XCTAssertEqual(DictationController.joinWithExisting("Hello.", before: "Done. "), "Hello.")
        XCTAssertEqual(DictationController.joinWithExisting("Hello.", before: nil), "Hello.")
    }

    func testCorrectionLearner() {
        let fixes = CorrectionLearner.corrections(inserted: "Meeting with Shivon at noon today",
                                                  fieldNow: "Meeting with Siobhan at noon today")
        XCTAssertEqual(fixes, [.init(heard: "Shivon", fixed: "Siobhan")])
        XCTAssertTrue(CorrectionLearner.corrections(inserted: "Hello there friend", fieldNow: "Completely different text now").isEmpty)
    }

    func testStripWrapping() {
        XCTAssertEqual(DictationController.stripWrapping("Output: \"Hi there\""), "Hi there")
    }
}

final class HardwareTests: XCTestCase {
    private func profile(arm: Bool, chip: String, ram: Int, pcores: Int) -> HardwareProfile {
        HardwareProfile(isAppleSilicon: arm, chipName: chip, memoryGB: ram, performanceCores: pcores, totalCores: pcores, freeDiskBytes: 100_000_000_000)
    }

    func testRecommendations() {
        XCTAssertEqual(HardwareProfiler.recommend(for: profile(arm: false, chip: "Intel(R) Core(TM) i5-1038NG7", ram: 16, pcores: 4)).tier, .light)
        XCTAssertEqual(HardwareProfiler.recommend(for: profile(arm: true, chip: "Apple M1", ram: 8, pcores: 4)).tier, .balanced)
        XCTAssertEqual(HardwareProfiler.recommend(for: profile(arm: true, chip: "Apple M3 Max", ram: 36, pcores: 12)).tier, .studio)
    }

    func testIntelChipLabel() {
        XCTAssertEqual(profile(arm: false, chip: "Intel(R) Core(TM) i5-1038NG7 CPU", ram: 16, pcores: 4).shortChip, "Intel Core i5")
    }
}

@MainActor
final class PolishGuardTests: XCTestCase {
    func testRejectsEchoedExample() {
        XCTAssertFalse(DictationController.isSanePolish(original: "hey team I'm running ten minutes late start without me",
                                                        polished: "Let's meet on Tuesday at 3 and bring the deck."))
    }
    func testRejectsAnsweredQuestion() {
        XCTAssertFalse(DictationController.isSanePolish(original: "what is the capital of france", polished: "The capital of France is Paris."))
    }
}
