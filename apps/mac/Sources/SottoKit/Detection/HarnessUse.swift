import Foundation

/// Which harnesses the Agents page and Home show first: the ones the user has prompted (from history, most
/// recent first), then the ones installed on this Mac (catalog order), with the default agent's always there.
public enum HarnessUse {
    /// The harnesses installed here: an app by bundle id, or a CLI by its process name in one of `directories`.
    /// IO comes in as closures so the rule is testable.
    public static func installed(appExists: (String) -> Bool, isExecutable: (String) -> Bool,
                                 directories: [String]) -> [TargetCatalog.Entry] {
        TargetCatalog.entries.filter { entry in
            entry.bundleIds.contains(where: appExists)
                || entry.processes.contains { name in directories.contains { isExecutable("\($0)/\(name)") } }
        }
    }

    /// In use, in order: seen (deduplicated), installed, then the default agent's harness if neither has it.
    /// With nothing seen or installed, the contract's four named agents, so the page is never empty.
    public static func inUse(seen: [String], installed: [TargetCatalog.Entry], defaultAgent: AgentKind) -> [TargetCatalog.Entry] {
        var ids: [String] = []
        for id in seen + installed.map(\.id) where !ids.contains(id) && TargetCatalog.entry(id: id) != nil { ids.append(id) }
        if ids.isEmpty { ids = CardKeys.targets.map(\.rawValue) }
        if !ids.contains(defaultAgent.rawValue), TargetCatalog.entry(id: defaultAgent.rawValue) != nil { ids.append(defaultAgent.rawValue) }
        return ids.compactMap(TargetCatalog.entry(id:))
    }

    /// The harness ids history prompted for, most recent first.
    public static func seen(_ history: [HistoryEntry]) -> [String] {
        history.sorted { $0.date > $1.date }.compactMap { $0.target?.harnessId }
    }

    /// The rest of the catalog by group, filtered by `query` (name, id or provider), each group in
    /// name order. "other" is the fallback profile, not something to pick, so it's left out.
    public static func catalog(excluding shown: [TargetCatalog.Entry], query: String) -> [(group: TargetCatalog.Entry.Group, entries: [TargetCatalog.Entry])] {
        let hidden = Set(shown.map(\.id) + ["other"])
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        let rest = TargetCatalog.entries.filter { entry in
            guard !hidden.contains(entry.id) else { return false }
            let haystack = [entry.name, entry.id, entry.provider ?? ""].joined(separator: " ").lowercased()
            return words.allSatisfy { haystack.contains($0) }
        }
        return TargetCatalog.Entry.Group.allCases.compactMap { group in
            let entries = rest.filter { $0.group == group }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            return entries.isEmpty ? nil : (group, entries)
        }
    }

    /// The row's one line under the name: "Coding agent · Qwen", "Chat", "App builder".
    public static func detail(_ entry: TargetCatalog.Entry) -> String {
        let style = switch entry.style {
        case .agent: "Coding agent"
        case .chat: "Chat"
        case .builder: "App builder"
        case .orchestrator: "Runs other agents"
        }
        switch entry.provider {
        case nil, "unknown": return style
        case "local": return "\(style) · Local models"
        case let provider?: return "\(style) · \(providerName(provider))"
        }
    }

    /// A provider id (catalog/providers.json) as people say it.
    public static func providerName(_ id: String) -> String {
        switch id {
        case "anthropic": "Anthropic"
        case "openai": "OpenAI"
        case "google": "Google"
        case "xai": "xAI"
        case "spacex": "SpaceX"
        case "deepseek": "DeepSeek"
        case "qwen": "Qwen"
        case "moonshot": "Moonshot"
        case "zai": "Z.ai"
        case "minimax": "MiniMax"
        case "mistral": "Mistral"
        case "cognition": "Cognition"
        case "meta": "Meta"
        case "perplexity": "Perplexity"
        default: id.prefix(1).uppercased() + id.dropFirst()
        }
    }
}
