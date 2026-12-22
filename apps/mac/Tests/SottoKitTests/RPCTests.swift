import Foundation
import Testing
@testable import SottoKit

@Suite struct JSONValueTests {
    @Test func roundTripsAndKeepsIntegersIntegral() throws {
        let v: JSONValue = ["id": 7, "ok": true, "name": "sotto", "list": [1, .number(2.5), "x"], "none": .null]
        let text = String(decoding: try JSONEncoder().encode(v), as: UTF8.self)
        #expect(text.contains("\"id\":7"))
        #expect(!text.contains("7.0"))
        #expect(try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) == v)
    }

    @Test func numbersAreNotBooleans() throws {
        #expect(try JSONDecoder().decode(JSONValue.self, from: Data("1".utf8)) == .number(1))
        #expect(try JSONDecoder().decode(JSONValue.self, from: Data("true".utf8)) == .bool(true))
    }
}

@Suite struct ContractModelTests {
    @Test func decodesCompiledPrompt() throws {
        let p = Fixtures.prompt
        #expect(p.profile == "claude/xml@1")
        #expect(p.terms.first?.entryId == "graphics/global-illumination")
        #expect(p.intent.scope == .normal)
        #expect(p.fidelity.specificsPreserved)
        #expect(p.timings.llmMs == 1700)
    }

    @Test func decodesClarifyingQuestion() {
        let q = Fixtures.question
        #expect(q.options.count == 2)
        #expect(q.id == "q1")
    }

    @Test func compileResultRoundTripsWithKind() throws {
        let data = try JSONEncoder().encode(CompileResult.question(Fixtures.question))
        let v = try JSONDecoder().decode(JSONValue.self, from: data)
        #expect(v["kind"] == "question")
        #expect(try JSONDecoder().decode(CompileResult.self, from: data) == .question(Fixtures.question))
    }

    @Test func contextPackKeepsFieldsTheAppDoesNotKnow() throws {
        let pack = try JSONDecoder().decode(ContextPack.self, from: Data(Fixtures.contextJSON.utf8))
        #expect(pack.repo?.name == "game")
        #expect(pack.app?.agent == .claudeCode)
        let back = try JSONDecoder().decode(JSONValue.self, from: try JSONEncoder().encode(pack))
        #expect(back["somethingNew"] == [1, 2, 3])
        #expect(back["repo"]?["futureField"] == ["x": 1])
    }

    @Test func minimalContextPackIsValid() throws {
        let pack = ContextPack.minimal(app: AppContext(bundleId: "com.apple.Terminal", name: "Terminal", agent: .codex))
        #expect(pack.app?.agent == .codex)
        #expect(pack.repo == nil)
        #expect(!pack.gatheredAt.isEmpty)
    }

    @Test func compileRunParamsAreFlattened() throws {
        let pack = ContextPack.minimal(app: nil)
        let req = CompileRequest(utterance: "make it glow", target: Target(agent: .claudeCode), context: pack, learn: true)
        let v = try JSONValue.from(RPC.CompileRun.Params(request: req, requestId: "r1"))
        #expect(v["requestId"] == "r1")
        #expect(v["utterance"] == "make it glow")
        #expect(v["target"]?["agent"] == "claude-code")
        #expect(v["learn"] == true)
        #expect(v["mode"] == nil) // optionals are omitted, not null
    }

    @Test func secretsEncodeAsObjectKeyedByProvider() throws {
        let v = try JSONValue.from(RPC.ConfigSetSecrets.Params(secrets: [.openrouter: "sk-1", .sottoCloud: "lic"]))
        #expect(v["secrets"] == ["openrouter": "sk-1", "sotto-cloud": "lic"])
    }

    @Test func configPatchSendsOnlySetFields() throws {
        let v = try JSONValue.from(RPC.ConfigSet.Params(patch: SottoConfigPatch(learn: true)))
        #expect(v == ["patch": ["learn": true]])
    }

