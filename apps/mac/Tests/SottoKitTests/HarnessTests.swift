import Foundation
import Testing
@testable import SottoKit

/// The Agents page and Home over the target catalog: what's in use, the rest grouped and searchable, and each
/// harness's icon, painting and name.
@Suite struct HarnessTests {
    @Test func installedFindsAppsAndCLIs() {
        let apps: Set<String> = ["com.t3tools.t3code", "com.openai.chat"]
        let files: Set<String> = ["/opt/homebrew/bin/claude", "/usr/local/bin/qwen", "/usr/local/bin/zsh"]
        let found = HarnessUse.installed(appExists: apps.contains, isExecutable: files.contains,
                                         directories: ["/opt/homebrew/bin", "/usr/local/bin"])
        #expect(Set(found.map(\.id)) == ["claude-code", "qwen-code", "t3-code", "chatgpt-classic"])
        // Catalog order, not discovery order.
        #expect(found.map(\.id) == TargetCatalog.entries.map(\.id).filter { Set(found.map(\.id)).contains($0) })
    }

    @Test func inUseIsSeenThenInstalledThenTheDefault() {
        let installed = ["amp", "claude-code"].map(harness)
        let used = HarnessUse.inUse(seen: ["deepseek-web", "claude-code", "deepseek-web", "nope"], installed: installed, defaultAgent: .codex)
        #expect(used.map(\.id) == ["deepseek-web", "claude-code", "amp", "codex"])
        #expect(HarnessUse.inUse(seen: [], installed: [], defaultAgent: .claudeCode).map(\.id) == ["claude-code", "codex", "cursor", "gemini-cli"])
    }

    @Test func seenComesFromHistoryNewestFirst() {
        let old = HistoryEntry(date: Date(timeIntervalSince1970: 1), utterance: "a", text: "a", kind: .prompt, target: Target(agent: .codex))
        let new = HistoryEntry(date: Date(timeIntervalSince1970: 2), utterance: "b", text: "b", kind: .prompt,
                               target: Target(agent: .other, harness: "qwen-web"))
        let words = HistoryEntry(date: Date(timeIntervalSince1970: 3), utterance: "c", text: "c", kind: .dictation)
        #expect(HarnessUse.seen([old, words, new]) == ["qwen-web", "codex"])
        #expect(new.meta(calendar: TokenUsageTests.utc).hasPrefix("Qwen Chat · "))
    }

    @Test func theRestIsGroupedSearchableAndLeavesOutWhatsShown() {
        let groups = HarnessUse.catalog(excluding: [harness("claude-code")], query: "")
        #expect(groups.map(\.group) == [.terminal, .desktop, .web])
        let all = groups.flatMap(\.entries).map(\.id)
        #expect(!all.contains("claude-code") && !all.contains("other") && all.contains("devin-desktop"))
        #expect(all.count == TargetCatalog.entries.count - 2)
        let terminal = groups[0].entries.map(\.name)
        #expect(terminal == terminal.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending })
        let qwen = HarnessUse.catalog(excluding: [], query: "qwen")
        #expect(qwen.flatMap(\.entries).map(\.id).sorted() == ["qwen-code", "qwen-desktop", "qwen-web"])
        #expect(HarnessUse.catalog(excluding: [], query: "deep chat").flatMap(\.entries).map(\.id) == ["deepseek-web"])
        #expect(HarnessUse.catalog(excluding: [], query: "zzz").isEmpty)
    }

    @Test func rowsSayWhatEachHarnessIs() {
        #expect(HarnessUse.detail(harness("qwen-code")) == "Coding agent · Qwen")
        #expect(HarnessUse.detail(harness("chatgpt-web")) == "Chat · OpenAI")
        #expect(HarnessUse.detail(harness("lovable")) == "App builder")
        #expect(HarnessUse.detail(harness("t3-code")) == "Runs other agents")
        #expect(HarnessUse.detail(harness("ollama")) == "Chat · Local models")
    }

    @Test func namesDropTheCatalogsNote() {
        #expect(harness("cursor").shortName == "Grok Build")
        #expect(harness("devin-desktop").shortName == "Devin Desktop")
        #expect(harness("grok-build-cli").shortName == "Grok Build")
        #expect(harness("qwen-code").shortName == "Qwen Code")
        #expect(Target(agent: .other, harness: "qwen-code").displayName == "Qwen Code")
        #expect(Target(agent: .other, harness: "made-up").displayName == "your agent")
        #expect(Target(agent: .codex).displayName == "Codex")
        #expect(PillLabel.compiling(stage: .render, place: nil, terms: nil, target: Target(agent: .other, harness: "deepseek-web"),
                                    dictating: false) == "Writing for DeepSeek chat")
    }

    /// Paintings by provider: Anthropic, OpenAI, xAI (Grok Build, formerly Cursor) and Google; the rest share one.
    @Test func paintingsFollowTheProvider() {
        #expect(ImageCatalog.Slot.agent(harness("claude-web")) == .agentClaudeCode)
        #expect(ImageCatalog.Slot.agent(harness("chatgpt-classic")) == .agentCodex)
        #expect(ImageCatalog.Slot.agent(harness("grok-build-cli")) == .agentCursor)
        #expect(ImageCatalog.Slot.agent(harness("grok-web")) == .agentCursor)
        #expect(ImageCatalog.Slot.agent(harness("cursor")) == .agentCursor)
        #expect(ImageCatalog.Slot.agent(harness("grok-build-web")) == .agentCursor)
        #expect(ImageCatalog.Slot.agent(harness("jules")) == .agentGemini)
        #expect(ImageCatalog.Slot.agent(harness("deepseek-web")) == .agentOther)
        #expect(ImageCatalog.Slot.agent(harness("vscode")) == .agentOther)
    }

    /// Bundled icons only for the agents Sotto ships one for; everything else is a neutral tile with an initial.
    @Test func iconsNeverInventALogo() {
        #expect(BrandIconCatalog.brand(for: harness("claude-code")) == .claude)
        #expect(BrandIconCatalog.brand(for: harness("claude-desktop")) == .claude)
        #expect(BrandIconCatalog.brand(for: harness("chatgpt-classic")) == .codex)
        #expect(BrandIconCatalog.brand(for: harness("vscode")) == .vscode)
        #expect(BrandIconCatalog.brand(for: harness("claude-web")) == nil)
        #expect(BrandIconCatalog.brand(for: harness("qwen-code")) == nil)
        #expect(harness("qwen-code").initial == "Q")
        #expect(harness("deepseek-web").initial == "D")
        #expect(harness("lovable").initial == "L")
    }
}
