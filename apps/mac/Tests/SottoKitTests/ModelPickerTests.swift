import Foundation
import Testing
@testable import SottoKit

/// Synthetic recordings of chat windows' Accessibility trees, in the shape `AXSnapshot` decodes. Shapes follow
/// what Chromium and WebKit expose for these pages (a web area, groups for divs, buttons and pop-up buttons for
/// controls, the composer as a focused text area); real trees differ per browser and are checked on a Mac
/// (BUILD.md 53).
private enum Fixture {
    /// claude.ai in Chrome: the picker is a pop-up button in the composer's toolbar that names itself by its text.
    static let claudeWeb = #"""
    {"role": "AXWindow", "title": "Claude", "children": [
      {"role": "AXGroup", "children": [
        {"role": "AXWebArea", "title": "Claude", "children": [
          {"role": "AXGroup", "description": "Sidebar", "children": [
            {"role": "AXButton", "title": "Claude"},
            {"role": "AXLink", "title": "Comparing Sonnet 4 and GPT-5"},
            {"role": "AXButton", "title": "New chat"}]},
          {"role": "AXGroup", "children": [
            {"role": "AXGroup", "children": [
              {"role": "AXGroup", "children": [{"role": "AXTextArea", "focused": true}]},
              {"role": "AXGroup", "children": [
                {"role": "AXButton", "description": "Add files and more"},
                {"role": "AXPopUpButton", "children": [{"role": "AXStaticText", "value": "Opus 5.5"}]},
                {"role": "AXButton", "description": "Send message"}]}]}]}]}]}]}
    """#

    /// chatgpt.com in Safari: the picker sits in the header, a few levels from the composer at the bottom, and says
    /// what it is in its description. Earlier answers mention other models in plain text.
    static let chatGPTWeb = #"""
    {"role": "AXWindow", "children": [
      {"role": "AXWebArea", "title": "ChatGPT", "children": [
        {"role": "AXGroup", "description": "main", "children": [
          {"role": "AXGroup", "children": [
            {"role": "AXButton", "description": "Model selector, current model is GPT-6.3 Thinking"},
            {"role": "AXButton", "description": "Share"}]},
          {"role": "AXGroup", "children": [
            {"role": "AXStaticText", "value": "GPT-6.2 Sol is faster for this, but…"},
            {"role": "AXButton", "description": "Copy"}]},
          {"role": "AXGroup", "children": [
            {"role": "AXGroup", "children": [
              {"role": "AXTextArea", "focused": true, "description": "Ask anything"}]},
            {"role": "AXButton", "description": "Send prompt"}]}]}]}]}
    """#

    /// chat.deepseek.com: "DeepThink" and "Search" toggles beside the composer, the model named in the header.
    static let deepSeek = #"""
    {"role": "AXWebArea", "title": "DeepSeek", "children": [
      {"role": "AXGroup", "children": [
        {"role": "AXGroup", "children": [{"role": "AXButton", "title": "DeepSeek-V4"}]},
        {"role": "AXGroup", "children": [
          {"role": "AXTextArea", "focused": true, "description": "Message DeepSeek"},
          {"role": "AXGroup", "children": [
            {"role": "AXButton", "title": "DeepThink"},
            {"role": "AXButton", "title": "Search"}]}]}]}]}
    """#

    /// chat.qwen.ai: a pop-up button whose title is the model.
    static let qwen = #"""
    {"role": "AXWebArea", "title": "Qwen Chat", "children": [
      {"role": "AXGroup", "children": [
        {"role": "AXPopUpButton", "title": "Qwen3-Max", "children": [{"role": "AXImage"}]},
        {"role": "AXGroup", "children": [
          {"role": "AXGroup", "children": [{"role": "AXTextArea", "focused": true}]}]}]}]}
    """#

    /// grok.com: the picker's title is the model, its description the control; a "Think" toggle sits next to it.
    static let grok = #"""
    {"role": "AXWebArea", "title": "Grok", "children": [
      {"role": "AXGroup", "children": [
        {"role": "AXTextArea", "focused": true, "description": "Ask Grok anything"},
        {"role": "AXGroup", "children": [
          {"role": "AXButton", "title": "Think"},
          {"role": "AXButton", "title": "Grok 5", "description": "Model select"}]}]}]}
    """#

    /// kimi.com: the button's text is split over two static texts.
    static let kimi = #"""
    {"role": "AXWebArea", "title": "Kimi", "children": [
      {"role": "AXGroup", "children": [
        {"role": "AXGroup", "children": [{"role": "AXTextArea", "focused": true}]},
        {"role": "AXButton", "children": [
          {"role": "AXStaticText", "value": "Kimi"},
          {"role": "AXStaticText", "value": "K2.7"}]}]}]}
    """#

    /// chat.z.ai: a menu button.
    static let zai = #"""
    {"role": "AXWebArea", "title": "Z.ai Chat", "children": [
      {"role": "AXGroup", "children": [
        {"role": "AXMenuButton", "title": "GLM-5.4"},
        {"role": "AXGroup", "children": [{"role": "AXTextArea", "focused": true}]}]}]}
    """#

    /// t3.chat: any provider's model, named in full.
    static let t3 = #"""
    {"role": "AXWebArea", "title": "T3 Chat", "children": [
      {"role": "AXGroup", "children": [
        {"role": "AXTextArea", "focused": true, "description": "Type your message here..."},
        {"role": "AXGroup", "children": [
          {"role": "AXButton", "title": "Claude Sonnet 5.5"},
          {"role": "AXButton", "description": "Attach"}]}]}]}
    """#

    /// The Claude desktop app with nothing focused: Electron puts the page deep under the window.
    static let claudeDesktop = #"""
    {"role": "AXWindow", "title": "Claude", "children": [
      {"role": "AXGroup", "children": [{"role": "AXGroup", "children": [{"role": "AXGroup", "children": [
        {"role": "AXWebArea", "children": [{"role": "AXGroup", "children": [{"role": "AXGroup", "children": [
          {"role": "AXGroup", "children": [{"role": "AXTextArea"}]},
          {"role": "AXGroup", "children": [{"role": "AXGroup", "children": [
            {"role": "AXPopUpButton", "title": "Sonnet 5.5"}]}]}]}]}]}]}]}]}]}
    """#

    /// The ChatGPT desktop app (native): the picker is a toolbar pop-up whose value is the model.
    static let chatGPTDesktop = #"""
    {"role": "AXWindow", "title": "ChatGPT", "children": [
      {"role": "AXToolbar", "children": [
        {"role": "AXPopUpButton", "value": "GPT-6.3 Instant"},
        {"role": "AXButton", "description": "New chat"}]},
      {"role": "AXSplitGroup", "children": [
        {"role": "AXScrollArea", "children": [{"role": "AXTextArea", "focused": true}]}]}]}
    """#

    /// gemini.google.com: the picker reads "Fast", which names no model.
    static let gemini = #"""
    {"role": "AXWebArea", "title": "Gemini", "children": [
      {"role": "AXGroup", "children": [
        {"role": "AXTextArea", "focused": true, "description": "Enter a prompt here"},
        {"role": "AXButton", "title": "Fast", "description": "Open mode picker"}]}]}
    """#

    /// Grok Build (formerly Cursor), Electron: the agent panel's composer with its model dropdown under it, which
    /// shows the model id as the app writes it.
    static let grokBuild = #"""
    {"role": "AXWindow", "title": "pool-hall — Grok Build", "children": [
      {"role": "AXGroup", "children": [
        {"role": "AXGroup", "description": "Editor content", "children": [{"role": "AXTextArea", "description": "Editor content"}]},
        {"role": "AXGroup", "description": "Agent", "children": [
          {"role": "AXGroup", "children": [
            {"role": "AXTextArea", "focused": true, "description": "Plan, search, build anything"},
            {"role": "AXGroup", "children": [
              {"role": "AXPopUpButton", "title": "Agent"},
              {"role": "AXPopUpButton", "children": [{"role": "AXStaticText", "value": "grok-5"}]},
              {"role": "AXButton", "description": "Send"}]}]}]}]}]}
    """#

    /// Devin Desktop (formerly Windsurf): the Cascade composer's model menu.
    static let devinDesktop = #"""
    {"role": "AXWindow", "title": "site — Devin Desktop", "children": [
      {"role": "AXGroup", "children": [
        {"role": "AXGroup", "description": "Cascade", "children": [
          {"role": "AXTextArea", "focused": true, "description": "Ask anything (⌘L)"},
          {"role": "AXGroup", "children": [
            {"role": "AXButton", "title": "Code"},
            {"role": "AXMenuButton", "title": "SWE-1.6"}]}]}]}]}
    """#

    /// T3 Code: a thread's composer with the model picker beside the send button.
    static let t3Code = #"""
    {"role": "AXWindow", "title": "T3 Code", "children": [
      {"role": "AXWebArea", "children": [
        {"role": "AXGroup", "children": [
          {"role": "AXGroup", "description": "Threads", "children": [{"role": "AXLink", "title": "Port the shader to WGSL"}]},
          {"role": "AXGroup", "children": [
            {"role": "AXTextArea", "focused": true, "description": "Ask for follow-up changes"},
            {"role": "AXGroup", "children": [
              {"role": "AXButton", "children": [{"role": "AXStaticText", "value": "GPT-6.3 Codex"}]},
              {"role": "AXButton", "description": "Send message"}]}]}]}]}]}
    """#

    /// paradev: each workspace's agent composer names its model in a pop-up button.
    static let paradev = #"""
    {"role": "AXWindow", "title": "paradev", "children": [
      {"role": "AXWebArea", "children": [
        {"role": "AXGroup", "children": [
          {"role": "AXGroup", "children": [
            {"role": "AXPopUpButton", "title": "Opus 5.5"},
            {"role": "AXTextArea", "focused": true, "description": "Message the agent"}]}]}]}]}
    """#

    /// Grok Build agents on the web (grok.com/build): the task composer's model menu.
    static let grokBuildWeb = #"""
    {"role": "AXWebArea", "title": "Grok Build", "children": [
      {"role": "AXGroup", "children": [
        {"role": "AXTextArea", "focused": true, "description": "Describe a task"},
        {"role": "AXGroup", "children": [
          {"role": "AXButton", "title": "pool-hall"},
          {"role": "AXMenuButton", "title": "Grok 5 Build"}]}]}]}
    """#

    // Coding agents' session pages. Not grounded: their docs (code.claude.com "Use Claude Code in the cloud",
    // learn.chatgpt.com "Codex cloud") say a session works in a GitHub repo you pick, but neither shows the
    // composer's controls or their Accessibility labels, and none of these apps is open source. Recorded on a Mac
    // before they're trusted (BUILD.md 53).

    /// claude.ai/code in Chrome: a session's composer with the repo it works in and the model, each a pop-up button
    /// naming itself by its text. The page title is "Claude Code" in every session.
    static let claudeCode = #"""
    {"role": "AXWebArea", "title": "Claude Code", "children": [
      {"role": "AXGroup", "description": "Sessions", "children": [
        {"role": "AXLink", "title": "Fix the checkout total"},
        {"role": "AXLink", "title": "acme/loop-pedal: tempo tap"}]},
      {"role": "AXGroup", "children": [
        {"role": "AXGroup", "children": [{"role": "AXTextArea", "focused": true, "description": "Reply to Claude"}]},
        {"role": "AXGroup", "children": [
          {"role": "AXPopUpButton", "children": [{"role": "AXStaticText", "value": "acme/shop"}]},
          {"role": "AXPopUpButton", "children": [{"role": "AXStaticText", "value": "Opus 5.5"}]},
          {"role": "AXButton", "description": "Send"}]}]}]}
    """#

    /// chatgpt.com/codex: the task composer's environment button shows the repo, and a branch button beside it.
    static let codexCloud = #"""
    {"role": "AXWebArea", "title": "Codex", "children": [
      {"role": "AXGroup", "children": [
        {"role": "AXTextArea", "focused": true, "description": "Describe a task"},
        {"role": "AXGroup", "children": [
          {"role": "AXButton", "description": "Environment", "children": [{"role": "AXStaticText", "value": "acme/loop-pedal"}]},
          {"role": "AXButton", "title": "main"},
          {"role": "AXButton", "title": "GPT-6.3 Codex"}]}]}]}
    """#

    /// app.devin.ai: the session header names the repo (as "Repository: owner/repo"), a few levels from the chat
    /// box at the bottom.
    static let devinWeb = #"""
    {"role": "AXWebArea", "title": "Devin", "children": [
      {"role": "AXGroup", "children": [
        {"role": "AXGroup", "children": [
          {"role": "AXMenuButton", "description": "Repository: acme/docs"},
          {"role": "AXButton", "title": "Share"}]},
        {"role": "AXGroup", "children": [
          {"role": "AXGroup", "children": [{"role": "AXTextArea", "focused": true, "description": "Message Devin"}]}]}]}]}
    """#

    static func tree(_ json: String) -> AXSnapshot {
        // Fixtures are literals in this file; a decoding failure is a broken test.
        try! JSONDecoder().decode(AXSnapshot.self, from: Data(json.utf8))
    }

    static func model(_ json: String) -> String? {
        let root = tree(json)
        let path = root.focusPath
        let fromWindow = path.count == 1
        return ModelPicker.find(path: path, limits: fromWindow ? .fromWindow : ModelPicker.Limits())
    }

    static func reading(_ json: String, repo: Bool = true) -> ModelPicker.Reading {
        let path = tree(json).focusPath
        return ModelPicker.read(path: path, limits: path.count == 1 ? .fromWindow : ModelPicker.Limits(), repo: repo)
    }
}

@Suite struct ModelPickerTests {
    static let sites: [(String, String, String?)] = [
        ("claude.ai", Fixture.claudeWeb, "Opus 5.5"),
        ("chatgpt.com", Fixture.chatGPTWeb, "GPT-6.3 Thinking"),
        ("chat.deepseek.com", Fixture.deepSeek, "DeepSeek-V4"),
        ("chat.qwen.ai", Fixture.qwen, "Qwen3-Max"),
        ("grok.com", Fixture.grok, "Grok 5"),
        ("kimi.com", Fixture.kimi, "Kimi K2.7"),
        ("chat.z.ai", Fixture.zai, "GLM-5.4"),
        ("t3.chat", Fixture.t3, "Sonnet 5.5"),
        ("Claude desktop", Fixture.claudeDesktop, "Sonnet 5.5"),
        ("ChatGPT desktop", Fixture.chatGPTDesktop, "GPT-6.3 Instant"),
        ("gemini.google.com", Fixture.gemini, nil),
        ("Grok Build", Fixture.grokBuild, "grok-5"),
        ("Devin Desktop", Fixture.devinDesktop, "SWE-1.6"),
        ("T3 Code", Fixture.t3Code, "GPT-6.3 Codex"),
        ("paradev", Fixture.paradev, "Opus 5.5"),
        ("grok.com/build", Fixture.grokBuildWeb, "Grok 5 Build"),
    ]

    @Test(arguments: sites.indices)
    func readsThePickerOnEachSite(_ i: Int) {
        let (site, json, expected) = Self.sites[i]
        #expect(Fixture.model(json) == expected, "\(site)")
    }

    @Test func recognisesModelNamesInLabels() {
        let cases: [(String, String?)] = [
            ("Opus 5.5", "Opus 5.5"),
            ("Model: GPT-6.3 Thinking ▾", "GPT-6.3 Thinking"),
            ("Switch model, current: DeepSeek-V4", "DeepSeek-V4"),
            ("Claude Opus 5.5", "Opus 5.5"),
            ("Qwen3-Max (Preview)", "Qwen3-Max Preview"),
            ("o3-pro", "o3-pro"),
            ("Gemini 4 Neon", "Gemini 4 Neon"),
            ("Kimi K2.7", "Kimi K2.7"),
            ("Grokking the docs 2", nil),
            ("Sonnet", nil),
            ("Claude", nil),
            ("New chat", nil),
            ("DeepThink (R1)", nil),
            (String(repeating: "a long label about GPT-6 ", count: 5), nil),
        ]
        for (text, expected) in cases {
            #expect(ModelLabel.recognize(text) == expected, "\(text)")
        }
    }

    /// Only controls count: a model named in an answer or a sidebar link is not the picker.
    @Test func ignoresTextAndLinks() {
        let tree = AXSnapshot("AXWebArea", [
            AXSnapshot("AXStaticText", value: "Try Opus 5.5 for this"),
            AXSnapshot("AXLink", title: "Grok 5 vs GPT-6.3"),
            AXSnapshot("AXTextArea", value: "rewrite this for GPT-6.3", focused: true),
        ])
        #expect(ModelPicker.find(path: tree.focusPath) == nil)
    }

    /// The picker nearest the composer wins over one elsewhere in the window.
    @Test func prefersThePickerNearestTheComposer() {
        let tree = AXSnapshot("AXWebArea", [
            AXSnapshot("AXGroup", [AXSnapshot("AXGroup", [AXSnapshot("AXButton", title: "GPT-6.2 Sol")])]),
            AXSnapshot("AXGroup", [
                AXSnapshot("AXTextArea", focused: true),
                AXSnapshot("AXButton", title: "Opus 5.5"),
            ]),
        ])
        #expect(ModelPicker.find(path: tree.focusPath) == "Opus 5.5")
    }

    @Test func staysWithinItsLimits() {
        var deep = AXSnapshot("AXButton", title: "Opus 5.5")
        for _ in 0..<10 { deep = AXSnapshot("AXGroup", [deep]) }
        let tree = AXSnapshot("AXWebArea", [deep, AXSnapshot("AXTextArea", focused: true)])
        // Ten levels down a sibling: past the depth searched under each ancestor.
        #expect(ModelPicker.find(path: tree.focusPath) == nil)
        let wide = ModelPicker.Limits(nodes: 400, depth: 12, ancestors: 14)
        #expect(ModelPicker.find(path: tree.focusPath, limits: wide) == "Opus 5.5")
        // Out of nodes, or out of time.
        let few = ModelPicker.Limits(nodes: 5, depth: 12, ancestors: 14)
        #expect(ModelPicker.find(path: tree.focusPath, limits: few) == nil)
        #expect(ModelPicker.find(path: tree.focusPath, limits: wide, expired: { true }) == nil)
    }

    /// A coding agent's session page shows its repo beside the composer; the same read picks it up.
    @Test func readsTheRepoButtonOnCodingAgentPages() {
        #expect(Fixture.reading(Fixture.claudeCode) == ModelPicker.Reading(model: "Opus 5.5", repo: "acme/shop"))
        #expect(Fixture.reading(Fixture.codexCloud) == ModelPicker.Reading(model: "GPT-6.3 Codex", repo: "acme/loop-pedal"))
        #expect(Fixture.reading(Fixture.devinWeb) == ModelPicker.Reading(model: nil, repo: "acme/docs"))
        // Asked for the model alone, it stops there, as before.
        #expect(Fixture.reading(Fixture.claudeCode, repo: false) == ModelPicker.Reading(model: "Opus 5.5"))
        #expect(Fixture.model(Fixture.claudeCode) == "Opus 5.5")
        // A sidebar link naming another repo is not a button.
        let links = AXSnapshot("AXWebArea", [
            AXSnapshot("AXLink", title: "acme/loop-pedal"),
            AXSnapshot("AXStaticText", value: "acme/loop-pedal"),
            AXSnapshot("AXTextArea", value: "move this to acme/loop-pedal", focused: true),
        ])
        #expect(ModelPicker.read(path: links.focusPath, repo: true) == ModelPicker.Reading())
        // A button that isn't "owner/repo" (Grok Build's "pool-hall") isn't one.
        #expect(Fixture.reading(Fixture.grokBuildWeb).repo == nil)
    }

    /// The repo search keeps to the model search's bounds: nodes, depth and deadline.
    @Test func repoSearchStaysWithinItsLimits() {
        var deep = AXSnapshot("AXButton", title: "acme/shop")
        for _ in 0..<10 { deep = AXSnapshot("AXGroup", [deep]) }
        let tree = AXSnapshot("AXWebArea", [deep, AXSnapshot("AXTextArea", focused: true), AXSnapshot("AXButton", title: "Opus 5.5")])
        #expect(ModelPicker.read(path: tree.focusPath, repo: true) == ModelPicker.Reading(model: "Opus 5.5"))
        let wide = ModelPicker.Limits(nodes: 400, depth: 12, ancestors: 14)
        #expect(ModelPicker.read(path: tree.focusPath, limits: wide, repo: true).repo == "acme/shop")
        let few = ModelPicker.Limits(nodes: 5, depth: 12, ancestors: 14)
        #expect(ModelPicker.read(path: tree.focusPath, limits: few, repo: true).repo == nil)
        #expect(ModelPicker.read(path: tree.focusPath, limits: wide, repo: true, expired: { true }) == ModelPicker.Reading())
    }

    @Test func recognisesOwnerRepoLabels() {
        let cases: [(String, String?)] = [
            ("acme/shop", "acme/shop"),
            ("acme/loop-pedal ▾", "acme/loop-pedal"),
            ("Repository: acme/docs", "acme/docs"),
            ("repo acme/shop.git", "acme/shop"),
            ("rayhan-k/sotto.app", "rayhan-k/sotto.app"),
            ("acme/shop · main", "acme/shop"),
            ("pool-hall", nil),
            ("1/2", nil),
            ("12/2026", nil),
            ("anthropic/claude-opus-5", nil),
            ("qwen/qwen3-coder", nil),
            ("acme/gpt-6-evals", "acme/gpt-6-evals"),
            ("https://github.com/acme/shop", nil),
            ("-acme/shop", nil),
            ("acme/shop/main", nil),
            ("Add files and more", nil),
            ("Opus 5.5", nil),
        ]
        for (text, expected) in cases {
            #expect(RepoLabel.recognize(text) == expected, "\(text)")
        }
    }

    /// Every label the fixtures read maps to a catalog model of the right provider with the engine's own
    /// normalisation (core/catalog.rs `normalise_model`), never to "unknown". Which model in the family is the
    /// catalog's call (catalog/models.json), so only the provider is pinned here.
    @Test func labelsMapToCatalogModels() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../catalog/models.json")
        let data = try Data(contentsOf: url.standardizedFileURL)
        struct Models: Decodable {
            struct Model: Decodable { let id: String; let match: String; let provider: String }
            let models: [Model]
        }
        let models = try JSONDecoder().decode(Models.self, from: data).models
        func normalise(_ s: String) -> String {
            var t = s.lowercased()
            t = t.replacingOccurrences(of: #"[._:\s]+"#, with: "-", options: .regularExpression)
            return t.replacingOccurrences(of: #"-+$"#, with: "", options: .regularExpression)
        }
        func model(_ label: String) -> Models.Model? {
            let name = normalise(label)
            return models.first { m in
                guard let re = try? NSRegularExpression(pattern: m.match) else { return false }
                return re.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
            }
        }
        let expected: [String: String] = [
            "Opus 5.5": "anthropic", "Sonnet 5.5": "anthropic", "GPT-6.3 Thinking": "openai", "GPT-6.3 Instant": "openai",
            "Kimi K2.7": "moonshot", "GLM-5.4": "zai", "DeepSeek-V4": "deepseek", "Qwen3-Max": "qwen", "Grok 5": "xai",
        ]
        for (label, provider) in expected {
            let found = model(label)
            #expect(found?.provider == provider, "\(label)")
            #expect(found?.id != "unknown", "\(label)")
        }
    }
}

@Suite struct ModelOnTargetTests {
    let chrome = "com.google.Chrome"

    func chat(_ url: String) -> Situation {
        Situation.resolve(bundleId: chrome, name: "Chrome", terminal: nil, cwd: nil, focus: .unknown,
                          page: BrowserPage(url: url, title: nil))
    }

    @Test func readsPickersOnlyInChats() {
        #expect(chat("https://claude.ai/new").readsModelPicker)
        #expect(chat("https://chat.deepseek.com/").readsModelPicker)
        // Google Docs dictates: no target, nothing to read.
        #expect(!chat("https://docs.google.com/document/d/1").readsModelPicker)
        let desktop = Situation.resolve(bundleId: "com.anthropic.claudefordesktop", name: "Claude", terminal: nil, cwd: nil,
                                        focus: .unknown)
        #expect(desktop.readsModelPicker)
        let terminal = Situation.resolve(bundleId: "com.mitchellh.ghostty", name: "Ghostty", terminal: harness("claude-code"),
                                         cwd: "/tmp", focus: .unknown)
        #expect(!terminal.readsModelPicker)
    }

    @Test func putsTheModelOnTheTargetOnce() {
        let s = chat("https://claude.ai/new").withModel("Opus 5.5")
        guard case .compile(let t) = s.route else { Issue.record("claude.ai should compile"); return }
        #expect(t.model == "Opus 5.5")
        #expect(t.harness == "claude-web")
        #expect(s.withModel("Sonnet 5.5") == s)
        #expect(s.sameExceptModel(chat("https://claude.ai/new")))
        #expect(!s.sameExceptModel(chat("https://chat.deepseek.com/")))
        let docs = chat("https://docs.google.com/document/d/1")
        #expect(docs.withModel("Opus 5.5") == docs)
    }

    @Test func pillNamesTheHarnessAndModel() {
        let claude: Target = harness("claude-web").target
        var withModel = claude
        withModel.model = "Opus 5.5"
        // The catalog's own names: claude.ai's is its host.
        #expect(claude.pillName == "claude.ai")
        #expect(withModel.pillName == "claude.ai · Opus 5.5")
        #expect(Target(agent: .other, model: "Sonnet 5.5", harness: "claude-desktop").pillName == "Claude desktop · Sonnet 5.5")
        #expect(Target(agent: .geminiCLI).pillName == "Gemini")
        #expect(Target(agent: .codex, model: "GPT-6.3 Thinking").pillName == "Codex · GPT-6.3 Thinking")
    }

    @Test func readsTheRepoButtonOnlyOnCodingAgentPages() {
        #expect(chat("https://claude.ai/code/session_A").readsRepoButton)
        #expect(chat("https://claude.ai/code").readsRepoButton)
        #expect(chat("https://chatgpt.com/codex/tasks/task_e_1").readsRepoButton)
        #expect(chat("https://app.devin.ai/sessions/abc").readsRepoButton)
        #expect(chat("https://jules.google.com/session/1").readsRepoButton)
        #expect(!chat("https://claude.ai/new").readsRepoButton)
        #expect(!chat("https://chatgpt.com/c/1").readsRepoButton)
        #expect(!chat("https://chat.deepseek.com/").readsRepoButton)
        #expect(!chat("https://docs.google.com/document/d/1").readsRepoButton)
    }

    /// The repo the page shows goes on the page, which changes the place: the context is gathered again, and it is
    /// sent to the engine as `page.repo`.
    @Test func aRepoRefineGathersAgain() throws {
        var session = DictationSession()
        let s = chat("https://claude.ai/code/session_A")
        _ = session.handle(.startHold(s))
        let refined = s.withPicker(ModelPicker.Reading(model: "Opus 5.5", repo: "acme/shop"))
        #expect(refined.page?.repo == "acme/shop")
        #expect(refined.withPicker(ModelPicker.Reading(repo: "acme/other")) == refined)
        #expect(s.withPicker(ModelPicker.Reading()) == s)
        let effects = session.handle(.refine(refined, session: session.session))
        #expect(effects.contains { if case .gatherContext = $0 { true } else { false } })
        let params = try JSONValue.from(RPC.ContextGather.Params(refined))
        #expect(params["page"] == ["url": "https://claude.ai/code/session_A", "repo": "acme/shop"])
    }

    /// A model arriving while listening refines the target without gathering context again.
    @Test func modelRefineKeepsTheContext() {
        var session = DictationSession()
        let s = chat("https://claude.ai/new")
        _ = session.handle(.startHold(s))
        let effects = session.handle(.refine(s.withModel("Opus 5.5"), session: session.session))
        #expect(!effects.contains { if case .gatherContext = $0 { true } else { false } })
        #expect(session.situation?.warmTarget?.model == "Opus 5.5")
    }
}

@Suite struct PackModelTests {
    @Test func readsModelIdsAsNames() {
        let cases: [(String, String?)] = [
            ("claude-opus-5-5", "Opus 5.5"),
            ("anthropic/claude-sonnet-5-5[1m]", "Sonnet 5.5"),
            ("gpt-6.2-sol", "GPT-6.2 Sol"),
            ("kimi-k2.7-code", "Kimi K2.7 Code"),
            ("qwen3-coder-plus", "Qwen3 Coder Plus"),
            ("deepseek-flash", "DeepSeek Flash"),
            ("glm-5.4", "GLM-5.4"),
            ("default", nil),
            ("auto", nil),
        ]
        for (id, expected) in cases {
            #expect(ModelLabel.display(id) == expected, "\(id)")
        }
    }

    @Test func pillShowsTheAgentsOwnModelForItsHarness() {
        let claude = Target(agent: .claudeCode)
        let read = ModelPick(id: "claude-opus-5-5", source: "session", harness: "claude-code")
        #expect(claude.pillName(packModel: read) == "Claude Code · Opus 5.5")
        // Read for another harness, or only the catalog's default: not shown.
        #expect(claude.pillName(packModel: ModelPick(id: "gpt-6.2-sol", source: "config", harness: "codex")) == "Claude Code")
        #expect(claude.pillName(packModel: ModelPick(id: "claude-opus-5-5", source: "default", harness: "claude-code")) == "Claude Code")
        // The chat picker's label wins.
        let picked = Target(agent: .claudeCode, model: "Sonnet 5.5", harness: "claude-web")
        #expect(picked.pillName(packModel: ModelPick(id: "claude-opus-5-5", source: "session", harness: "claude-web")) == "claude.ai · Sonnet 5.5")
    }

    @Test func packCarriesTheModel() throws {
        let json = #"{"gatheredAt": "2026-12-17T10:00:00Z", "model": {"id": "claude-opus-5-5", "source": "statusline", "harness": "claude-code"}}"#
        let pack = try JSONDecoder().decode(ContextPack.self, from: Data(json.utf8))
        #expect(pack.model == ModelPick(id: "claude-opus-5-5", source: "statusline", harness: "claude-code"))
        let odd = #"{"gatheredAt": "2026-12-17T10:00:00Z", "model": "claude"}"#
        #expect(try JSONDecoder().decode(ContextPack.self, from: Data(odd.utf8)).model == nil)
    }

    @Test func gatherNamesTheHarness() {
        let web = Situation.resolve(bundleId: "com.google.Chrome", name: "Chrome", terminal: nil, cwd: nil, focus: .unknown,
                                    page: BrowserPage(url: "https://chat.deepseek.com/", title: nil))
        #expect(RPC.ContextGather.Params(web).harness == "deepseek-web")
        let cli = Situation.resolve(bundleId: "com.mitchellh.ghostty", name: "Ghostty", terminal: harness("claude-code"), cwd: "/tmp",
                                    focus: .unknown)
        #expect(RPC.ContextGather.Params(cli).harness == "claude-code")
        let notes = Situation.resolve(bundleId: "com.apple.Notes", name: "Notes", terminal: nil, cwd: nil, focus: .unknown)
        #expect(RPC.ContextGather.Params(notes).harness == nil)
    }
}

/// The multi-model agent apps: their composers' pickers are read only when the composer has focus.
@Suite struct AgentAppModelTests {
    func app(_ bundleId: String, focus: EditorFocus) -> Situation {
        Situation.resolve(bundleId: bundleId, name: nil, terminal: nil, cwd: nil, focus: focus)
    }

    static let grokBuild = "com.todesktop.230313mzl4w4u92"
    static let devin = "com.exafunction.windsurf"
    static let t3Code = "com.t3tools.t3code"
    static let paradev = "com.superset.desktop"

    @Test func readsOnlyFromTheAgentsComposer() {
        // Editors: their agent's composer only.
        #expect(app(Self.grokBuild, focus: .chat).readsModelPicker)
        #expect(app(Self.devin, focus: .chat).readsModelPicker)
        #expect(!app(Self.grokBuild, focus: .codeEditor).readsModelPicker)
        #expect(!app(Self.grokBuild, focus: .unknown).readsModelPicker)
        #expect(!app(Self.devin, focus: .terminal).readsModelPicker)
        // Agent apps: anywhere but their code or terminals.
        #expect(app(Self.t3Code, focus: .chat).readsModelPicker)
        #expect(app(Self.paradev, focus: .unknown).readsModelPicker)
        #expect(!app(Self.paradev, focus: .terminal).readsModelPicker)
        #expect(!app(Self.t3Code, focus: .codeEditor).readsModelPicker)
    }

    /// With the code editor focused, the window's composer dropdown is right there, so only the gate keeps the
    /// read from running: the search itself would find it.
    @Test func editorFocusSendsNothing() {
        let editor = app(Self.grokBuild, focus: .codeEditor)
        #expect(!editor.readsModelPicker)
        #expect(editor.withModel(nil) == editor)
        guard case .dictate = editor.route else { Issue.record("code in Grok Build dictates"); return }
    }

    @Test func electronAppsBuildTheirTrees() {
        for id in [Self.grokBuild, Self.devin, "com.exafunction.windsurfNext", Self.t3Code, Self.paradev] {
            #expect(BrowserPageProbe.accessibilityAttributes(bundleId: id) == ["AXManualAccessibility"], "\(id)")
        }
    }

    @Test func multiModelHarnessesShowTheModelsProvider() {
        let cases: [(String, String, String?)] = [
            ("t3-code", "Opus 5.5", "anthropic"),
            ("paradev", "GPT-6.3 Codex", "openai"),
            ("cursor", "grok-5", "xai"),
            ("devin-desktop", "SWE-1.6", "cognition"),
            ("t3-chat", "DeepSeek-V4", "deepseek"),
            ("grok-build-web", "Kimi K2.7", "moonshot"),
            ("t3-code", "Mystery 3", nil),
        ]
        for (id, model, provider) in cases {
            var target = harness(id).target
            target.model = model
            #expect(target.modelProvider() == provider, "\(id) \(model)")
        }
        // A harness with its own provider keeps its own tile.
        var claude = harness("claude-web").target
        claude.model = "Sonnet 5.5"
        #expect(claude.modelProvider() == nil)
        // The engine's read of the agent's files counts too, for its own harness only.
        let t3 = harness("t3-code").target
        #expect(t3.modelProvider(packModel: ModelPick(id: "claude-opus-5-5", source: "config", harness: "t3-code")) == "anthropic")
        #expect(t3.modelProvider(packModel: ModelPick(id: "claude-opus-5-5", source: "config", harness: "codex")) == nil)
        #expect(t3.modelProvider() == nil)
    }

    @Test func pillNamesTheAppAndModel() {
        var target = harness("cursor").target
        target.model = "grok-5"
        #expect(target.pillName == "Grok Build · grok-5")
        var t3 = harness("t3-code").target
        t3.model = "GPT-6.3 Codex"
        #expect(t3.pillName == "T3 Code · GPT-6.3 Codex")
    }
}