    @Test func agentPrefsPatchSendsWireKeysAndNullResets() throws {
        let patch = SottoConfigPatch(agents: [.codex: AgentPrefsPatch(doneWhen: .set(false), model: .reset)])
        let v = try JSONValue.from(RPC.ConfigSet.Params(patch: patch))
        #expect(v == ["patch": ["agents": ["codex": ["doneWhen": false, "model": .null]]]])
    }

    @Test func configReadsAgentPrefsAndKeepsAgentsItDoesNotKnow() throws {
        let json = #"{"compileModel":"auto","providerOrder":[],"learn":false,"defaultTarget":{"agent":"devin"},"#
            + #""readSessions":true,"readGitHub":false,"agents":{"gemini-cli":{"askQuestion":false,"model":"gemini"},"zed":{}}}"#
        let config = try JSONDecoder().decode(SottoConfig.self, from: Data(json.utf8))
        #expect(config.agents == [.geminiCLI: AgentPrefs(askQuestion: false, model: "gemini"), AgentKind(rawValue: "zed"): AgentPrefs()])
        #expect(config.defaultTarget.agent.rawValue == "devin" && !config.defaultTarget.agent.isKnown)
        #expect(config.prefs(.codex) == AgentPrefs())
        let older = #"{"compileModel":"auto","providerOrder":[],"learn":false,"defaultTarget":{"agent":"codex"},"readSessions":true,"readGitHub":false}"#
        #expect(try JSONDecoder().decode(SottoConfig.self, from: Data(older.utf8)).agents.isEmpty)
        #expect(try JSONValue.from(config)["agents"] == ["gemini-cli": ["askQuestion": false, "model": "gemini"], "zed": [:]])
    }

