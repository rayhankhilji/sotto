import Foundation
import Testing
@testable import SottoKit

@Suite struct DictationCleanerTests {
    @Test(arguments: [
        // Fillers, wherever they fall, with the punctuation they carried.
        ("Um, so the meeting moved to Thursday.", "So the meeting moved to Thursday."),
        ("So, uh, we should, um, ship it.", "So, we should, ship it."),
        ("Ship it, um.", "Ship it."),
        ("Is it done, uh?", "Is it done?"),
        ("Hmm. Let me think.", "Let me think."),
        ("Umbrella stands by the door.", "Umbrella stands by the door."),
        // Comma-fenced "you know" and "like".
        ("It's, like, huge.", "It's huge."),
        ("I think, you know, we should wait.", "I think we should wait."),
        ("You know, it's fine.", "It's fine."),
        ("I like it.", "I like it."),
        ("You know the answer.", "You know the answer."),
        // Stutters and repeated phrases.
        ("The the cat sat.", "The cat sat."),
        ("I I think so.", "I think so."),
        ("We, we should go.", "We should go."),
        ("I want I want to go home.", "I want to go home."),
        ("Can you can you send it?", "Can you send it?"),
        ("the the the end", "The end"),
        // Repeats people mean.
        ("I know that that is true.", "I know that that is true."),
        ("It's very very good.", "It's very very good."),
        ("No, no, not that one.", "No, no, not that one."),
        ("Call five five five one two one two.", "Call five five five one two one two."),
        ("Go. Go.", "Go. Go."),
        ("Red, green, red, green.", "Red, green, red, green."),
        // False starts cut off mid-word.
        ("I was go- going to call.", "I was going to call."),
        ("Wh- what time is it?", "What time is it?"),
        ("A well-known fact.", "A well-known fact."),
        // "i", sentence capitals, spacing.
        ("i think i'm ready. i've checked.", "I think I'm ready. I've checked."),
        ("done. next we ship? yes! great", "Done. Next we ship? Yes! Great"),
        ("use it e.g. for logs", "Use it e.g. for logs"),
        ("iPhone sales are up.", "iPhone sales are up."),
        ("github.com is down", "github.com is down"),
        ("  hello   world  ", "Hello world"),
        ("hello , world .", "Hello, world."),
        ("", ""),
        ("um", ""),
    ] as [(String, String)])
    func cleans(_ input: String, _ expected: String) {
        #expect(DictationCleaner.clean(input) == expected)
    }

    @Test func neverRewordsCleanText() {
        let clean = "Can you move the standup to 10:30 tomorrow? Bring the Q3 numbers, and invite Priya."
        #expect(DictationCleaner.clean(clean) == clean)
    }

    /// Measured, not just asserted: the cleaner runs on every dictation, after the recogniser finishes. The best of
    /// ten batches counts, so other suites running in parallel on a shared CI runner don't decide the result.
    @Test func cleansAParagraphInWellUnderAMillisecond() {
        let paragraph = String(repeating: "Um, so I I think we should, you know, move the the standup to Thursday, uh, because the "
            + "design review runs long. i'll send the notes after. ", count: 4) // 4 × 31 = 124 words
        let batches = 10, runs = 200
        var length = 0
        var best = Double.infinity
        for _ in 0..<batches {
            let start = Date()
            for _ in 0..<runs { length += DictationCleaner.clean(paragraph).count }
            best = min(best, Date().timeIntervalSince(start) / Double(runs))
        }
        print("DictationCleaner: \(String(format: "%.1f", best * 1_000_000)) µs per 124-word paragraph (best of \(batches) × \(runs))")
        #expect(length > 0)
        #expect(best < 0.001)
    }
}
