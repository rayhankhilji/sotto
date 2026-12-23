import Foundation

/// One row of the process table, as read with sysctl(KERN_PROC) on macOS.
public struct ProcessEntry: Sendable, Equatable {
    public var pid: Int32
    public var ppid: Int32
    /// Process group.
    public var pgid: Int32
    /// Foreground process group of the controlling terminal, or <= 0 when there is none.
    public var tpgid: Int32
    /// Controlling terminal device, or nil.
    public var tty: Int32?
    /// Executable base name (`p_comm`).
    public var name: String
    /// argv, when it was read (only needed for interpreter-hosted agents like `node …/claude-code/cli.js`).
    public var arguments: [String]

    public init(pid: Int32, ppid: Int32, pgid: Int32, tpgid: Int32, tty: Int32?, name: String, arguments: [String] = []) {
        self.pid = pid
        self.ppid = ppid
        self.pgid = pgid
        self.tpgid = tpgid
        self.tty = tty
        self.name = name
        self.arguments = arguments
    }
}

/// A terminal session (one tab/pane) under the frontmost terminal app.
public struct TerminalSession: Sendable, Equatable {
    public var tty: Int32
    /// The foreground job's leader: what the user is typing into. Its cwd is the repo they mean.
    public var foreground: ProcessEntry
    /// The harness running in it, from the catalog's process names.
    public var target: TargetCatalog.Entry?
}

/// Finds which terminal session the user is talking to and what runs in it. Pure; IO lives in the app.
public enum TerminalResolver {
    /// Processes that host a terminal app's shells without being its children. iTerm2 runs sessions under
    /// `iTermServer-<version>` daemons (so they survive a restart), which launchd adopts. `p_comm` is
    /// truncated to 16 characters, hence the prefix match.
    public static func hostRoots(bundleId: String?, processes: [ProcessEntry]) -> [Int32] {
        guard bundleId == "com.googlecode.iterm2" else { return [] }
        return processes.filter { $0.name.hasPrefix("iTermServer") }.map(\.pid)
    }

    /// Terminal sessions whose processes descend from `appPid` (or from one of `hostRoots`), one per tty.
    public static func sessions(appPid: Int32, hostRoots: [Int32] = [], processes: [ProcessEntry]) -> [TerminalSession] {
        var children: [Int32: [ProcessEntry]] = [:]
        for p in processes { children[p.ppid, default: []].append(p) }

        var descendants: [ProcessEntry] = []
        var queue = ([appPid] + hostRoots).flatMap { children[$0] ?? [] }
        var seen: Set<Int32> = Set([appPid] + hostRoots)
        while let p = queue.popLast() {
            guard seen.insert(p.pid).inserted else { continue }
            descendants.append(p)
            queue.append(contentsOf: children[p.pid] ?? [])
        }

        let byTTY = Dictionary(grouping: descendants.filter { $0.tty != nil }, by: { $0.tty ?? 0 })
        return byTTY.compactMap { tty, procs -> TerminalSession? in
            let foregroundGroup = procs.filter { $0.tpgid > 0 && $0.pgid == $0.tpgid }
            // The group leader is the job the user started (e.g. `claude`); its children are its tools.
            guard let leader = foregroundGroup.first(where: { $0.pid == $0.pgid })
                ?? foregroundGroup.min(by: { $0.pid < $1.pid })
                ?? procs.min(by: { $0.pid < $1.pid }) else { return nil }
            let ordered = [leader] + foregroundGroup.filter { $0.pid != leader.pid }
            let target = ordered.lazy.compactMap { TargetCatalog.process(name: $0.name, arguments: $0.arguments) }.first
            return TerminalSession(tty: tty, foreground: leader, target: target)
        }
        .sorted { $0.tty < $1.tty }
    }

    /// Picks the session the user is in.
    /// - Parameters:
    ///   - lastInput: per tty, when it last received input (the tty device's access time). The tab the user
    ///     typed into last is almost always the focused one.
    ///   - windowTitle: the focused window's title; terminals often show the running command or directory.
    ///   - cwds: per foreground pid, its working directory (used to match the title).
    public static func focused(_ sessions: [TerminalSession], lastInput: [Int32: Double], windowTitle: String?,
                               cwds: [Int32: String] = [:]) -> TerminalSession? {
        guard sessions.count > 1 else { return sessions.first }
        if let title = windowTitle?.lowercased(), !title.isEmpty {
            let matches = sessions.filter { s in
                if let cwd = cwds[s.foreground.pid] {
                    let base = (cwd as NSString).lastPathComponent.lowercased()
                    if base.count > 1, title.contains(base) { return true }
                }
                return false
            }
            if matches.count == 1 { return matches[0] }
            if matches.count > 1 { return mostRecent(matches, lastInput) }
        }
        return mostRecent(sessions, lastInput)
    }

    private static func mostRecent(_ sessions: [TerminalSession], _ lastInput: [Int32: Double]) -> TerminalSession? {
        sessions.max { (lastInput[$0.tty] ?? 0) < (lastInput[$1.tty] ?? 0) }
    }
}