    /// The engine's target set grows from a catalog: an agent id this build has never seen decodes as itself in
    /// every model that carries one, reads generically, and goes back out unchanged.
    @Test func unknownAgentIdsDecodeEverywhere() throws {
        let pack = try JSONDecoder().decode(ContextPack.self, from: Data(Fixtures.contextJSON.replacingOccurrences(of: "\"claude-code\"", with: "\"qwen-code\"").utf8))
        #expect(pack.app?.agent == AgentKind(rawValue: "qwen-code"))
        let target = try JSONDecoder().decode(Target.self, from: Data(#"{"agent":"chat.deepseek.com","model":"deepseek-v4"}"#.utf8))
        #expect(target.agent.rawValue == "chat.deepseek.com")
        #expect(try JSONValue.from(target)["agent"] == "chat.deepseek.com")
        let agents = try JSONDecoder().decode([AgentKind].self, from: Data(#"["claude-code","grok-build","t3_code","other"]"#.utf8))
        #expect(agents[0] == .claudeCode && agents[3] == .other)
        #expect(agents.map(\.isKnown) == [true, false, false, true])
        #expect(agents.map(\.productName) == ["Claude Code", "Grok build", "T3 code", "your agent"])
        // A catalog harness id (catalog/targets.json) reads by the catalog's own name.
        #expect(AgentKind(rawValue: "qwen-code").productName == "Qwen Code")
        #expect(AgentKind(rawValue: "t3-code").productName == TargetCatalog.entries.first { $0.id == "t3-code" }?.name)
        #expect(AgentKind(rawValue: "chat.deepseek.com").productName == "chat.deepseek.com")
        #expect(AgentKind(rawValue: " ").productName == "your agent")
        #expect(AgentKind.allCases.allSatisfy(\.isKnown) && AgentKind.allCases.count == 5)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(AgentKind.self, from: Data("7".utf8)) }
    }

    @Test func unknownAgentsFallBackForEveryLookup() {
        let devin = AgentKind(rawValue: "devin")
        #expect(BrandIconCatalog.brand(for: devin) == nil)
        #expect(ImageCatalog.Slot.agent(devin) == .agentOther)
        #expect(AgentProfiles.format(devin) == "Markdown")
        #expect(AgentProfiles.models(devin).isEmpty)
        #expect(AgentProfiles.modelName("claude-opus-5-5", for: devin) == "Any model")
    }

    @Test func usageChangedAndStatusLineMethods() throws {
        #expect(DaemonNotification.parse(method: "usage.changed", params: ["generation": 4]) == .usageChanged(generation: 4))
        #expect(DaemonNotification.parse(method: "usage.changed", params: nil) == .usageChanged(generation: 0))
        #expect(DaemonNotification.parse(method: "usage.somethingNew", params: nil) == .unknown(method: "usage.somethingNew"))
        #expect([RPC.StatusLineStatus.name, RPC.StatusLineInstall.name, RPC.StatusLineUninstall.name]
            == ["usage.statusline.status", "usage.statusline.install", "usage.statusline.uninstall"])
        let line = try JSONDecoder().decode(ClaudeStatusLine.self, from: Data(#"{"installed":true,"settingsPath":"/Users/a/.claude/settings.json","changed":true}"#.utf8))
        #expect(line == ClaudeStatusLine(installed: true, settingsPath: "/Users/a/.claude/settings.json", changed: true))
        #expect(line.displayPath(home: "/Users/a") == "~/.claude/settings.json")
        #expect(line.displayPath(home: "/Users/ab") == "/Users/a/.claude/settings.json")
        #expect(line.whatChanges(home: "/Users/a/").hasPrefix("Sotto sets the status line in ~/.claude/settings.json"))
        #expect(line.whatChanges(home: "/Users/a").hasSuffix("Turning it off puts your status line back as it was."))
        let status = try JSONDecoder().decode(ClaudeStatusLine.self, from: Data(#"{"installed":false,"settingsPath":"/x"}"#.utf8))
        #expect(status.changed == nil)
    }

    @Test func lexiconListRoundTrips() throws {
        #expect(try JSONValue.from(RPC.LexiconList.Params(query: "bounce", limit: 50)) == ["query": "bounce", "limit": 50])
        let json = #"{"fields":[{"field":"graphics","title":"Graphics","count":40}],"entries":[{"id":"graphics/gi","term":"global illumination","#
            + #""field":"graphics","definition":"Light that bounces.","settles":"Bake or real-time."}],"total":1,"user":[{"term":"Sotto"}]}"#
        let r = try JSONDecoder().decode(RPC.LexiconList.Result.self, from: Data(json.utf8))
        #expect(r.fields.first?.count == 40 && r.entries.first?.term == "global illumination" && r.total == 1)
        #expect(r.user == [UserTerm(term: "Sotto")] && r.suggestions == nil)
        #expect(try JSONValue.from(RPC.LexiconSetUserTerms.Params(terms: [UserTerm(term: "Rayna", definition: "my cat")]))
                == ["terms": [["term": "Rayna", "definition": "my cat"]]])
    }

    @Test func usageReadsEveryKind() throws {
        let cloud = try JSONDecoder().decode(AccountUsage.self, from: Data(
            #"{"kind":"cloud","compilesUsed":12,"compilesLimit":200,"transcriptionsUsed":3,"resetsAt":"2026-12-21T00:00:00.000Z"}"#.utf8))
        #expect(cloud.kind == .cloud && cloud.compilesLimit == 200 && cloud.transcriptionsLimit == nil)
        #expect(cloud.resetDate == Date(timeIntervalSince1970: 1_797_811_200))
        #expect(try JSONDecoder().decode(AccountUsage.self, from: Data(#"{"kind":"own-key"}"#.utf8)) == AccountUsage(kind: .ownKey))
    }

    @Test func planCardWordsEachKind() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let en = Locale(identifier: "en_GB")
        let cloud = AccountUsage(kind: .cloud, compilesUsed: 50, compilesLimit: 200, transcriptionsUsed: 3, transcriptionsLimit: 100,
                                 resetsAt: "2026-12-21T00:00:00Z")
        #expect(PlanSummary(cloud, model: nil, calendar: utc, locale: en)
                == PlanSummary(title: "Sotto Cloud", lines: ["50 of 200 prompts", "Resets Mon 21 Dec"], fraction: 0.25))
        let pro = PlanSummary(AccountUsage(kind: .cloud, compilesUsed: 1), model: nil, calendar: utc, locale: en)
        #expect(pro.lines == ["1 prompt this week"] && pro.fraction == nil)
        #expect(PlanSummary(AccountUsage(kind: .ownKey), model: "OpenRouter, claude-sonnet-5.5").lines == ["OpenRouter, claude-sonnet-5.5"])
        #expect(PlanSummary(AccountUsage(kind: .local), model: nil).title == "Local model")
        #expect(PlanSummary(nil, model: nil).title == "No model yet")
    }

    @Test func noParamsIsEmptyObject() throws {
        #expect(try JSONValue.from(NoParams()) == [:])
    }
}

@Suite struct JSONRPCFramingTests {
    @Test func encodesOneLineRequest() throws {
        let line = try JSONRPC.encodeRequest(id: 3, method: "providers.list", params: NoParams())
        #expect(!line.contains("\n"))
        let v = try JSONDecoder().decode(JSONValue.self, from: Data(line.utf8))
        #expect(v == ["jsonrpc": "2.0", "id": 3, "method": "providers.list", "params": [:]])
    }

    @Test func newlinesInsideStringsStayEscaped() throws {
        let line = try JSONRPC.encodeRequest(id: 1, method: "test.echo", params: ["text": "a\nb"])
        #expect(!line.contains("\n"))
    }

    @Test func decodesResponsesErrorsAndNotifications() {
        #expect(JSONRPC.decode(line: #"{"jsonrpc":"2.0","id":4,"result":{"ok":true}}"#) == .response(id: 4, result: .success(["ok": true])))
        #expect(JSONRPC.decode(line: #"{"jsonrpc":"2.0","id":5,"error":{"code":-32000,"message":"No model"}}"#)
            == .response(id: 5, result: .failure(.init(code: -32000, message: "No model"))))
        #expect(JSONRPC.decode(line: #"{"jsonrpc":"2.0","method":"compile.progress","params":{"requestId":"a","stage":"intent"}}"#)
            == .notification(method: "compile.progress", params: ["requestId": "a", "stage": "intent"]))
        #expect(JSONRPC.decode(line: #"{"jsonrpc":"2.0","id":6}"#) == .response(id: 6, result: .success(.null)))
    }

    @Test func toleratesNoise() {
        #expect(JSONRPC.decode(line: "Listening on stdio") == .invalid("Listening on stdio"))
        #expect(JSONRPC.decode(line: "[1,2]") == .invalid("[1,2]"))
    }

    @Test func splitterHandlesPartialChunksCRLFAndSplitUTF8() {
        var s = LineSplitter()
        let text = Array("{\"a\":\"é\"}\r\n{\"b\":2}\n{\"c\"".utf8)
        // Split inside the two-byte "é".
        let cut = text.firstIndex(of: 0xC3)! + 1
        #expect(s.feed(Data(text[..<cut])).isEmpty)
        #expect(s.feed(Data(text[cut...])) == ["{\"a\":\"é\"}", "{\"b\":2}"])
        #expect(s.feed(Data(":3}\n\n".utf8)) == ["{\"c\":3}"])
        #expect(s.flush() == nil)
    }

    @Test func parsesProgressNotification() {
        #expect(DaemonNotification.parse(method: "compile.progress", params: ["requestId": "r", "stage": "render", "detail": "claude"])
            == .compileProgress(requestId: "r", stage: .render, detail: "claude"))
        #expect(DaemonNotification.parse(method: "compile.progress", params: ["stage": "nope"]) == nil)
        #expect(DaemonNotification.parse(method: "compile.partial", params: ["requestId": "r", "prompt": "## Goal\nLight"])
            == .compilePartial(requestId: "r", prompt: "## Goal\nLight"))
        #expect(DaemonNotification.parse(method: "compile.partial", params: ["prompt": "no id"]) == nil)
        #expect(DaemonNotification.parse(method: "compile.partial", params: nil) == nil)
        #expect(DaemonNotification.parse(method: "future.thing", params: nil) == .unknown(method: "future.thing"))
    }
}

@Suite struct BackoffTests {
    @Test func growsThenCapsThenStops() {
        let b = Backoff(base: .milliseconds(250), factor: 2, cap: .seconds(1), maxAttempts: 4)
        #expect(b.delay(attempt: 1) == .milliseconds(250))
        #expect(b.delay(attempt: 2) == .milliseconds(500))
        #expect(b.delay(attempt: 3) == .seconds(1))
        #expect(b.delay(attempt: 4) == .seconds(1))
        #expect(b.delay(attempt: 5) == nil)
        #expect(b.delay(attempt: 0) == nil)
    }
}

@Suite struct DaemonLocatorTests {
    @Test func prefersOverrideThenBundleThenPath() throws {
        let env = ["SOTTO_DAEMON_PATH": "/dev/sotto", "PATH": "/usr/local/bin:/opt/homebrew/bin"]
        let bundle = URL(fileURLWithPath: "/Applications/Sotto.app")
        #expect(DaemonLocator.candidates(bundleURL: bundle, environment: env).map(\.path)
            == ["/dev/sotto", "/Applications/Sotto.app/Contents/Helpers/sotto", "/usr/local/bin/sotto", "/opt/homebrew/bin/sotto"])
        let found = try DaemonLocator.locate(bundleURL: bundle, environment: env) { $0.hasPrefix("/Applications") }
        #expect(found.path == "/Applications/Sotto.app/Contents/Helpers/sotto")
    }

    @Test func reportsWhereItLooked() {
        #expect(throws: DaemonError.notFound(searched: ["/x/Contents/Helpers/sotto"])) {
            try DaemonLocator.locate(bundleURL: URL(fileURLWithPath: "/x"), environment: [:]) { _ in false }
        }
    }
}

