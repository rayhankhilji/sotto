import Foundation
import Testing
@testable import SottoKit

private enum Echo: RPCMethod {
    static let name = "test.echo"
    typealias Params = [String: String]
    typealias Result = [String: String]
}

private enum Crash: RPCMethod {
    static let name = "test.crash"
    typealias Params = NoParams
    typealias Result = NoParams
}

private func makeClient(_ daemon: FakeDaemon, timeout: Duration = .seconds(5),
                        backoff: Backoff = Backoff(base: .milliseconds(5), cap: .milliseconds(20), maxAttempts: 3)) -> DaemonClient {
    DaemonClient(options: .init(clientVersion: "test", requestTimeout: timeout, compileTimeout: timeout, backoff: backoff,
                                stableAfter: .seconds(60)),
                 makeTransport: { try daemon.transport() })
}

private let samplePack = ContextPack.minimal(app: nil)

@Suite struct DaemonClientTests {
    @Test func handshakeHappensOnFirstCall() async throws {
        let daemon = FakeDaemon()
        daemon.handler = { r, _ in r.method == "test.echo" ? [.result(r.params)] : FakeDaemon.standard(r) }
        let client = makeClient(daemon)
        let out = try await client.call(Echo.self, ["a": "b"])
        #expect(out == ["a": "b"])
        #expect(daemon.requests.map(\.method) == ["sotto.hello", "test.echo"])
        #expect(daemon.requests[0].params["client"] == "sotto-mac")
        #expect(await client.status == .ready(version: "1.2.3"))
    }

    @Test func correlatesOutOfOrderResponses() async throws {
        let daemon = FakeDaemon()
        daemon.handler = { r, _ in r.method == "test.echo" ? [] : FakeDaemon.standard(r) }
        let client = makeClient(daemon)
        try await client.start()
        async let first = client.call(Echo.self, ["n": "1"])
        async let second = client.call(Echo.self, ["n": "2"])
        let r1 = try await daemon.waitFor("test.echo", count: 1)
        let r2 = try await daemon.waitFor("test.echo", count: 2)
        // Answer the later request first.
        daemon.send(.result(r2.params), to: r2.id)
        daemon.send(.result(r1.params), to: r1.id)
        let (a, b) = try await (first, second)
        #expect(Set([a["n"], b["n"]]) == Set(["1", "2"]))
        #expect(r1.params["n"] != r2.params["n"])
    }

    @Test func rpcErrorsSurfaceWithTheDaemonsMessage() async throws {
        let daemon = FakeDaemon()
        daemon.handler = { r, _ in r.method == "test.echo" ? [.error(-32000, "No model is configured. Add one in Models.")] : FakeDaemon.standard(r) }
        let client = makeClient(daemon)
        do {
            _ = try await client.call(Echo.self, [:])
            Issue.record("expected an error")
        } catch let e as DaemonError {
            #expect(e == .rpc(.init(code: -32000, message: "No model is configured. Add one in Models.")))
            #expect(e.userFacing().message == "No model is configured. Add one in Models.")
        }
    }

    @Test func warmSendsTheTargetAndReadsTheTiming() async throws {
        let daemon = FakeDaemon()
        daemon.handler = { r, _ in r.method == "provider.warm" ? [.result(["warmed": true, "ms": .number(41.5)])] : FakeDaemon.standard(r) }
        let client = makeClient(daemon)
        let warmed = try await client.warm(target: Target(agent: .codex))
        #expect(warmed.warmed && warmed.ms == 41.5)
        let sent = try await daemon.waitFor("provider.warm")
        #expect(sent.params["target"]?["agent"] == "codex")
        _ = try await client.warm(target: nil)
        let bare = try await daemon.waitFor("provider.warm", count: 2)
        #expect(bare.params == [:]) // no target: the daemon warms what it would use
    }

