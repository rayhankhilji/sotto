import Foundation
import Testing
@testable import SottoKit

/// Context pack v2's project pick, as the overlay chip shows it and `context.gather` asks for it.
@Suite struct ProjectChipTests {
    static let packJSON = """
    {"gatheredAt":"2026-12-16T10:00:00Z","version":2,
     "project":{"name":"pool-hall","root":"/Users/a/pool-hall","github":"a/pool-hall","source":"browser","confidence":0.82,
                "used":true,"reason":"tab title names pool-hall",
                "alternatives":[{"name":"sotto","root":"/Users/a/sotto","confidence":0.4}]},
     "notes":["GitHub: still loading", " "],"code":[{"path":"src/a.ts","why":["named"]}]}
    """

    @Test func packV2DecodesItsProjectAndNotes() throws {
        let pack = try JSONDecoder().decode(ContextPack.self, from: Data(Self.packJSON.utf8))
        #expect(pack.project?.name == "pool-hall" && pack.project?.used == true && pack.project?.source == "browser")
        #expect(pack.project?.alternatives.first?.root == "/Users/a/sotto")
        #expect(ProjectChip.note(pack.notes) == "GitHub: still loading")
        // The pack goes back to the engine byte for byte, unknown fields included.
        #expect(try JSONValue.from(pack)["code"] != nil)
        // Older engines and odd shapes leave the rest of the pack alone.
        let old = try JSONDecoder().decode(ContextPack.self, from: Data(#"{"gatheredAt":"x","project":"nope","notes":7}"#.utf8))
        #expect(old.project == nil && old.notes.isEmpty)
    }

    @Test func chipSaysUsingOrAsks() throws {
        let pack = try JSONDecoder().decode(ContextPack.self, from: Data(Self.packJSON.utf8))
        let using = try #require(ProjectChip(pack.project))
        #expect(using.title == "Using pool-hall" && using.used)
        #expect(using.choices == [.init(name: "sotto", project: "/Users/a/sotto")])

        let unsure = ProjectPick(name: "pool-hall", root: "/Users/a/pool-hall", source: "browser", confidence: 0.3, used: false,
                                 reason: "most recent project (2 h ago)", alternatives: [.init(name: "sotto", root: "/Users/a/sotto", confidence: 0.2)])
        let ask = try #require(ProjectChip(unsure))
        #expect(ask.title == "Which project?" && !ask.used)
        #expect(ask.choices.map(\.project) == ["/Users/a/pool-hall", "/Users/a/sotto"])
        #expect(ProjectChip(nil) == nil)
        #expect(ProjectChip.note([]) == nil)
        #expect(ProjectChip.note(["GitHub: still loading", "No repo context: nothing matched"]) == "GitHub: still loading · No repo context: nothing matched")
    }

    @Test func gatherSendsTheWindowThePageAndThePick() throws {
        let editor = Situation.resolve(bundleId: "com.microsoft.VSCode", name: "Code", terminal: nil, cwd: nil, focus: .chat,
                                       windowTitle: "Shader.swift — pool-hall")
        #expect(editor.windowTitle == "Shader.swift — pool-hall" && editor.page == nil)
        let params = try JSONValue.from(RPC.ContextGather.Params(editor, project: "/Users/a/pool-hall"))
        #expect(params["windowTitle"] == "Shader.swift — pool-hall" && params["project"] == "/Users/a/pool-hall")
        #expect(params["page"] == nil)

        let page = BrowserPage(url: "https://claude.ai/chat/1", title: "Fix the cue - Claude")
        let tab = Situation.resolve(bundleId: "com.google.Chrome", name: "Chrome", terminal: nil, cwd: nil, focus: .unknown,
                                    page: page, windowTitle: "Fix the cue - Claude - Google Chrome")
        #expect(tab.page == page && tab.windowTitle == nil)
        let web = try JSONValue.from(RPC.ContextGather.Params(tab))
        #expect(web["page"] == ["url": "https://claude.ai/chat/1", "title": "Fix the cue - Claude"])
        #expect(web["project"] == nil)
    }

    @Test func picksAreRememberedPerTabAndWindow() {
        let tab = Situation(app: AppContext(bundleId: "com.google.Chrome"), cwd: nil, route: .dictate,
                            page: BrowserPage(url: "https://claude.ai/chat/1", title: "Fix the cue - Claude"))
        let otherChat = Situation(app: AppContext(bundleId: "com.google.Chrome"), cwd: nil, route: .dictate,
                                  page: BrowserPage(url: "https://claude.ai/chat/2", title: "Landing page - Claude"))
        let sameChatSafari = Situation(app: AppContext(bundleId: "com.apple.Safari"), cwd: nil, route: .dictate,
                                       page: BrowserPage(url: "https://claude.ai/chat/9", title: "Fix the cue - Claude"))
        let terminal = Situation(app: AppContext(bundleId: "com.apple.Terminal"), cwd: "/r", route: .dictate, windowTitle: "zsh")
        let editor = Situation(app: AppContext(bundleId: "dev.zed.Zed"), cwd: nil, route: .dictate, windowTitle: "pool-hall")
        var memory = ProjectMemory()
        memory.remember("/Users/a/pool-hall", for: tab)
        memory.remember("/Users/a/sotto", for: editor)
        memory.remember("/x", for: terminal)
        #expect(memory.pick(for: tab) == "/Users/a/pool-hall")
        #expect(memory.pick(for: sameChatSafari) == "/Users/a/pool-hall") // same host and title
        #expect(memory.pick(for: otherChat) == nil)
        #expect(memory.pick(for: editor) == "/Users/a/sotto")
        #expect(memory.pick(for: terminal) == nil) // a cwd decides on its own
    }
}