@Suite struct DaemonEnvironmentTests {
    @Test func addsHomebrewToLaunchdPath() {
        let env = DaemonEnvironment.make(from: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": "/Users/a"])
        #expect(env["PATH"] == "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin")
        #expect(env["HOME"] == "/Users/a")
    }

    @Test func keepsAShellPathAsItIs() {
        let path = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        #expect(DaemonEnvironment.make(from: ["PATH": path])["PATH"] == path)
    }

    @Test func fillsAMissingPath() {
        #expect(DaemonEnvironment.make(from: [:])["PATH"] == "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin")
    }
}

@Suite struct ContractAdditionsTests {
    @Test func symptomAndUseDecodeWhenPresentAndAreOptional() throws {
        let json = Fixtures.promptJSON
            .replacingOccurrences(of: #""keep": [],"#, with: #""symptom": "the corners are still lit", "keep": [], "futureField": 1,"#)
            .replacingOccurrences(of: #""gloss": "Light that bounces.""#, with: #""use": "Bake GI so the far wall gets bounce light.", "gloss": "Light that bounces.""#)
        guard case .prompt(let p) = try JSONDecoder().decode(CompileResult.self, from: Data(json.utf8)) else {
            Issue.record("expected a prompt")
            return
        }
        #expect(p.intent.symptom == "the corners are still lit")
        #expect(p.terms[0].use == "Bake GI so the far wall gets bounce light.")
        guard case .prompt(let old) = try JSONDecoder().decode(CompileResult.self, from: Data(Fixtures.promptJSON.utf8)) else { return }
        #expect(old.intent.symptom == nil)
        #expect(old.terms[0].use == nil)
        #expect(old.upgrades.isEmpty)
    }

    @Test func vocabularyUpgradesDecodeAndRoundTrip() throws {
        let json = Fixtures.promptJSON.replacingOccurrences(
            of: #""profile": "claude/xml@1","#,
            with: #""profile": "claude/xml@1", "upgrades": [{"said": "jump around when it loads", "term": "layout shift (CLS)", "why": "Content moving after it first appears.", "entryId": "web/layout-shift"}, {"said": "wait till I stop typing", "term": "debounce", "why": "Run once input goes quiet."}],"#)
        guard case .prompt(let p) = try JSONDecoder().decode(CompileResult.self, from: Data(json.utf8)) else {
            Issue.record("expected a prompt"); return
        }
        #expect(p.upgrades == [
            VocabularyUpgrade(said: "jump around when it loads", term: "layout shift (CLS)", why: "Content moving after it first appears.", entryId: "web/layout-shift"),
            VocabularyUpgrade(said: "wait till I stop typing", term: "debounce", why: "Run once input goes quiet."),
        ])
        let built = CompiledPrompt(prompt: p.prompt, intent: p.intent, terms: p.terms, fidelity: p.fidelity, profile: p.profile,
                                   timings: p.timings, upgrades: p.upgrades)
        let back = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(built))
        guard case .array(let sent) = back["upgrades"] else { Issue.record("no upgrades"); return }
        #expect(sent.first?["entryId"] == "web/layout-shift")
        #expect(sent.last?["entryId"] == nil)
        #expect(try JSONDecoder().decode(CompileResult.self, from: JSONEncoder().encode(CompileResult.prompt(built))) == .prompt(p))
        let none = CompiledPrompt(prompt: p.prompt, intent: p.intent, terms: p.terms, fidelity: p.fidelity, profile: p.profile, timings: p.timings)
        #expect(try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(none))["upgrades"] == nil)
        #expect(none != p)
    }