    @Test func compileRoutesProgressToItsHandler() async throws {
        let daemon = FakeDaemon()
        daemon.handler = { r, _ in
            guard r.method == "compile.run" else { return FakeDaemon.standard(r) }
            let id = r.params["requestId"] ?? .null
            return [
                .notify("compile.progress", ["requestId": "someone-else", "stage": "render"]),
                .notify("compile.progress", ["requestId": id, "stage": "context"]),
                .raw("not json"),
                .notify("compile.progress", ["requestId": id, "stage": "intent", "detail": "openrouter"]),
                .result(try! JSONDecoder().decode(JSONValue.self, from: Data(Fixtures.promptJSON.utf8))),
            ]
        }
        let client = makeClient(daemon)
        let stages = Locked<[CompileStage]>([])
        let result = try await client.compile(CompileRequest(utterance: "x", target: Target(agent: .claudeCode), context: samplePack),
                                              requestId: "mine") { stage, _ in stages.mutate { $0.append(stage) } }
        #expect(result == .prompt(Fixtures.prompt))
        #expect(stages.value == [.context, .intent])
    }

    @Test func compileRoutesPreviewsAndDropsStaleOnes() async throws {
        let daemon = FakeDaemon()
        daemon.handler = { r, _ in
            guard r.method == "compile.run" else { return FakeDaemon.standard(r) }
            let id = r.params["requestId"] ?? .null
            return [
                .notify("compile.partial", ["requestId": "someone-else", "prompt": "not mine"]),
                .notify("compile.partial", ["requestId": id, "prompt": "## Goal"]),
                .notify("compile.partial", ["requestId": id, "prompt": "## Goal\nLight the hallway"]),
                .result(try! JSONDecoder().decode(JSONValue.self, from: Data(Fixtures.promptJSON.utf8))),
                // After the result: the compile is over, so this one has no handler.
                .notify("compile.partial", ["requestId": id, "prompt": "late"]),
            ]
        }
        let client = makeClient(daemon)
        let seen = Locked<[String]>([])
        let result = try await client.compile(CompileRequest(utterance: "x", target: Target(agent: .claudeCode), context: samplePack),
                                              requestId: "mine", onPreview: { p in seen.mutate { $0.append(p) } }) { _, _ in }
        #expect(result == .prompt(Fixtures.prompt))
        try await Task.sleep(for: .milliseconds(50))
        #expect(seen.value == ["## Goal", "## Goal\nLight the hallway"])
    }

