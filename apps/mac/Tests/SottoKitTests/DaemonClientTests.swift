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
    @Test func helloConfigAndProviders() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["SOTTO_DAEMON_BIN"])
        let client = DaemonClient(options: .init(clientVersion: "ci"),
                                  makeTransport: { ProcessTransport(executable: URL(fileURLWithPath: path)) })
        try await client.start()
        guard case .ready = await client.status else { Issue.record("daemon not ready"); return }
        let config = try await client.config()
        #expect(!config.compileModel.isEmpty)
        _ = try await client.providers()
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
