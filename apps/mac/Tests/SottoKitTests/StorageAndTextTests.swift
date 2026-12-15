import Foundation
import Testing
@testable import SottoKit

private func tempURL() -> URL {
    URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sotto-tests-\(UUID().uuidString)/history.jsonl")
}

private func entry(_ n: Int) -> HistoryEntry {
    HistoryEntry(date: Date(timeIntervalSince1970: 1_800_000_000 + Double(n) + 0.123), utterance: "said \(n)", text: "prompt \(n)",
                 kind: .prompt, app: AppContext(bundleId: "com.mitchellh.ghostty", name: "Ghostty", agent: .claudeCode),
                 cwd: "/Users/a/game", target: Target(agent: .claudeCode),
                 terms: [TermUse(term: "bloom", entryId: "graphics/bloom", settles: "post-process glow")], profile: "claude/xml@1")
}

@Suite struct HistoryStoreTests {
    @Test func appendsAndReloadsNewestFirst() async throws {
        let url = tempURL()
        let store = HistoryStore(url: url)
        let first = entry(1), second = entry(2)
        try await store.append(first)
        try await store.append(second)
        let reloaded = try await HistoryStore(url: url).all()
        #expect(reloaded == [second, first]) // every field, sub-second dates included
        #expect(reloaded[0].repoName == "game")
    }

    @Test func keepsTheRetargetRestoreExactly() async throws {
        let url = tempURL()
        var e = entry(1)
        guard case .prompt(let p) = try JSONDecoder().decode(CompileResult.self, from: Data(RetargetRestoreTests.withFuture.utf8)) else { return }
        e.restore = RetargetRestore(request: CompileRequest(utterance: e.utterance, target: Target(agent: .claudeCode),
                                                            context: Fixtures.context, mode: .compile, learn: true), result: p)
        try await HistoryStore(url: url).append(e)
        let reloaded = try #require(try await HistoryStore(url: url).all().first)
        #expect(reloaded == e)
        let sent = try RetargetRestoreTests.object(Data(RetargetRestoreTests.withFuture.utf8))
        #expect(try RetargetRestoreTests.object(JSONEncoder().encode(reloaded.restore?.result)) == sent)
    }

    @Test func upsertReplacesAndRestoresInOrder() async throws {
        let url = tempURL()
        let store = HistoryStore(url: url)
        let a = entry(1), b = entry(2), c = entry(3)
        for e in [a, b, c] { try await store.append(e) }
        try await store.delete(id: b.id)
        try await store.upsert(b) // undo puts it back between a and c
        var retargeted = c
        retargeted.text = "for codex"
        try await store.upsert(retargeted)
        let reloaded = try await HistoryStore(url: url).all()
        #expect(reloaded.map(\.id) == [c.id, b.id, a.id])
        #expect(reloaded[0].text == "for codex")
    }

    @Test func compactsPastTheLimit() async throws {
        let url = tempURL()
        let store = HistoryStore(url: url, limit: 4)
        for i in 1...7 { try await store.append(entry(i)) }
        #expect(try await store.all().map(\.utterance) == ["said 7", "said 6", "said 5", "said 4"])
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
        #expect(lines.count <= 6)
        #expect(try await HistoryStore(url: url, limit: 4).all().count == 4)
    }

    @Test func skipsATornLine() async throws {
        let url = tempURL()
        let store = HistoryStore(url: url)
        try await store.append(entry(1))
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"id\":\"broken".utf8))
        try handle.close()
        #expect(try await HistoryStore(url: url).all().map(\.utterance) == ["said 1"])
    }

    @Test func deletesAndClears() async throws {
        let url = tempURL()
        let store = HistoryStore(url: url)
        let a = entry(1), b = entry(2)
        try await store.append(a)
        try await store.append(b)
        try await store.delete(id: a.id)
        #expect(try await HistoryStore(url: url).all().map(\.id) == [b.id])
        try await store.clear()
        #expect(try await store.all().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }
}