    @Test func cancellingACompileSendsCompileCancel() async throws {
        let daemon = FakeDaemon()
        daemon.handler = { r, _ in
            switch r.method {
            case "compile.run": []
            case "compile.cancel": [.result(["cancelled": true])]
            default: FakeDaemon.standard(r)
            }
        }
        let client = makeClient(daemon)
        let task = Task {
            try await client.compile(CompileRequest(utterance: "x", target: Target(agent: .codex), context: samplePack),
                                     requestId: "r-9") { _, _ in }
        }
        _ = try await daemon.waitFor("compile.run")
        task.cancel()
        let cancel = try await daemon.waitFor("compile.cancel")
        #expect(cancel.params == ["requestId": "r-9"])
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    /// The coach's request: previews of the prompt so far reach only it, the result decodes, and cancelling the
    /// task (the user typed on) sends `compile.cancel` for its requestId.
    @Test func suggestStreamsPreviewsAndCancelsLikeACompile() async throws {
        let daemon = FakeDaemon()
        daemon.handler = { r, _ in
            switch r.method {
            case "prompt.suggest":
                guard r.params["requestId"] == "coach-1" else { return [] }
                return [
                    .notify("compile.partial", ["requestId": "coach-0", "prompt": "stale"]),
                    .notify("compile.partial", ["requestId": "coach-1", "prompt": "Fix the"]),
                    .result(["kind": "suggestion", "worth": true, "prompt": "Fix the layout shift.", "upgrades": [], "gist": "Names it",
                             "timings": ["totalMs": 400]]),
                ]
            case "compile.cancel": return [.result(["cancelled": true])]
            default: return FakeDaemon.standard(r)
            }
        }
        let client = makeClient(daemon)
        let seen = Locked<[String]>([])
        let params = RPC.PromptSuggest.Params(requestId: "coach-1", text: "make it stop jumping", target: Target(agent: .claudeCode),
                                              context: samplePack)
        let s = try await client.suggest(params) { p in seen.mutate { $0.append(p) } }
        #expect(s.prompt == "Fix the layout shift." && s.worth)
        try await Task.sleep(for: .milliseconds(50))
        #expect(seen.value == ["Fix the"])
        let sent = try await daemon.waitFor("prompt.suggest")
        #expect(sent.params["text"] == "make it stop jumping" && sent.params["target"]?["agent"] == "claude-code")

        var later = params
        later.requestId = "coach-2"
        let task = Task { try await client.suggest(later) }
        _ = try await daemon.waitFor("prompt.suggest", count: 2)
        task.cancel()
        let cancel = try await daemon.waitFor("compile.cancel")
        #expect(cancel.params == ["requestId": "coach-2"])
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    /// An engine without the coach answers method-not-found: the app turns the coach off until the engine restarts.
    @Test func suggestOnAnOlderEngineIsMethodNotFound() async throws {
        let client = makeClient(FakeDaemon())
        do {
            _ = try await client.suggest(.init(requestId: "c", text: "x", target: Target(agent: .codex), context: samplePack))
            Issue.record("expected method not found")
        } catch DaemonError.rpc(let e) {
            #expect(e.code == -32601)
        }
    }

    @Test func timesOutUnansweredCalls() async throws {
        let daemon = FakeDaemon()
        daemon.handler = { r, _ in r.method == "test.echo" ? [] : FakeDaemon.standard(r) }
        let client = makeClient(daemon, timeout: .milliseconds(80))
        try await client.start()
        await #expect(throws: DaemonError.timeout(method: "test.echo", seconds: 0.08)) {
            try await client.call(Echo.self, [:])
        }
    }

    @Test func restartsAfterACrashAndResendsSecrets() async throws {
        let daemon = FakeDaemon()
        daemon.handler = { r, launch in
            if r.method == "test.crash" { return [.exit(9)] }
            if r.method == "test.echo" { return [.result(["launch": .string("\(launch)")])] }
            return FakeDaemon.standard(r)
        }
        let client = makeClient(daemon)
        try await client.setSecrets([.openrouter: "sk-or-1"])
        try await client.start()
        #expect(daemon.requests.filter { $0.method == "config.setSecrets" }.count == 1)

        await #expect(throws: DaemonError.exited(status: 9, stderr: "boom")) { try await client.call(Crash.self, NoParams()) }

        // The next call waits for the restart, then succeeds against the new process.
        let out = try await client.call(Echo.self, [:])
        #expect(out == ["launch": "2"])
        #expect(daemon.launches == 2)
        let secrets = daemon.requests.filter { $0.method == "config.setSecrets" }
        #expect(secrets.count == 2)
        #expect(secrets.last?.params["secrets"] == ["openrouter": "sk-or-1"])
    }

    @Test func givesUpOnACrashLoop() async throws {
        let daemon = FakeDaemon()
        // Every launch dies during hello.
        daemon.handler = { r, _ in r.method == "sotto.hello" ? [.exit(1)] : [] }
        let client = makeClient(daemon, backoff: Backoff(base: .milliseconds(2), cap: .milliseconds(4), maxAttempts: 2))
        await #expect(throws: DaemonError.gaveUp(lastStatus: 1, stderr: "boom")) { try await client.start() }
        #expect(daemon.launches == 3) // first launch + 2 restarts
        guard case .failed = await client.status else { Issue.record("expected failed"); return }

        // An explicit start tries again from scratch.
        daemon.handler = { r, _ in FakeDaemon.standard(r) }
        try await client.start()
        #expect(await client.status == .ready(version: "1.2.3"))
    }

    @Test func rejectsAnIncompatibleProtocol() async throws {
        let daemon = FakeDaemon()
        daemon.handler = { r, _ in r.method == "sotto.hello" ? [.result(["version": "9.0.0", "protocol": 2])] : [] }
        let client = makeClient(daemon)
        await #expect(throws: DaemonError.incompatible(daemonVersion: "9.0.0", protocol: 2)) { try await client.start() }
        #expect(daemon.launches == 1)
    }

    @Test func missingBinaryFailsWithoutRetrying() async throws {
        let daemon = FakeDaemon()
        daemon.failLaunches(with: DaemonError.notFound(searched: ["/nope"]))
        let client = makeClient(daemon)
        await #expect(throws: DaemonError.notFound(searched: ["/nope"])) { try await client.call(Echo.self, [:]) }
        #expect(await client.status == .failed(.notFound(searched: ["/nope"])))
    }

    @Test func stopFailsInFlightCallsAndDoesNotRestart() async throws {
        let daemon = FakeDaemon()
        daemon.handler = { r, _ in r.method == "test.echo" ? [] : FakeDaemon.standard(r) }
        let client = makeClient(daemon)
        try await client.start()
        let pending = Task { try await client.call(Echo.self, [:]) }
        _ = try await daemon.waitFor("test.echo")
        await client.stop()
        await #expect(throws: DaemonError.stopped) { try await pending.value }
        try await Task.sleep(for: .milliseconds(50))
        #expect(daemon.launches == 1)
        #expect(await client.status == .stopped)
    }

    @Test func reportsStatusChanges() async throws {
        let daemon = FakeDaemon()
        let client = makeClient(daemon)
        let seen = Locked<[DaemonClient.Status]>([])
        await client.observe { event in if case .status(let s) = event { seen.mutate { $0.append(s) } } }
        try await client.start()
        #expect(seen.value == [.stopped, .starting, .ready(version: "1.2.3")])
    }
}

/// A process-backed run against a scripted daemon over real pipes.
@Suite(.enabled(if: FileManager.default.isExecutableFile(atPath: "/usr/bin/python3")))
struct ProcessTransportTests {
    private func client() throws -> DaemonClient {
        let script = try #require(Bundle.module.url(forResource: "fake-daemon", withExtension: "py", subdirectory: "Fixtures"))
        return DaemonClient(options: .init(clientVersion: "test", requestTimeout: .seconds(10),
                                           backoff: Backoff(base: .milliseconds(10), maxAttempts: 3)),
                            makeTransport: { ProcessTransport(executable: URL(fileURLWithPath: "/usr/bin/python3"), arguments: [script.path]) })
    }

