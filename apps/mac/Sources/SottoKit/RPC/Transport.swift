import Foundation

public enum TransportEvent: Sendable, Equatable {
    case line(String)
    case exit(status: Int32, stderr: String?)
}

/// A running daemon connection. One instance per process launch; the client makes a new one to restart.
public protocol DaemonTransport: Sendable {
    /// Starts the daemon. Events arrive in order; `.exit` is always the last one.
    func start() throws -> AsyncStream<TransportEvent>
    func send(_ line: String) throws
    func stop()
}

/// Runs `sotto daemon` as a child process with stdio pipes. Works on macOS and Linux.
public final class ProcessTransport: DaemonTransport, @unchecked Sendable {
    // @unchecked: all mutable state is guarded by `lock`; Process and FileHandle are used per their thread-safety docs.
    private let executable: URL
    private let arguments: [String]
    private let environment: [String: String]?
    private let lock = NSLock()
    private var process: Process?
    private var stdin: FileHandle?
    private var stderrTail = TailBuffer(limit: 4096)

    public init(executable: URL, arguments: [String] = ["daemon"], environment: [String: String]? = nil) {
        self.executable = executable
        self.arguments = arguments
        self.environment = environment
    }

    public func start() throws -> AsyncStream<TransportEvent> {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        if let environment { process.environment = environment }
        let input = Pipe(), output = Pipe(), errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors

        let (stream, continuation) = AsyncStream<TransportEvent>.makeStream()
        // stdout and the termination handler run on different threads; this lock orders them so every
        // line is yielded before `.exit`.
        let outputDone = DispatchSemaphore(value: 0)
        let splitter = LockedSplitter()

        output.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                if let rest = splitter.flush() { continuation.yield(.line(rest)) }
                outputDone.signal()
                return
            }
            for line in splitter.feed(chunk) { continuation.yield(.line(line)) }
        }
        errors.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            if chunk.isEmpty { handle.readabilityHandler = nil; return }
            self?.lock.withLock { self?.stderrTail.append(chunk) }
        }
        process.terminationHandler = { [weak self] p in
            // stdout reaches EOF when the process exits; wait briefly so trailing lines come first.
            _ = outputDone.wait(timeout: .now() + 1)
            let tail = self?.lock.withLock { self?.stderrTail.text }
            continuation.yield(.exit(status: p.terminationStatus, stderr: tail ?? nil))
            continuation.finish()
        }

        do {
            try process.run()
        } catch {
            output.fileHandleForReading.readabilityHandler = nil
            errors.fileHandleForReading.readabilityHandler = nil
            throw DaemonError.launchFailed(path: executable.path, reason: error.localizedDescription)
        }
        lock.withLock {
            self.process = process
            self.stdin = input.fileHandleForWriting
        }
        return stream
    }

    public func send(_ line: String) throws {
        guard let stdin = lock.withLock({ self.stdin }) else { throw DaemonError.stopped }
        do {
            try stdin.write(contentsOf: Data((line + "\n").utf8))
        } catch {
            throw DaemonError.exited(status: -1, stderr: lock.withLock { stderrTail.text })
        }
    }

    public func stop() {
        let (process, stdin) = lock.withLock { (self.process, self.stdin) }
        // Closing stdin asks the daemon to exit cleanly; terminate covers one that doesn't.
        try? stdin?.close()
        if let process, process.isRunning { process.terminate() }
        lock.withLock { self.stdin = nil }
    }
}

private final class LockedSplitter: @unchecked Sendable {
    // @unchecked: `splitter` is only touched under `lock`.
    private let lock = NSLock()
    private var splitter = LineSplitter()
    func feed(_ data: Data) -> [String] { lock.withLock { splitter.feed(data) } }
    func flush() -> String? { lock.withLock { splitter.flush() } }
}

/// Keeps the last `limit` bytes of a stream (the daemon's stderr, shown when it crashes).
struct TailBuffer: Sendable {
    let limit: Int
    private var data = Data()

    init(limit: Int) { self.limit = limit }

    mutating func append(_ chunk: Data) {
        data.append(chunk)
        if data.count > limit { data = Data(data.suffix(limit)) }
    }

    var text: String? {
        let s = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }
}