@Suite struct SettingsTests {
    @Test func roundTripsThroughDefaults() throws {
        let defaults = try #require(UserDefaults(suiteName: "sotto-tests-\(UUID().uuidString)"))
        let store = SettingsStore(defaults: defaults)
        #expect(store.load() == .default)
        var s = AppSettings.default
        s.hotkey = .rightOption
        s.speechEngine = .provider(.groq)
        s.onboardingComplete = true
        store.save(s)
        #expect(store.load() == s)
    }

    @Test func oldSettingsFillInDefaults() throws {
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"hotkey":"rightCommand","futureKey":1}"#.utf8))
        #expect(s.hotkey == .rightCommand)
        #expect(s.doubleTapHandsFree)
        #expect(s.speechEngine == .apple)
        #expect(!s.onboardingComplete)
    }

    @Test func unknownHotkeyFallsBack() throws {
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"hotkey":"capsLock"}"#.utf8))
        #expect(s.hotkey == .fn)
    }

    @Test func keychainAccountsAreStable() {
        #expect(SecretNames.account(for: .openrouter) == "provider.openrouter")
        #expect(SecretNames.account(for: .sottoCloud) == "provider.sotto-cloud")
        #expect(!SecretNames.keyed.contains(.ollama))
    }
}

@Suite struct TextToolsTests {
    @Test func cleanerRemovesFillersAndTidies() {
        #expect(DictationCleaner.clean("um so the meeting moved to Thursday") == "So the meeting moved to Thursday")
        #expect(DictationCleaner.clean("I think, uh, we should ship it") == "I think, we should ship it")
        #expect(DictationCleaner.clean("ship it um.") == "Ship it.")
        #expect(DictationCleaner.clean("  hello   world  ") == "Hello world")
        #expect(DictationCleaner.clean("Umbrella stands") == "Umbrella stands") // words containing fillers stay
        #expect(DictationCleaner.clean("") == "")
    }

    @Test func answersByOrdinal() {
        let options = ["Baked, fixed sun", "Realtime, moving sun", "Hybrid"]
        #expect(AnswerMatcher.match("the first one", options: options) == 0)
        #expect(AnswerMatcher.match("second", options: options) == 1)
        #expect(AnswerMatcher.match("Option 2.", options: options) == 1)
        #expect(AnswerMatcher.match("three", options: options) == 2)
        #expect(AnswerMatcher.match("the last one", options: options) == 2)
        #expect(AnswerMatcher.match("one", options: options) == 0)
        #expect(AnswerMatcher.match("number three", options: ["a", "b"]) == nil)
    }

    @Test func answersByContent() {
        let options = ["Baked, fixed sun", "Realtime, moving sun"]
        #expect(AnswerMatcher.match("let's go with baked", options: options) == 0)
        #expect(AnswerMatcher.match("realtime please", options: options) == 1)
        #expect(AnswerMatcher.match("the sun", options: options) == nil) // ambiguous
        #expect(AnswerMatcher.match("a flickering torch instead", options: options) == nil)
    }

    @Test func highlightsTermsOnWordBoundaries() {
        let prompt = "Use global illumination, not just illumination tricks. Bloomfield is a name; add bloom."
        let terms = [TermUse(term: "illumination", entryId: "g/i", settles: "x"),
                     TermUse(term: "global illumination", entryId: "g/gi", settles: "y"),
                     TermUse(term: "bloom", entryId: "g/b", settles: "z")]
        let found = TermHighlighter.matches(in: prompt, terms: terms)
        #expect(found.map { String(prompt[$0.range]) } == ["global illumination", "illumination", "bloom"])
        #expect(found.map(\.term.entryId) == ["g/gi", "g/i", "g/b"])
    }

    @Test func highlightIsCaseInsensitive() {
        let found = TermHighlighter.matches(in: "Bake the GI with Global Illumination.", terms: [TermUse(term: "global illumination", entryId: "a", settles: "b")])
        #expect(found.count == 1)
    }
}

