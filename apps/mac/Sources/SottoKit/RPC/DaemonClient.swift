import Foundation

/// Exponential restart delays for a daemon that exits unexpectedly. After `maxAttempts` consecutive
/// crashes (a crash loop), automatic restarts stop and the user is told.
public struct Backoff: Sendable, Equatable {
    public var base: Duration
    public var factor: Double
    public var cap: Duration
    public var maxAttempts: Int

    public init(base: Duration = .milliseconds(250), factor: Double = 2, cap: Duration = .seconds(8), maxAttempts: Int = 6) {
        self.base = base
        self.factor = factor
        self.cap = cap
        self.maxAttempts = maxAttempts
    }

    /// Delay before restart number `attempt` (1-based), or nil once restarts should stop.
    public func delay(attempt: Int) -> Duration? {
        guard attempt >= 1, attempt <= maxAttempts else { return nil }
        let scaled = base * pow(factor, Double(attempt - 1))
        return min(scaled, cap)
    }
}

/// JSON-RPC client for `sotto daemon` over stdio.
///
/// Correlates responses to requests, routes `compile.progress` notifications, cancels in-flight work
/// when the calling task is cancelled, times calls out, and restarts a daemon that dies, with backoff.
/// On every (re)start it says hello, checks the protocol, and hands over the Keychain secrets again.
public actor DaemonClient {
    public enum Status: Sendable, Equatable {
        case stopped
        case starting
        case ready(version: String)
        case restarting(attempt: Int)
        case failed(DaemonError)
    }

    public enum Event: Sendable, Equatable {
        case status(Status)
        case notification(DaemonNotification)
    }

    public struct Options: Sendable {
        public var clientName: String
        public var clientVersion: String
        public var requestTimeout: Duration
        public var compileTimeout: Duration
        public var transcribeTimeout: Duration
        public var backoff: Backoff
        /// A daemon that stays up this long resets the crash counter.
        public var stableAfter: Duration

        public init(clientName: String = "sotto-mac", clientVersion: String, requestTimeout: Duration = .seconds(20),
                    compileTimeout: Duration = .seconds(90), transcribeTimeout: Duration = .seconds(60),
                    backoff: Backoff = Backoff(), stableAfter: Duration = .seconds(30)) {
            self.clientName = clientName
            self.clientVersion = clientVersion
            self.requestTimeout = requestTimeout
            self.compileTimeout = compileTimeout
            self.transcribeTimeout = transcribeTimeout
            self.backoff = backoff
            self.stableAfter = stableAfter
        }
    }

    public typealias Sleep = @Sendable (Duration) async throws -> Void
    public typealias ProgressHandler = @Sendable (CompileStage, String?) -> Void
    public typealias PreviewHandler = @Sendable (String) -> Void

    private struct Pending {
        let method: String
        let continuation: CheckedContinuation<JSONValue, Error>
        var timeout: Task<Void, Never>?
        /// A compile's request id: its progress and preview handlers stop the moment its response is read, so a
        /// notification on a later line never reaches them.
        var compile: String?
    }

    private let makeTransport: @Sendable () throws -> any DaemonTransport
    private let options: Options
    private let sleep: Sleep

    private var transport: (any DaemonTransport)?
    private var generation = 0
    private var pending: [Int: Pending] = [:]
    private var nextId = 1
    private var readyWaiters: [CheckedContinuation<Void, Error>] = []
    private var crashes = 0
    private var wantsRunning = false
    private var secrets: [ProviderKind: String] = [:]
    private var progress: [String: ProgressHandler] = [:]
    private var previews: [String: PreviewHandler] = [:]
    private var observer: (@Sendable (Event) -> Void)?

    public private(set) var status: Status = .stopped {
        didSet { if status != oldValue { observer?(.status(status)) } }
    }

    public init(options: Options, sleep: @escaping Sleep = { try await Task.sleep(for: $0) },
                makeTransport: @escaping @Sendable () throws -> any DaemonTransport) {
        self.options = options
        self.sleep = sleep
        self.makeTransport = makeTransport
    }

    /// Status changes and notifications. Called on the actor; hop to your own isolation inside.
    public func observe(_ handler: @escaping @Sendable (Event) -> Void) {
        observer = handler
        handler(.status(status))
    }

    // MARK: Lifecycle

    /// Starts the daemon (or restarts one that gave up) and waits until it is ready.
    public func start() async throws {
        crashes = 0
        try await ensureReady()
    }

    public func stop() {
        wantsRunning = false
        generation += 1
        transport?.stop()
        transport = nil
        failAll(DaemonError.stopped)
        status = .stopped
    }

    private func ensureReady() async throws {
        switch status {
        case .ready:
            return
        case .stopped, .failed:
            wantsRunning = true
            launch()
            // A launch can fail synchronously (binary missing); don't wait for a readiness that won't come.
            if case .failed(let e) = status { throw e }
        case .starting, .restarting:
            break
        }
        try await withCheckedThrowingContinuation { readyWaiters.append($0) }
    }

    private func launch() {
        generation += 1
        let gen = generation
        status = .starting
        let events: AsyncStream<TransportEvent>
        do {
            let t = try makeTransport()
            events = try t.start()
            transport = t
        } catch {
            // A missing or unlaunchable binary won't fix itself by retrying.
            let e = error as? DaemonError ?? .launchFailed(path: "sotto", reason: "\(error)")
            fail(with: e)
            return
        }
        Task { [weak self] in
            for await event in events { await self?.handle(event, generation: gen) }
        }
        Task { await self.handshake(generation: gen) }
    }

    private func handshake(generation gen: Int) async {
        do {
            let hello = try await rawCall(RPC.Hello.self, .init(client: options.clientName, version: options.clientVersion),
                                          timeout: options.requestTimeout)
            guard hello.protocol == 1 else { throw DaemonError.incompatible(daemonVersion: hello.version, protocol: hello.protocol) }
            if !secrets.isEmpty {
                _ = try await rawCall(RPC.ConfigSetSecrets.self, .init(secrets: secrets), timeout: options.requestTimeout)
            }
            guard gen == generation else { return }
            status = .ready(version: hello.version)
            let waiters = readyWaiters
            readyWaiters = []
            for w in waiters { w.resume() }
            Task { [sleep, stable = options.stableAfter] in
                guard (try? await sleep(stable)) != nil else { return }
                self.markStable(generation: gen)
            }
        } catch let e as DaemonError {
            guard gen == generation else { return }
            switch e {
            case .incompatible, .badResponse:
                fail(with: e)
            default:
                // Hung or crashed during hello: kill it and let the exit path apply backoff.
                transport?.stop()
            }
        } catch {
            guard gen == generation else { return }
            transport?.stop()
        }
    }

    private func markStable(generation gen: Int) {
        if gen == generation, case .ready = status { crashes = 0 }
    }

    private func fail(with error: DaemonError) {
        wantsRunning = false
        generation += 1
        transport?.stop()
        transport = nil
        failAll(error)
        status = .failed(error)
    }

    private func failAll(_ error: Error) {
        let calls = pending
        pending = [:]
        for (_, p) in calls {
            p.timeout?.cancel()
            p.continuation.resume(throwing: error)
        }
        let waiters = readyWaiters
        readyWaiters = []
        for w in waiters { w.resume(throwing: error) }
    }

    // MARK: Incoming

    private func handle(_ event: TransportEvent, generation gen: Int) {
        guard gen == generation else { return }
        switch event {
        case .line(let line):
            switch JSONRPC.decode(line: line) {
            case .response(let id, let result):
                guard let p = pending.removeValue(forKey: id) else { return }
                settle(p)
                switch result {
                case .success(let value): p.continuation.resume(returning: value)
                case .failure(let error): p.continuation.resume(throwing: DaemonError.rpc(error))
                }
            case .notification(let method, let params):
                guard let n = DaemonNotification.parse(method: method, params: params) else { return }
                switch n {
                case .compileProgress(let requestId, let stage, let detail): progress[requestId]?(stage, detail)
                // Only the compile in flight hears its previews: a stale or finished id has no handler.
                case .compilePartial(let requestId, let prompt): previews[requestId]?(prompt)
                default: break
                }
                observer?(.notification(n))
            case .invalid:
                // Not JSON-RPC (a stray print on stdout). Nothing to correlate it with, so it is dropped.
                return
            }
        case .exit(let code, let stderr):
            transport = nil
            let calls = pending
            pending = [:]
            for (_, p) in calls {
                p.timeout?.cancel()
                p.continuation.resume(throwing: DaemonError.exited(status: code, stderr: stderr))
            }
            guard wantsRunning else {
                status = .stopped
                return
            }
            crashes += 1
            guard let delay = options.backoff.delay(attempt: crashes) else {
                fail(with: .gaveUp(lastStatus: code, stderr: stderr))
                return
            }
            status = .restarting(attempt: crashes)
            Task { [sleep] in
                guard (try? await sleep(delay)) != nil else { return }
                self.relaunch(after: gen)
            }
        }
    }

    private func relaunch(after gen: Int) {
        guard gen == generation, wantsRunning, case .restarting = status else { return }
        launch()
    }

    // MARK: Calls

    /// Calls a method, starting the daemon first if needed.
    public func call<M: RPCMethod>(_ method: M.Type, _ params: M.Params, timeout: Duration? = nil) async throws -> M.Result {
        try await call(method, params, timeout: timeout, compile: nil)
    }

    private func call<M: RPCMethod>(_ method: M.Type, _ params: M.Params, timeout: Duration?, compile: String?) async throws -> M.Result {
        try Task.checkCancellation()
        try await ensureReady()
        return try await rawCall(method, params, timeout: timeout ?? options.requestTimeout, compile: compile)
    }

    private func rawCall<M: RPCMethod>(_ method: M.Type, _ params: M.Params, timeout: Duration, compile: String? = nil) async throws -> M.Result {
        guard let transport else { throw DaemonError.stopped }
        let id = nextId
        nextId += 1
        let line = try JSONRPC.encodeRequest(id: id, method: M.name, params: params)
        let value: JSONValue = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<JSONValue, Error>) in
                register(id: id, method: M.name, continuation: c, timeout: timeout, compile: compile)
                do {
                    try transport.send(line)
                } catch {
                    resolve(id: id, with: .failure(error))
                }
            }
        } onCancel: {
            Task { await self.resolve(id: id, with: .failure(CancellationError())) }
        }
        do {
            return try value.decode(M.Result.self)
        } catch {
            throw DaemonError.badResponse(method: M.name, detail: "\(error)")
        }
    }

    private func register(id: Int, method: String, continuation: CheckedContinuation<JSONValue, Error>, timeout: Duration,
                          compile: String?) {
        let seconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
        let timer = Task { [sleep] in
            guard (try? await sleep(timeout)) != nil else { return }
            await self.resolve(id: id, with: .failure(DaemonError.timeout(method: method, seconds: seconds)))
        }
        pending[id] = Pending(method: method, continuation: continuation, timeout: timer, compile: compile)
    }

    private func settle(_ p: Pending) {
        p.timeout?.cancel()
        guard let requestId = p.compile else { return }
        progress[requestId] = nil
        previews[requestId] = nil
    }

    private func resolve(id: Int, with result: Result<JSONValue, Error>) {
        guard let p = pending.removeValue(forKey: id) else { return }
        settle(p)
        p.continuation.resume(with: result)
    }

    // MARK: Typed API

    /// Stores the secrets (re-sent on every restart) and hands them to the running daemon.
    public func setSecrets(_ secrets: [ProviderKind: String]) async throws {
        self.secrets = secrets
        guard case .ready = status else { return }
        _ = try await rawCall(RPC.ConfigSetSecrets.self, .init(secrets: secrets), timeout: options.requestTimeout)
    }

    public func gatherContext(cwd: String?, app: AppContext?) async throws -> ContextPack {
        try await gatherContext(.init(cwd: cwd, app: app))
    }

    public func gatherContext(_ params: RPC.ContextGather.Params) async throws -> ContextPack {
        try await call(RPC.ContextGather.self, params)
    }

    /// Runs a compile. Progress arrives on `onProgress`, previews of the prompt so far on `onPreview` (only until
    /// the result). Cancelling the calling task sends `compile.cancel`.
    public func compile(_ request: CompileRequest, requestId: String, onPreview: @escaping PreviewHandler = { _ in },
                        onProgress: @escaping ProgressHandler) async throws -> CompileResult {
        progress[requestId] = onProgress
        previews[requestId] = onPreview
        defer {
            progress[requestId] = nil
            previews[requestId] = nil
        }
        return try await withTaskCancellationHandler {
            try await call(RPC.CompileRun.self, .init(request: request, requestId: requestId), timeout: options.compileTimeout,
                           compile: requestId)
        } onCancel: {
            Task { _ = try? await self.call(RPC.CompileCancel.self, .init(requestId: requestId)) }
        }
    }

    /// Asks the coach for a better version of a typed prompt (`prompt.suggest`). Previews of the prompt so far
    /// arrive on `onPreview` until the result; cancelling the calling task sends `compile.cancel`. Bounded by the
    /// ordinary request timeout: a suggestion that takes longer is no use to someone typing.
    public func suggest(_ params: RPC.PromptSuggest.Params, onPreview: @escaping PreviewHandler = { _ in }) async throws -> PromptSuggestion {
        let requestId = params.requestId
        previews[requestId] = onPreview
        defer { previews[requestId] = nil }
        return try await withTaskCancellationHandler {
            try await call(RPC.PromptSuggest.self, params, timeout: options.requestTimeout, compile: requestId)
        } onCancel: {
            Task { _ = try? await self.call(RPC.CompileCancel.self, .init(requestId: requestId)) }
        }
    }

    /// Re-renders a compiled prompt for another target. Pass `restore` when the daemon may not hold the
    /// request any more (history, or after a restart); the daemon uses what it holds first.
    public func retarget(requestId: String, target: Target, restore: RetargetRestore? = nil) async throws -> CompileResult {
        try await call(RPC.CompileRetarget.self, .init(requestId: requestId, target: target, restore: restore))
    }

    /// Fire-and-forget on key-down; callers ignore failures (a cold connection only costs time).
    public func warm(target: Target?) async throws -> RPC.ProviderWarm.Result {
        try await call(RPC.ProviderWarm.self, .init(target: target))
    }

    public func transcribe(_ params: RPC.TranscribeRun.Params) async throws -> RPC.TranscribeRun.Result {
        try await call(RPC.TranscribeRun.self, params, timeout: options.transcribeTimeout)
    }

    public func providers() async throws -> [ProviderInfo] {
        try await call(RPC.ProvidersList.self, NoParams())
    }

    public func detectLocalProviders() async throws -> [ProviderInfo] {
        try await call(RPC.ProvidersDetectLocal.self, NoParams())
    }

    public func testProvider(kind: ProviderKind, model: String) async throws -> RPC.ProvidersTest.Result {
        try await call(RPC.ProvidersTest.self, .init(kind: kind, model: model), timeout: options.compileTimeout)
    }

    public func config() async throws -> SottoConfig {
        try await call(RPC.ConfigGet.self, NoParams())
    }

    public func setConfig(_ patch: SottoConfigPatch) async throws -> SottoConfig {
        try await call(RPC.ConfigSet.self, .init(patch: patch))
    }

    public func lexicon(_ params: RPC.LexiconList.Params) async throws -> RPC.LexiconList.Result {
        try await call(RPC.LexiconList.self, params)
    }

    public func setUserTerms(_ terms: [UserTerm]) async throws -> [UserTerm] {
        try await call(RPC.LexiconSetUserTerms.self, .init(terms: terms)).terms
    }

    public func usage() async throws -> AccountUsage {
        try await call(RPC.AccountUsageGet.self, NoParams())
    }
}

extension DaemonClient: TokenUsageSource {
    public func tokenUsage(days: Int) async throws -> TokenUsage.Report {
        try await call(RPC.UsageReport.self, .init(days: days))
    }

    public func claudeStatusLine() async throws -> ClaudeStatusLine {
        try await call(RPC.StatusLineStatus.self, NoParams())
    }

    /// Turns the status-line capture on or off; only ever called from the user's own switch.
    public func setClaudeStatusLine(_ on: Bool) async throws -> ClaudeStatusLine {
        on ? try await call(RPC.StatusLineInstall.self, NoParams()) : try await call(RPC.StatusLineUninstall.self, NoParams())
    }
}