    @Test func compilesOverStdio() async throws {
        let client = try client()
        let stages = Locked<[CompileStage]>([])
        let result = try await client.compile(CompileRequest(utterance: "light the hallway", target: Target(agent: .claudeCode),
                                                             context: samplePack), requestId: "p1") { s, _ in stages.mutate { $0.append(s) } }
        guard case .prompt(let p) = result else { Issue.record("expected a prompt"); return }
        #expect(p.terms.map(\.term) == ["global illumination"])
        #expect(stages.value == [.context, .intent, .render, .done])
        await client.stop()
    }

    @Test func survivesACrashWithItsStderr() async throws {
        let client = try client()
        try await client.start()
        do {
            _ = try await client.call(Crash.self, NoParams())
            Issue.record("expected the daemon to exit")
        } catch DaemonError.exited(let status, let stderr) {
            #expect(status == 3)
            #expect(stderr?.contains("simulated crash") == true)
        }
        let echoed = try await client.call(Echo.self, ["back": "again"])
        #expect(echoed == ["back": "again"])
        await client.stop()
    }
}

/// Runs against the real `sotto daemon` when CI provides one (SOTTO_DAEMON_BIN).
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SOTTO_DAEMON_BIN"] != nil))
struct RealDaemonTests {
    /// The real `sotto daemon` with an empty config dir and no keys, so nothing reaches a model.
    static func client(environment extra: [String: String] = [:]) throws -> DaemonClient {
        let path = try #require(ProcessInfo.processInfo.environment["SOTTO_DAEMON_BIN"])
        let configDir = FileManager.default.temporaryDirectory.appendingPathComponent("sotto-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
        var env = ProcessInfo.processInfo.environment.filter { !$0.key.hasSuffix("_API_KEY") && !$0.key.hasPrefix("SOTTO_CLOUD") }
        env["SOTTO_CONFIG_DIR"] = configDir.path
        env.merge(extra) { _, new in new }
        let frozen = env
        return DaemonClient(options: .init(clientVersion: "ci"),
                            makeTransport: { ProcessTransport(executable: URL(fileURLWithPath: path), environment: frozen) })
    }

    static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    @Test func helloConfigAndProviders() async throws {
        let client = try Self.client()
        try await client.start()
        guard case .ready = await client.status else { Issue.record("daemon not ready"); return }
        let config = try await client.config()
        #expect(!config.compileModel.isEmpty)
        _ = try await client.providers()
        await client.stop()
    }

    @Test func gathersThisRepo() async throws {
        let client = try Self.client()
        let pack = try await client.gatherContext(cwd: Self.repoRoot.path, app: AppContext(bundleId: "com.mitchellh.ghostty", name: "Ghostty", agent: .claudeCode))
        #expect(pack.repo?.root == Self.repoRoot.path)
        #expect(pack.app?.agent == .claudeCode)
        await client.stop()
    }

    /// No model configured: a prompt gets the spec's "No model" card, and "Insert what I said" lands the
    /// words through the local cleaner. (Plain dictation never reaches the daemon at all.)
    @Test func noModelIsExplainedAndTheWordsStillLand() async throws {
        let client = try Self.client()
        var session = DictationSession(idPrefix: "real")
        let terminal = Situation.resolve(bundleId: "com.mitchellh.ghostty", name: "Ghostty", terminal: harness("claude-code"), cwd: nil, focus: .unknown)
        _ = session.handle(.startHold(terminal))
        _ = session.handle(.finishSpeaking)
        let effects = session.handle(.transcribed("um so like can you make the water shinier"))
        guard case .compile(let id, let utterance, let target, let mode, _) = effects.first else { Issue.record("expected compile"); return }
        do {
            _ = try await client.compile(CompileRequest(utterance: utterance, target: target, context: .minimal(app: terminal.app), mode: mode),
                                         requestId: id) { _, _ in }
            Issue.record("expected the daemon to report no model")
        } catch let e as DaemonError {
            let error = e.userFacing(hasWords: true)
            #expect(error.title == "No model reachable")
            #expect(error.actions == [.insertAsSpoken, .openModels])
            _ = session.handle(.daemonFailed(requestId: id, error))
            let after = session.handle(.recover(.insertAsSpoken))
            guard case .inserted(let inserted) = session.phase else { Issue.record("the words didn't land"); return }
            #expect(inserted.plainCleanup)
            #expect(after.contains(.insert(text: inserted.text, submit: false)))
        }
        await client.stop()
    }

    /// The Agents page, the Lexicon page and the plan card against the real engine, in a throwaway config dir.
    @Test func agentPrefsUserTermsAndUsage() async throws {
        let client = try Self.client()
        var config = try await client.setConfig(SottoConfigPatch(agents: [.codex: AgentPrefsPatch(doneWhen: .set(false), model: .set("gpt-6.3"))]))
        #expect(config.prefs(.codex) == AgentPrefs(doneWhen: false, model: "gpt-6.3"))
        config = try await client.setConfig(SottoConfigPatch(agents: [.codex: AgentPrefsPatch(model: .reset)]))
        #expect(config.prefs(.codex) == AgentPrefs(doneWhen: false))

        let page = try await client.lexicon(.init(limit: 5, cwd: Self.repoRoot.path))
        #expect(page.entries.count == 5 && page.total >= 5 && !page.fields.isEmpty && page.user.isEmpty)
        let field = try #require(page.fields.first)
        let filtered = try await client.lexicon(.init(field: field.field, limit: 200))
        #expect(filtered.total == field.count && filtered.entries.allSatisfy { $0.field == field.field })
        let saved = try await client.setUserTerms([UserTerm(term: " Rayna "), UserTerm(term: "rayna"), UserTerm(term: "Sotto", definition: "the app")])
        #expect(saved.map(\.term) == ["Rayna", "Sotto"])
        #expect(try await client.lexicon(.init(limit: 1)).user == saved)

        do {
            _ = try await client.usage()
            Issue.record("expected no model")
        } catch DaemonError.rpc(let e) {
            #expect(e.code == -32001)
        }
        await client.stop()
    }

    /// The Usage page and the Claude status-line switch against the real engine, with HOME and Claude Code's
    /// settings in a throwaway folder: the report decodes, and on/off puts the user's own status line back exactly.
    @Test func usageReportAndTheStatusLineSwitch() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("sotto-home-\(UUID().uuidString)")
        let claude = home.appendingPathComponent(".claude")
        try FileManager.default.createDirectory(at: claude, withIntermediateDirectories: true)
        let settings = claude.appendingPathComponent("settings.json")
        let mine = #"{"statusLine":{"type":"command","command":"echo mine","padding":1},"theme":"dark"}"#
        try Data(mine.utf8).write(to: settings)
        let client = try Self.client(environment: ["HOME": home.path, "CLAUDE_CONFIG_DIR": claude.path])

        let report = try await client.tokenUsage(days: 7)
        #expect(report.daily.count == 7)
        #expect(report.withoutLogs == [.cursor])
        #expect(report.plans.first { $0.service == .claude }?.needsStatusLine == true)

        let before = try await client.claudeStatusLine()
        #expect(!before.installed && before.settingsPath == settings.path)
        let on = try await client.setClaudeStatusLine(true)
        #expect(on.installed && on.changed == true)
        let written = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: settings))
        guard case .string(let command)? = written["statusLine"]?["command"] else { Issue.record("no status line command"); return }
        #expect(command.contains("usage-statusline") && command.contains("echo mine"))
        #expect(written["theme"] == "dark" && written["statusLine"]?["padding"] == 1)
        #expect(try await client.claudeStatusLine().installed)
        #expect(try await client.setClaudeStatusLine(true).changed == false)