@Suite struct AudioMathTests {
    @Test func wavHeaderIsValid() {
        let wav = AudioMath.wav([0, 0.5, -0.5, 1.5], sampleRate: 16_000)
        #expect(wav.count == 44 + 8)
        #expect(String(decoding: wav[0..<4], as: UTF8.self) == "RIFF")
        #expect(String(decoding: wav[8..<12], as: UTF8.self) == "WAVE")
        let rate = wav[24..<28].enumerated().reduce(0) { $0 | (Int($1.element) << (8 * $1.offset)) }
        #expect(rate == 16_000)
        // Clipped to full scale, little-endian.
        #expect(wav[50] == 0xFF && wav[51] == 0x7F)
    }

    @Test func levelAndSilence() {
        #expect(AudioMath.level([Float](repeating: 0, count: 100)) == 0)
        #expect(AudioMath.level([Float](repeating: 0.5, count: 100)) > 0.8)
        #expect(AudioMath.isSilent([Float](repeating: 0.001, count: 16_000), sampleRate: 16_000))
        var speech = [Float](repeating: 0, count: 16_000)
        for i in 4_000..<6_000 { speech[i] = sin(Float(i) * 0.1) * 0.2 }
        #expect(!AudioMath.isSilent(speech, sampleRate: 16_000))
    }
}

@Suite struct LexiconTests {
    /// The repo's real lexicons, as the app bundles them.
    private var repoLexicons: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../lexicons").standardized
    }

    @Test func loadsTheRealLexicons() throws {
        let all = try LexiconLibrary.load(from: repoLexicons)
        #expect(!all.isEmpty)
        let graphics = try #require(all.first { $0.field == "graphics" })
        #expect(graphics.entries.contains { $0.id == "graphics/global-illumination" })
        for lexicon in all {
            for e in lexicon.entries {
                #expect(!e.term.isEmpty && !e.settles.isEmpty && !e.definition.isEmpty, "\(e.id)")
            }
        }
    }

    @Test func searchMatchesTermsThenAliases() throws {
        let entries = try LexiconLibrary.load(from: repoLexicons).flatMap(\.entries)
        let hits = LexiconLibrary.search("bounce light", in: entries)
        #expect(hits.first?.id == "graphics/global-illumination")
        #expect(LexiconLibrary.search("  ", in: entries).count == entries.count)
    }
}

@Suite struct ErrorMappingTests {
    @Test func providerAuthFailureNamesTheProvider() {
        let e = RPCFailure(.init(code: -32000, message: "OpenRouter rejected the API key.",
                                 data: ["kind": "auth", "provider": "openrouter", "hint": "Check the key in Models."]))
        let ui = e.userFacing(hasWords: true)
        #expect(ui.title == "OpenRouter rejected the key")
        #expect(ui.message == "OpenRouter rejected the API key. Check the key in Models.")
        #expect(ui.actions == [.insertAsSpoken, .openModels])
        #expect(ui.primary == .openModels)
    }

    @Test func otherProviderFailuresNameTheProvider() {
        let ui = RPCFailure(.init(code: -32002, message: "The model returned nothing.", data: ["kind": "empty", "provider": "openrouter"]))
            .userFacing(hasWords: true)
        #expect(ui.title == "OpenRouter couldn't compile that")
        let anon = RPCFailure(.init(code: -32002, message: "Something broke.", data: ["kind": "empty"])).userFacing(hasWords: true)
        #expect(anon.title == "Couldn't compile that")
    }

    @Test func unreachableOffersTryAgainAndKeepsWords() {
        let ui = RPCFailure(.init(code: -32000, message: "", data: ["kind": "unreachable", "provider": "ollama"])).userFacing(hasWords: true)
        #expect(ui.title == "Couldn't reach Ollama")
        #expect(ui.primary == .tryAgain)
        #expect(ui.actions.first == .insertAsSpoken)
    }

    @Test func noProviderPointsAtModels() {
        // The daemon's shape: -32001 with kind "config", naming the last provider it tried.
        let ui = RPCFailure(.init(code: -32001, message: "No model is configured.",
                                  data: ["kind": "config", "hint": "Run sotto providers detect.", "provider": "sotto-cloud"]))
            .userFacing(hasWords: false)
        #expect(ui.title == "No model to compile with")
        #expect(ui.actions == [.openModels])
        #expect(ui.message == "No model is configured. Run sotto providers detect.")
    }