    /// `prompt.suggest` (the prompt coach): its params carry the typed text, the target and the pack under one
    /// requestId; its result reads `worth`, the prompt, the upgrades and the gist.
    @Test func promptSuggestParamsAndResult() throws {
        let pack = try JSONDecoder().decode(ContextPack.self, from: Data(Fixtures.contextJSON.utf8))
        let params = RPC.PromptSuggest.Params(requestId: "coach-3", text: "make the cards stop jumping around when images load",
                                              target: Target(agent: .other, harness: "chatgpt-web"), context: pack)
        let v = try JSONValue.from(params)
        #expect(RPC.PromptSuggest.name == "prompt.suggest")
        #expect(v["requestId"] == "coach-3")
        #expect(v["text"] == "make the cards stop jumping around when images load")
        #expect(v["target"] == ["agent": "other", "harness": "chatgpt-web"])
        #expect(v["context"]?["somethingNew"] == [1, 2, 3]) // the pack goes back exactly as gathered

        let json = #"{"kind":"suggestion","worth":true,"prompt":"Fix the layout shift (CLS) on the cards.","#
            + #""upgrades":[{"said":"jumping around","term":"layout shift (CLS)","why":"Content moving after it first appears.","entryId":"web/layout-shift"}],"#
            + #""gist":"Names the layout shift","timings":{"totalMs":812,"llmMs":640}}"#
        let s = try JSONDecoder().decode(PromptSuggestion.self, from: Data(json.utf8))
        #expect(s.worth && s.offers && s.gist == "Names the layout shift" && s.timings == Timings(totalMs: 812, llmMs: 640))
        #expect(s.upgrades == [VocabularyUpgrade(said: "jumping around", term: "layout shift (CLS)", why: "Content moving after it first appears.",
                                                 entryId: "web/layout-shift")])
        #expect(try JSONDecoder().decode(PromptSuggestion.self, from: JSONEncoder().encode(s)) == s)
        #expect(try JSONValue.from(s)["kind"] == "suggestion")

        // Not worth it: an engine may leave the rest out.
        let no = try JSONDecoder().decode(PromptSuggestion.self, from: Data(#"{"kind":"suggestion","worth":false}"#.utf8))
        #expect(!no.worth && !no.offers && no.prompt.isEmpty && no.upgrades.isEmpty)
        // A malformed upgrade costs the marks, not the suggestion.
        let odd = try JSONDecoder().decode(PromptSuggestion.self, from: Data(#"{"worth":true,"prompt":"x","upgrades":[{"said":1}],"gist":"g","timings":{"totalMs":1}}"#.utf8))
        #expect(odd.offers && odd.upgrades.isEmpty)
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(PromptSuggestion.self, from: Data(#"{"kind":"prompt","worth":true}"#.utf8))
        }
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(PromptSuggestion.self, from: Data(#"{"kind":"suggestion"}"#.utf8)) }
    }

    @Test func vocabularySettingDefaultsToUpgradeAndPatches() throws {
        let older = #"{"compileModel":"auto","providerOrder":[],"learn":false,"defaultTarget":{"agent":"codex"},"readSessions":true,"readGitHub":false}"#
        #expect(try JSONDecoder().decode(SottoConfig.self, from: Data(older.utf8)).vocabulary == .upgrade)
        let kept = older.replacingOccurrences(of: #""learn":false,"#, with: #""learn":false,"vocabulary":"keep","#)
        #expect(try JSONDecoder().decode(SottoConfig.self, from: Data(kept.utf8)).vocabulary == .keep)
        let future = older.replacingOccurrences(of: #""learn":false,"#, with: #""learn":false,"vocabulary":"shout","#)
        #expect(try JSONDecoder().decode(SottoConfig.self, from: Data(future.utf8)).vocabulary == .upgrade)
        let v = try JSONValue.from(RPC.ConfigSet.Params(patch: SottoConfigPatch(vocabulary: .keep)))
        #expect(v == ["patch": ["vocabulary": "keep"]])
    }

    @Test func memorySettingDefaultsOnAndPatches() throws {
        let older = #"{"compileModel":"auto","providerOrder":[],"learn":false,"defaultTarget":{"agent":"codex"},"readSessions":true,"readGitHub":false}"#
        #expect(try JSONDecoder().decode(SottoConfig.self, from: Data(older.utf8)).memory)
        let off = older.replacingOccurrences(of: #""learn":false,"#, with: #""learn":false,"memory":false,"#)
        let config = try JSONDecoder().decode(SottoConfig.self, from: Data(off.utf8))
        #expect(!config.memory)
        #expect(try JSONValue.from(config)["memory"] == false)
        #expect(try JSONValue.from(RPC.ConfigSet.Params(patch: SottoConfigPatch(memory: false))) == ["patch": ["memory": false]])
    }
}

@Suite struct RetargetRestoreTests {
    static let withFuture = Fixtures.promptJSON
        .replacingOccurrences(of: #""profile": "claude/xml@1","#, with: #""profile": "claude/xml@1", "futureField": {"n": 1},"#)

    static func object(_ data: Data) throws -> [String: JSONValue] {
        guard case .object(let o) = try JSONDecoder().decode(JSONValue.self, from: data) else { throw CocoaError(.coderInvalidValue) }
        return o
    }

    @Test func aReceivedPromptEncodesExactlyAsItCame() throws {
        let sent = try Self.object(Data(Self.withFuture.utf8))
        guard case .prompt(let p) = try JSONDecoder().decode(CompileResult.self, from: Data(Self.withFuture.utf8)) else {
            Issue.record("not a prompt"); return
        }
        #expect(try Self.object(JSONEncoder().encode(p)) == sent)
        #expect(try Self.object(JSONEncoder().encode(CompileResult.prompt(p))) == sent)
    }

    @Test func aChangedOrBuiltPromptEncodesItsOwnFields() throws {
        guard case .prompt(var p) = try JSONDecoder().decode(CompileResult.self, from: Data(Self.withFuture.utf8)) else {
            Issue.record("not a prompt"); return
        }
        p.prompt = "edited"
        let encoded = try Self.object(JSONEncoder().encode(p))
        #expect(encoded["prompt"] == .string("edited"))
        #expect(encoded["kind"] == .string("prompt"))
        #expect(encoded["futureField"] == nil)
        let built = CompiledPrompt(prompt: p.prompt, intent: p.intent, terms: p.terms, fidelity: p.fidelity, profile: p.profile, timings: p.timings)
        #expect(built == p)
        #expect(try JSONDecoder().decode(CompileResult.self, from: JSONEncoder().encode(CompileResult.prompt(built))) == .prompt(p))
    }

    @Test func retargetParamsCarryRestoreOnlyWhenGiven() throws {
        let request = CompileRequest(utterance: "make it bounce", target: Target(agent: .claudeCode), context: Fixtures.context)
        let restore = RetargetRestore(request: request, result: Fixtures.prompt)
        let with = try Self.object(JSONEncoder().encode(RPC.CompileRetarget.Params(requestId: "r1", target: Target(agent: .codex), restore: restore)))
        guard case .object(let r) = with["restore"] else { Issue.record("no restore"); return }
        #expect(r["result"] == (try JSONDecoder().decode(JSONValue.self, from: Data(Fixtures.promptJSON.utf8))))
        guard case .object(let req) = r["request"], case .object(let ctx) = req["context"] else { Issue.record("no request"); return }
        #expect(ctx["repo"] != nil && req["utterance"] == .string("make it bounce"))
        let without = try Self.object(JSONEncoder().encode(RPC.CompileRetarget.Params(requestId: "r1", target: Target(agent: .codex))))
        #expect(without["restore"] == nil)
    }

    @Test func historyFollowsARetarget() throws {
        let request = CompileRequest(utterance: "make it bounce", target: Target(agent: .claudeCode), context: Fixtures.context)
        let entry = HistoryEntry(date: Date(), utterance: "make it bounce", text: "edited by hand", kind: .prompt, target: request.target,
                                 requestId: "r1", edited: true, restore: RetargetRestore(request: request, result: Fixtures.prompt))
        var codex = Fixtures.prompt
        codex.prompt = "Bounce the light."
        codex.profile = "codex/plain@1"
        let updated = entry.retargeted(to: Target(agent: .codex), result: codex)
        #expect(updated.text == "Bounce the light." && updated.profile == "codex/plain@1" && !updated.edited)
        #expect(updated.target?.agent == .codex)
        #expect(updated.restore?.request.target.agent == .codex)
        #expect(updated.restore?.request.utterance == "make it bounce")
        #expect(updated.restore?.result == codex)
        #expect(updated.id == entry.id)
    }
}

@Suite struct EngineStoppedMessageTests {
    /// The engine's "[sotto daemon]" progress lines (which can name a page) never become the error's last message.
    @Test func theTailSkipsTheEnginesOwnProgressLines() {
        let stderr = "thread 'main' panicked at src/rpc.rs:42\n[sotto daemon] browser page https://example.com/private\n\n"
        let message = DaemonError.exited(status: 101, stderr: stderr).userFacing().message
        #expect(message.hasSuffix("Last message: thread 'main' panicked at src/rpc.rs:42"))
        #expect(!message.contains("browser page"))
        // Only progress lines: no tail at all.
        let quiet = DaemonError.gaveUp(lastStatus: 1, stderr: "[sotto daemon] browser page https://example.com").userFacing().message
        #expect(!quiet.contains("Last message"))
        #expect(DaemonError.exited(status: 1, stderr: "boom").userFacing().message.hasSuffix("Last message: boom"))
    }
}