        let off = try await client.setClaudeStatusLine(false)
        #expect(!off.installed && off.changed == true)
        let restored = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: settings))
        #expect(restored == (try JSONDecoder().decode(JSONValue.self, from: Data(mine.utf8))))
        await client.stop()
    }

    /// Pack v2's gather params and a catalog harness on the target: the engine takes both.
    @Test func gatherWithPageAndProjectAndCompileForAHarness() async throws {
        let client = try Self.client()
        let page = BrowserPage(url: "https://chat.deepseek.com/a/chat/s/1", title: "Shader banding - DeepSeek")
        let tab = Situation.resolve(bundleId: "com.google.Chrome", name: "Chrome", terminal: nil, cwd: nil, focus: .unknown, page: page)
        guard case .compile(let target) = tab.route else { Issue.record("a DeepSeek tab should compile"); return }
        #expect(target == Target(agent: .other, harness: "deepseek-web"))
        let params = RPC.ContextGather.Params(tab, project: Self.repoRoot.path)
        #expect(params.harness == "deepseek-web")
        let pack = try await client.gatherContext(params)
        #expect(pack.app?.bundleId == "com.google.Chrome")
        // A model read for a harness is only ever read for the one asked about.
        if let model = pack.model { #expect(model.harness == "deepseek-web") }
        do {
            _ = try await client.compile(CompileRequest(utterance: "fix the banding", target: target, context: pack), requestId: "harness") { _, _ in }
            Issue.record("expected no model")
        } catch DaemonError.rpc(let e) {
            #expect(e.code == -32001) // no model, not invalid params: the harness field is accepted
        }
        await client.stop()
    }

    /// The coach against the real engine with no model: `prompt.suggest` takes the params (no invalid-params
    /// error) and reports no model. Until the engine serves it, the engine answers method-not-found and this test
    /// says so and stops.
    @Test func promptSuggestTakesTheContract() async throws {
        let client = try Self.client()
        let tab = Situation.resolve(bundleId: "com.google.Chrome", name: "Chrome", terminal: nil, cwd: nil, focus: .unknown,
                                    page: BrowserPage(url: "https://chatgpt.com/c/1", title: "ChatGPT"))
        guard case .compile(let target) = tab.route else { Issue.record("a ChatGPT tab should compile"); return }
        let pack = try await client.gatherContext(RPC.ContextGather.Params(tab))
        do {
            let s = try await client.suggest(.init(requestId: "coach-real", text: "make the cards stop jumping around when the images load",
                                                   target: target, context: pack))
            Issue.record("expected no model, got a suggestion (worth: \(s.worth))")
        } catch DaemonError.rpc(let e) where e.code == -32601 {
            print("prompt.suggest: this engine doesn't serve it yet (method not found); skipped")
        } catch DaemonError.rpc(let e) {
            #expect(e.code == -32001) // no model, not invalid params
        }
        await client.stop()
    }

    @Test func retargetOfAnUnknownRequestFailsCleanly() async throws {
        let client = try Self.client()
        do {
            _ = try await client.retarget(requestId: "never-compiled", target: Target(agent: .codex))
            Issue.record("expected an error")
        } catch DaemonError.rpc(let e) {
            #expect(e.code == -32004)
            #expect(RPCFailure(e).kind == "unknown_request")
        }
        await client.stop()
    }

    /// A prompt from history after a daemon restart: the fresh daemon holds nothing, so it renders from
    /// `restore`. Built from the real compiler output in design/examples and round-tripped through the
    /// history file format first. No model call.
    @Test func retargetFromHistoryUsesRestore() async throws {
        let examples = try DesignExample.load(from: Self.repoRoot.appendingPathComponent("design/examples/examples.json"))
        let example = try #require(examples.first { $0.compiled(for: .claudeCode) != nil })
        let result = try #require(example.compiled(for: .claudeCode))
        let app = AppContext(name: "Ghostty", agent: .claudeCode)
        let request = CompileRequest(utterance: example.utterance, target: Target(agent: .claudeCode),
                                     context: .minimal(app: app), mode: .compile)
        let entry = HistoryEntry(date: Date(), utterance: example.utterance, text: result.prompt, kind: .prompt, app: app,
                                 target: request.target, requestId: "earlier-launch-1",
                                 restore: RetargetRestore(request: request, result: result))
        let stored = try JSONDecoder().decode(HistoryEntry.self, from: JSONEncoder().encode(entry))

        let client = try Self.client()
        guard case .prompt(let codex) = try await client.retarget(requestId: "earlier-launch-1", target: Target(agent: .codex),
                                                                  restore: stored.restore) else {
            Issue.record("retarget asked a question"); return
        }
        #expect(codex.profile.hasPrefix("codex"))
        #expect(!codex.prompt.isEmpty && codex.prompt != result.prompt)
        // The daemon now holds it, so a plain retarget of the same id works too.
        guard case .prompt(let back) = try await client.retarget(requestId: "earlier-launch-1", target: Target(agent: .claudeCode)) else {
            Issue.record("retarget asked a question"); return
        }
        #expect(back.profile.hasPrefix("claude"))
        await client.stop()
    }

    /// One real compile and retarget through OpenRouter. Opt in with SOTTO_LIVE=1 (it spends a little).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SOTTO_LIVE"] == "1"))
    func liveCompileAndRetarget() async throws {
        let key = ProcessInfo.processInfo.environment["OPENROUTER_API_KEY"] ?? "proxy-injected"
        let client = try Self.client(environment: ["OPENROUTER_API_KEY": key])
        try await client.start()
        _ = try await client.setConfig(SottoConfigPatch(providerOrder: [.openrouter]))
        let pack = try await client.gatherContext(cwd: Self.repoRoot.path, app: AppContext(name: "Ghostty", agent: .claudeCode))
        let stages = Locked<[CompileStage]>([])
        let lexiconDetail = Locked<String?>(nil)
        let result = try await client.compile(
            CompileRequest(utterance: "the history list in the mac app should let me delete an entry with backspace and undo it",
                           target: Target(agent: .claudeCode), context: pack, mode: .compile),
            requestId: "live-1") { stage, detail in
                stages.mutate { $0.append(stage) }
                if stage == .lexicon { lexiconDetail.mutate { $0 = detail } }
            }
        #expect(lexiconDetail.value?.hasSuffix("found") == true)
        switch result {
        case .prompt(let p):
            #expect(!p.prompt.isEmpty)
            #expect(stages.value.contains(.render))
            guard case .prompt(let codex) = try await client.retarget(requestId: "live-1", target: Target(agent: .codex)) else {
                Issue.record("retarget asked a question"); return
            }
            #expect(codex.profile.hasPrefix("codex"))
        case .question(let q):
            #expect(!q.options.isEmpty)
        }
        await client.stop()
    }
}

final class Locked<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: T
    init(_ v: T) { _value = v }
    var value: T { lock.withLock { _value } }
    func mutate(_ f: (inout T) -> Void) { lock.withLock { f(&_value) } }
}