    @Test func unknownErrorsUseTheDaemonsWords() {
        let ui = DaemonError.rpc(.init(code: -32000, message: "Something odd happened.")).userFacing(hasWords: false)
        #expect(ui.message == "Something odd happened.")
        #expect(ui.title == "Couldn't compile that")
    }

    @Test func compileTimeoutKeepsWords() {
        let ui = DaemonError.timeout(method: "compile.run", seconds: 90).userFacing(hasWords: true)
        #expect(ui.title == "Couldn't reach the model")
        #expect(ui.message.hasPrefix("No response after 90 seconds."))
        #expect(ui.actions == [.insertAsSpoken, .openSettings])
    }

    @Test func emptyUtteranceIsNothingHeard() {
        #expect(RPCFailure(.init(code: -32000, message: "x", data: ["code": "empty_utterance"])).userFacing(hasWords: false) == .nothingHeard)
    }
}

@Suite struct OverlayMathTests {
    @Test func fidelityLineCopy() {
        #expect(FidelitySummary.line(terms: 1, specifics: 4) == "1 term added · 4 phrases kept")
        #expect(FidelitySummary.line(terms: 0, specifics: 1) == "No terms added · 1 phrase kept")
        #expect(FidelitySummary.line(terms: 2, specifics: 0) == "2 terms added · your words checked")
        #expect(FidelitySummary.line(terms: 0, specifics: 0) == "No terms added · your words checked")
    }

    @Test func levelRisesFastAndFallsSlowly() {
        var s = LevelSmoother()
        let up = s.step(toward: 1, dt: 0.04)
        #expect(up > 0.6 && up < 0.65) // one attack constant ≈ 63%
        var d = LevelSmoother()
        _ = d.step(toward: 1, dt: 10)
        let down = d.step(toward: 0, dt: 0.04)
        #expect(down > 0.75) // release is four times slower
        #expect(LevelSmoother.pointScale(1) == 1.6)
        #expect(LevelSmoother.normalized(rms: 0) == 0)
        #expect(LevelSmoother.normalized(rms: 1) == 1)
        #expect(LevelSmoother.normalized(rms: 0.03) > 0.3)
    }
}

@Suite struct EasingTests {
    @Test func bezierMatchesKnownPoints() {
        // linear
        #expect(abs(CubicBezier.value(x1: 0, y1: 0, x2: 1, y2: 1, at: 0.3) - 0.3) < 1e-4)
        // ease-in-out (0.42, 0, 0.58, 1) is symmetric about the midpoint
        #expect(abs(CubicBezier.value(x1: 0.42, y1: 0, x2: 0.58, y2: 1, at: 0.5) - 0.5) < 1e-4)
        // the highlight curve starts slow
        #expect(CubicBezier.value(x1: 0.65, y1: 0, x2: 0.35, y2: 1, at: 0.2) < 0.1)
        #expect(CubicBezier.value(x1: 0.65, y1: 0, x2: 0.35, y2: 1, at: 1) == 1)
        #expect(CubicBezier.value(x1: 0.65, y1: 0, x2: 0.35, y2: 1, at: -1) == 0)
    }
}

@Suite struct HistoryPresentationTests {
    var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!  // a fixed, known zone identifier
        return c
    }

    @Test func groupsByDay() {
        let now = Date(timeIntervalSince1970: 1_797_326_760) // Tue 15 Dec 2026, 09:26 UTC
        let day = 86_400.0
        let entries = [0, 0.1, 1, 3, 400].map { HistoryEntry(date: now.addingTimeInterval(-$0 * day), utterance: "u", text: "t", kind: .prompt) }
        let groups = HistoryGrouping.groups(entries, now: now, calendar: utc)
        #expect(groups.map(\.title) == ["Today", "Yesterday", "Sat 12 Dec", "Mon 10 Nov 2025"])
        #expect(groups[0].entries.count == 2) // 0.1 days back is 07:02, still today
    }

    @Test func searchAndMeta() {
        let e = HistoryEntry(date: Date(timeIntervalSince1970: 1_797_326_760), utterance: "make the pool hall moody",
                             text: "<goal>Relight the scene</goal>", kind: .prompt, cwd: "/Users/r/code/pool-hall",
                             target: Target(agent: .claudeCode))
        #expect(e.matches("POOL relight"))
        #expect(!e.matches("pool lasers"))
        #expect(e.matches("  "))
        #expect(e.meta(calendar: utc, locale: Locale(identifier: "en_GB")) == "Claude Code · pool-hall · 09:26")
    }
}

