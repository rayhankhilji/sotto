import Foundation

/// The overlay's project chip (context pack v2): "Using pool-hall" when the pack's repo context is a project,
/// "Which project?" with the engine's candidates when it wasn't sure enough to use one. Picking a candidate
/// gathers again with `project` set; the pick is remembered for the same place for the rest of the session.
public struct ProjectChip: Sendable, Equatable {
    public struct Choice: Sendable, Equatable {
        public var name: String
        /// What `context.gather`'s `project` gets.
        public var project: String
    }

    /// Shown in the chip.
    public var title: String
    /// Whether the pack uses a project; false asks the user.
    public var used: Bool
    /// The other projects to pick from, best first.
    public var choices: [Choice]

    /// Nil when the engine named no project (an older engine, or nothing to go on).
    public init?(_ project: ProjectPick?) {
        guard let project else { return nil }
        used = project.used
        title = project.used ? "Using \(project.name)" : "Which project?"
        var choices = project.alternatives.map { Choice(name: $0.name, project: $0.root) }
        // Below the threshold the engine's own best guess is a candidate too.
        if !project.used, let root = project.root ?? project.github, !choices.contains(where: { $0.project == root }) {
            choices.insert(Choice(name: project.name, project: root), at: 0)
        }
        self.choices = choices
    }

    /// Pack v2's notes as one line: "GitHub: still loading · No repo context: no recent project matched".
    public static func note(_ notes: [String]) -> String? {
        let lines = notes.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return lines.isEmpty ? nil : lines.joined(separator: " · ")
    }
}

/// The user's project picks for this run of the app, by place: an agent's session page (claude.ai, ChatGPT,
/// Devin, Jules) by its host and path, which name the session; another browser tab by its host and title; an
/// editor window by its app and title. A terminal has a cwd, which needs no memory. Two claude.ai/code sessions
/// share a title ("Claude Code"), so keying them by title carried one session's project into the other.
public struct ProjectMemory: Sendable, Equatable {
    private var picks: [String: String] = [:]

    public init() {}

    public static func key(_ situation: Situation) -> String? {
        if let page = situation.page {
            if let session = page.sessionKey { return "web|\(session)" }
            let host = page.host ?? ""
            let title = page.title ?? ""
            return host.isEmpty && title.isEmpty ? nil : "web|\(host)|\(title)"
        }
        guard situation.cwd == nil, let title = situation.windowTitle, !title.isEmpty else { return nil }
        return "app|\(situation.app.bundleId ?? "")|\(title)"
    }

    public func pick(for situation: Situation) -> String? {
        Self.key(situation).flatMap { picks[$0] }
    }

    public mutating func remember(_ project: String, for situation: Situation) {
        guard let key = Self.key(situation) else { return }
        picks[key] = project
    }
}
