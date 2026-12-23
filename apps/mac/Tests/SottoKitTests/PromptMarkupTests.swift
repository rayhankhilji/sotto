import Foundation
import Testing
@testable import SottoKit

/// The card's prompt rendering (`PromptMarkup`): Markdown and XML markers never show raw, and the added terms'
/// underlines still land on their words.
@Suite struct PromptMarkupTests {
    static let prompt = """
        ## Goal
        Add **volumetric lighting** to `PoolHall.tsx` so the lamps cast beams.

        - Keep the `frame budget` under 16 ms
        - Use a **scattering volume** or a cheaper pass

        ```ts
        const fog = new Fog(0x111111)
        ```
        Done when the beams show.
        """
    static let terms = [TermUse(term: "volumetric lighting", entryId: "g/vl", settles: "beams"),
                        TermUse(term: "frame budget", entryId: "g/fb", settles: "cost")]

    /// The runs as `[style]text{term}`, one per line, for reading in a failure and in the report.
    static func dump(_ runs: [PromptMarkup.Run]) -> String {
        runs.map { r in
            var tags: [String] = []
            if r.style.contains(.heading) { tags.append("heading") }
            if r.style.contains(.bold) { tags.append("bold") }
            if r.style.contains(.code) { tags.append("code") }
            if r.style.contains(.codeBlock) { tags.append("block") }
            if r.style.contains(.tag) { tags.append("tag") }
            if r.style.contains(.marker) { tags.append("bullet") }
            let term = r.term.map { "{term \($0)}" } ?? ""
            return "[\(tags.joined(separator: ","))]\(r.text.debugDescription)\(term)"
        }.joined(separator: "\n")
    }

    @Test func markersNeverShowRaw() {
        let shown = PromptMarkup.shownText(Self.prompt)
        #expect(!shown.contains("`"))
        #expect(!shown.contains("**"))
        #expect(!shown.contains("## "))
        #expect(!shown.contains("- "))
        #expect(shown.contains("• Keep the frame budget under 16 ms"))
        #expect(shown.hasPrefix("Goal\nAdd volumetric lighting to PoolHall.tsx so the lamps cast beams."))
        // The fence lines go; the code inside stays, as a block.
        #expect(shown.contains("const fog = new Fog(0x111111)\nDone when"))
        #expect(!shown.contains("```"))
    }

    @Test func stylesFollowTheMarkers() {
        let runs = PromptMarkup.runs(Self.prompt, terms: Self.terms)
        #expect(runs.first == .init(text: "Goal", style: .heading))
        #expect(runs.contains(.init(text: "PoolHall.tsx", style: .code)))
        #expect(runs.contains(.init(text: "scattering volume", style: .bold)))
        #expect(runs.contains(.init(text: "• ", style: .marker)))
        #expect(runs.contains(.init(text: "const fog = new Fog(0x111111)", style: .codeBlock)))
    }

    @Test func termsKeepTheirUnderlinesInsideMarkup() {
        let runs = PromptMarkup.runs(Self.prompt, terms: Self.terms)
        // Inside bold, and inside inline code: the term is its own run, styled and numbered.
        #expect(runs.contains(.init(text: "volumetric lighting", style: .bold, term: 0)))
        #expect(runs.contains(.init(text: "frame budget", style: .code, term: 1)))
        #expect(runs.compactMap(\.term) == [0, 1])
    }