@Suite struct FormatTests {
    @Test func latencyAndHost() {
        #expect(Format.latency(ms: 640.4) == "640 ms")
        #expect(Format.latency(ms: 1234) == "1.2 s")
        #expect(Format.host("http://localhost:11434/v1") == "localhost:11434")
        #expect(Format.host("https://openrouter.ai/api/v1") == "openrouter.ai")
        #expect(Format.host(nil) == nil)
    }
}

@Suite struct DesignExampleTests {
    static let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("design/examples/examples.json")

    @Test func loadsTheRealCompilerOutputs() throws {
        let examples = try DesignExample.load(from: Self.url)
        #expect(examples.count >= 3)
        let pool = try #require(examples.first { $0.id == "pool-hall" })
        #expect(pool.contextLine == "Claude Code · pool-hall")
        #expect(pool.repoLine == "pool-hall · three.js")
        let prompt = try #require(pool.compiled(for: .claudeCode))
        #expect(!prompt.prompt.isEmpty && prompt.profile.hasPrefix("claude"))
        #expect(prompt.fidelity.isClean)
        // Short briefs keep no separate phrases, so the card says "your words checked".
        #expect(FidelitySummary.line(terms: prompt.terms.count, specifics: prompt.intent.specifics.count).hasSuffix("your words checked"))
        // The term the mockups highlight is really in the prompt.
        #expect(!PromptHighlights.firstOccurrences(in: prompt.prompt, terms: prompt.terms).isEmpty)
        #expect(pool.compileStages.contains(.render))
        let question = try #require(examples.first { $0.question != nil }?.clarifyingQuestion)
        #expect(question.options.count >= 2)
    }
}

@Suite struct CloudTrialTests {
    @Test func buildsTheTrialRequest() throws {
        let base = CloudTrial.baseURL(environment: ["SOTTO_CLOUD_URL": "http://127.0.0.1:8787"])
        let r = CloudTrial.request(baseURL: base, deviceId: "0123456789abcdef-x")
        #expect(r.url?.absoluteString == "http://127.0.0.1:8787/v1/license/trial")
        #expect(r.httpMethod == "POST")
        let body = try JSONDecoder().decode([String: String].self, from: try #require(r.httpBody))
        #expect(body == ["deviceId": "0123456789abcdef-x"])
        #expect(CloudTrial.baseURL(environment: [:]).host == "api.sotto.dev")
    }

    @Test func deviceIdsMatchTheCloudsRules() {
        #expect(CloudTrial.isValidDeviceId(CloudTrial.newDeviceId()))
        #expect(!CloudTrial.isValidDeviceId("short"))
        #expect(!CloudTrial.isValidDeviceId(String(repeating: "a", count: 20) + "!"))
    }

    @Test func parsesKeysAndErrors() {
        #expect(CloudTrial.parse(status: 200, body: Data(#"{"apiKey":"sk-sotto-abc","account":{}}"#.utf8)) == .success("sk-sotto-abc"))
        let limit = CloudTrial.parse(status: 429, body: Data(#"{"error":{"message":"x","code":"trial_limit"}}"#.utf8))
        guard case .failure(let e) = limit else { Issue.record("expected failure"); return }
        #expect(e.title == "Too many new trials from this network today")
        guard case .failure(let other) = CloudTrial.parse(status: 400, body: Data(#"{"error":{"message":"Bad device id.","code":"invalid_request"}}"#.utf8)) else { return }
        #expect(other.message == "Bad device id.")
    }
}