    /// Vocabulary upgrades are marked on the prompt's own word, first occurrence only, through the markup; one that
    /// is also an added term rides on the term's underline.
    @Test func upgradesAreMarkedWhereThePromptUsesTheTerm() {
        let upgrades = [VocabularyUpgrade(said: "light rays", term: "volumetric lighting", why: "Light visible as it passes through haze."),
                        VocabularyUpgrade(said: "a fancier pass", term: "scattering volume", why: "A volume that scatters light."),
                        VocabularyUpgrade(said: "glowy bits", term: "bloom", why: "Bright areas bleed light.")]
        let runs = PromptMarkup.runs(Self.prompt, terms: Self.terms, upgrades: upgrades)
        #expect(runs.contains(.init(text: "volumetric lighting", style: .bold, term: 0, upgrade: 0)))
        #expect(runs.contains(.init(text: "scattering volume", style: .bold, term: nil, upgrade: 1)))
        #expect(runs.contains(.init(text: "frame budget", style: .code, term: 1)))
        // Not in the prompt: nothing marked.
        #expect(!runs.contains { $0.upgrade == 2 })
        #expect(runs.compactMap(\.term) == [0, 1])
        #expect(runs.compactMap(\.upgrade) == [0, 1])
        // The coach has upgrades and no terms.
        let coach = PromptMarkup.runs("Fix the layout shift (CLS) on cards. The layout shift (CLS) is worst on mobile.",
                                      terms: [], upgrades: [VocabularyUpgrade(said: "jumping", term: "layout shift (CLS)", why: "x")])
        #expect(coach.filter(\.marked).map(\.text) == ["layout shift (CLS)"])
        #expect(PromptMarkup.shownText("a b") == PromptMarkup.runs("a b", terms: [], upgrades: upgrades).map(\.text).joined())
    }

    @Test func upgradeNotesSayWhatYouSaidAndWhy() {
        let u = VocabularyUpgrade(said: "jump around when it loads", term: "layout shift (CLS)", why: "Content moving after it first appears. ")
        #expect(PromptMarkup.upgradeNote(u) == "you said \u{2018}jump around when it loads\u{2019} \u{00B7} Content moving after it first appears.")
        #expect(PromptMarkup.upgradeNote(u, verb: "wrote").hasPrefix("you wrote \u{2018}jump"))
        #expect(PromptMarkup.upgradeNote(VocabularyUpgrade(said: "x", term: "y", why: " ")) == "you said \u{2018}x\u{2019}")
    }

    @Test func claudeXmlSectionsStayQuiet() {
        let xml = "<goal>\nBuild a first-person walk\n</goal>\n<done_when>\n- It runs\n</done_when>"
        let runs = PromptMarkup.runs(xml, terms: [])
        #expect(runs.first == .init(text: "<goal>", style: .tag))
        #expect(runs.contains(.init(text: "</done_when>", style: .tag)))
        #expect(PromptMarkup.shownText(xml) == "<goal>\nBuild a first-person walk\n</goal>\n<done_when>\n• It runs\n</done_when>")
    }

    @Test func plainProseIsUntouched() {
        let prose = "Rework the lighting.\n\nDone when:\n- The lamp lights the felt.\n- It stays smooth at 2 * 3 = 6."
        #expect(PromptMarkup.shownText(prose) == "Rework the lighting.\n\nDone when:\n• The lamp lights the felt.\n• It stays smooth at 2 * 3 = 6.")
        // Unclosed markers stay as text, and snake_case or a lone star isn't emphasis.
        #expect(PromptMarkup.shownText("use `foo and **bar") == "use `foo and **bar")
        #expect(PromptMarkup.shownText("rename done_when_ok") == "rename done_when_ok")
        #expect(PromptMarkup.shownText("") == "")
    }

    @Test func tildeFencesAndFencesInsideText() {
        let t = "Selected text:\n~~~~\nlet a = \"```\"\n~~~~\nThen fix it."
        #expect(PromptMarkup.shownText(t) == "Selected text:\nlet a = \"```\"\nThen fix it.")
    }

    @Test func dumpBeforeAndAfter() {
        // Before: the card drew `PromptSegments` (plain text and terms) verbatim.
        let before = PromptSegments.split(Self.prompt, terms: Self.terms).map { s -> String in
            if case .term(let i) = s.kind { return "[]\(s.text.debugDescription){term \(i)}" }
            return "[]\(s.text.debugDescription)"
        }.joined(separator: "\n")
        let after = Self.dump(PromptMarkup.runs(Self.prompt, terms: Self.terms))
        print("PROMPT-RENDER BEFORE\n\(before)\nPROMPT-RENDER AFTER\n\(after)\nPROMPT-RENDER END")
        #expect(before.contains("**"))
        #expect(!after.contains("**"))
    }
}
