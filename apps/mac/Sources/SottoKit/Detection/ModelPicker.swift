import Foundation

/// A read-only view of one Accessibility element, so the model-picker search runs on recorded trees in tests and
/// on live `AXUIElement`s in the app. Each property may cost an IPC round trip; the search reads `role` first and
/// `labels` only for controls that could be a picker.
public protocol AXNode: Equatable {
    var role: String? { get }
    /// AXTitle, AXValue (when a string) and AXDescription, without empties.
    var labels: [String] { get }
    var children: [Self] { get }
}

/// A recorded Accessibility tree: the fixture format for `ModelPicker` tests, and what a recording on a real Mac
/// writes. Keys a node lacks decode as absent.
public struct AXSnapshot: AXNode, Codable, Sendable {
    public var role: String?
    public var title: String?
    public var value: String?
    public var description: String?
    /// The element that had keyboard focus when the tree was recorded (the composer).
    public var focused: Bool
    public var children: [AXSnapshot]

    public init(_ role: String?, title: String? = nil, value: String? = nil, description: String? = nil,
                focused: Bool = false, _ children: [AXSnapshot] = []) {
        self.role = role
        self.title = title
        self.value = value
        self.description = description
        self.focused = focused
        self.children = children
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        role = try c.decodeIfPresent(String.self, forKey: .role)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        value = try c.decodeIfPresent(String.self, forKey: .value)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        focused = try c.decodeIfPresent(Bool.self, forKey: .focused) ?? false
        children = try c.decodeIfPresent([AXSnapshot].self, forKey: .children) ?? []
    }

    public var labels: [String] { [title, value, description].compactMap { $0 }.filter { !$0.isEmpty } }

    /// The focused node and then its ancestors up to this root, as the live probe walks `AXParent`; just the root
    /// when nothing in the tree has focus.
    public var focusPath: [AXSnapshot] {
        func walk(_ node: AXSnapshot) -> [AXSnapshot]? {
            if node.focused { return [node] }
            for child in node.children {
                if let path = walk(child) { return path + [node] }
            }
            return nil
        }
        return walk(self) ?? [self]
    }
}

/// Reads the model a chat is set to from its model picker (claude.ai's "Opus 5.5", ChatGPT's "GPT-6.3 Thinking",
/// DeepSeek's "DeepSeek-V4"), so the prompt is written for the model the user runs rather than Sotto's own.
///
/// The picker sits beside the composer in every chat we know, so the search starts at the focused element and
/// widens one ancestor at a time, looking at each ancestor's subtree a few levels down, nearest first. Only
/// buttons and pop-up buttons count, and only labels that read as a model name with a version. Bounded by
/// nodes visited, depth and a deadline: on a miss the target simply carries no model.
public enum ModelPicker {
    public struct Limits: Sendable {
        /// Nodes read in all (each one is an Accessibility round trip on a live tree).
        public var nodes: Int
        /// Levels below each ancestor.
        public var depth: Int
        /// Ancestors of the focused element to widen through.
        public var ancestors: Int

        public init(nodes: Int = 400, depth: Int = 6, ancestors: Int = 14) {
            self.nodes = nodes
            self.depth = depth
            self.ancestors = ancestors
        }

        /// With nothing focused the search starts at the window, where a web view's picker can sit deep.
        public static let fromWindow = Limits(nodes: 400, depth: 24, ancestors: 1)
    }

    /// Controls only: a combo box or text field's value is what the user typed, which is never read.
    static let pickerRoles: Set<String> = ["AXButton", "AXPopUpButton", "AXMenuButton"]

    /// What one read of the composer's controls found: the model picker's label and, on a coding agent's session
    /// page, the repo button's "owner/repo".
    public struct Reading: Sendable, Equatable {
        public var model: String?
        public var repo: String?

        public init(model: String? = nil, repo: String? = nil) {
            self.model = model
            self.repo = repo
        }
    }

    /// - Parameters:
    ///   - path: the focused element first, then its ancestors toward the window; or just the window.
    ///   - expired: true once the time budget is spent (the app gives it about 30 ms).
    public static func find<N: AXNode>(path: [N], limits: Limits = Limits(), expired: () -> Bool = { false }) -> String? {
        read(path: path, limits: limits, repo: false, expired: expired).model
    }

    /// The model picker's label and, with `repo`, the label of a button that reads as "owner/repo" (the repo
    /// beside claude.ai/code's, Codex's, Devin's or Jules's composer). One search, nearest first, under the
    /// same bounds as `find`: buttons and menu buttons only, `limits.nodes` nodes, the caller's deadline. It
    /// stops once it has everything asked for.
    public static func read<N: AXNode>(path: [N], limits: Limits = Limits(), repo: Bool,
                                       expired: () -> Bool = { false }) -> Reading {
        var reading = Reading()
        var budget = limits.nodes
        var inner: N?
        for ancestor in path.prefix(limits.ancestors) {
            search(ancestor, skipping: inner, depth: limits.depth, budget: &budget, repo: repo, into: &reading,
                   expired: expired)
            if complete(reading, repo: repo) || budget <= 0 || expired() { return reading }
            inner = ancestor
        }
        return reading
    }

    private static func complete(_ reading: Reading, repo: Bool) -> Bool {
        reading.model != nil && (!repo || reading.repo != nil)
    }

    /// Breadth-first under `root`, leaving out the subtree already searched from the level below.
    private static func search<N: AXNode>(_ root: N, skipping inner: N?, depth: Int, budget: inout Int, repo: Bool,
                                          into reading: inout Reading, expired: () -> Bool) {
        var level: [N] = [root]
        for d in 0...depth {
            var next: [N] = []
            for node in level {
                guard budget > 0, !expired() else { return }
                budget -= 1
                note(node, repo: repo, into: &reading)
                if complete(reading, repo: repo) { return }
                guard d < depth else { continue }
                for child in node.children where child != inner { next.append(child) }
            }
            if next.isEmpty { return }
            level = next
        }
    }

    /// A control's labels, read for what the search still lacks: its own title, value or description, else (web
    /// buttons name themselves by their content) the text of its first few children. The first label found of
    /// each kind stands.
    private static func note<N: AXNode>(_ node: N, repo: Bool, into reading: inout Reading) {
        guard let role = node.role, pickerRoles.contains(role) else { return }
        let wantsModel = reading.model == nil
        let wantsRepo = repo && reading.repo == nil
        guard wantsModel || wantsRepo else { return }
        let own = node.labels
        var model = wantsModel ? own.lazy.compactMap(ModelLabel.recognize).first : nil
        var shown = wantsRepo ? own.lazy.compactMap(RepoLabel.recognize).first : nil
        if (wantsModel && model == nil) || (wantsRepo && shown == nil) {
            let inside = node.children.prefix(4).flatMap(\.labels).joined(separator: " ")
            if wantsModel && model == nil { model = ModelLabel.recognize(inside) }
            if wantsRepo && shown == nil { shown = RepoLabel.recognize(inside) }
        }
        if let model { reading.model = model }
        if let shown { reading.repo = shown }
    }
}

/// Picks "owner/repo" out of a repo button's label: "acme/shop", "acme/shop ▾", "Repository: acme/shop",
/// "acme/shop.git". GitHub's shapes: an owner of up to 39 letters, digits and hyphens, a name of up to 100
/// letters, digits, hyphens, underscores and dots, each with a letter in it (so "1/2" and dates don't count).
/// A model id with a vendor's slash ("anthropic/claude-opus-5", "qwen/qwen3-coder") is a model, not a repo.
public enum RepoLabel {
    static let lead: Set<String> = ["repo", "repository"]
    static let modelVendors: Set<String> = ["anthropic", "openai", "google", "meta-llama", "deepseek-ai", "deepseek",
                                            "qwen", "x-ai", "xai", "mistralai", "moonshotai", "z-ai", "openrouter"]
    static let edges = CharacterSet(charactersIn: ".,;:()[]{}\"'`")

    public static func recognize(_ text: String) -> String? {
        guard text.count <= 120 else { return nil }
        var words = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        if let first = words.first, lead.contains(first.lowercased().trimmingCharacters(in: edges)) {
            words.removeFirst()
        }
        guard let word = words.first else { return nil }
        var token = word.trimmingCharacters(in: edges)
        if token.lowercased().hasSuffix(".git") { token.removeLast(4) }
        let parts = token.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, let owner = parts.first, let name = parts.last else { return nil }
        guard (1...39).contains(owner.count), owner.first.map(isAlphanumeric) == true,
              owner.allSatisfy({ isAlphanumeric($0) || $0 == "-" }), owner.contains(where: \.isLetter) else { return nil }
        guard (1...100).contains(name.count), name.allSatisfy({ isAlphanumeric($0) || "-_.".contains($0) }),
              name.contains(where: \.isLetter) else { return nil }
        if modelVendors.contains(owner.lowercased()), ModelLabel.recognize(name) != nil { return nil }
        return "\(owner)/\(name)"
    }

    private static func isAlphanumeric(_ c: Character) -> Bool { c.isASCII && (c.isLetter || c.isNumber) }
}

/// Picks a model name out of a control's label: "Opus 5.5", "Model: GPT-6.3 Thinking ▾", "Qwen3-Max",
/// "Switch model, current: DeepSeek-V4". The engine maps the label to a catalog model (catalog/models.json
/// patterns over the normalised name), so this only has to find it, not know every model.
public enum ModelLabel {
    /// Words that start a model name. A word matches when it begins with one and the next character is not a
    /// letter ("Grok 5", "GPT-6.3", "Qwen3", but not "Grokking" or "Opuscule").
    static let families = ["claude", "opus", "sonnet", "haiku", "fable", "mythos", "chatgpt", "gpt", "gemini", "grok",
                           "deepseek", "qwen", "qwq", "kimi", "glm", "minimax", "mistral", "devstral", "codestral",
                           "magistral", "llama", "swe", "sonar"]
    /// Words that carry on a model name after its family: tiers and modes.
    static let tiers: Set<String> = ["pro", "max", "plus", "flash", "lite", "thinking", "think", "mini", "nano", "turbo",
                                     "code", "coder", "next", "instant", "fast", "heavy", "expert", "reasoner", "chat",
                                     "preview", "astra", "sol", "luna", "terra", "carbon", "neon", "hydrogen", "high",
                                     "medium", "low", "codex", "build"]
    static let longest = 32

    public static func recognize(_ text: String) -> String? {
        guard text.count <= 80 else { return nil }
        let words = text.split(whereSeparator: { $0.isWhitespace }).map(clean).filter { !$0.isEmpty }
        guard let start = words.firstIndex(where: isFamily) else { return nil }
        var picked = [words[start]]
        for word in words[(start + 1)...].prefix(4) {
            guard continues(word) else { break }
            picked.append(word)
        }
        // "Claude Opus 5.5" reads as "Opus 5.5" beside the agent's own name; the engine maps either.
        if picked.count > 2, picked[0].lowercased() == "claude", isFamily(picked[1]) { picked.removeFirst() }
        let label = picked.joined(separator: " ")
        guard label.contains(where: \.isNumber), label.count <= longest else { return nil }
        return label
    }

    /// Strips a word's surrounding punctuation and disclosure glyphs ("(Opus", "5.5),", "▾"); dots and hyphens
    /// inside stay ("GPT-6.3", "Qwen3-Max").
    private static func clean(_ word: Substring) -> String {
        String(word).trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.symbols))
    }

    private static func isFamily(_ word: String) -> Bool {
        let lower = word.lowercased()
        if lower.count >= 2, lower.first == "o", lower.dropFirst().first?.isNumber == true { return true }
        return families.contains { family in
            guard lower.hasPrefix(family) else { return false }
            guard let next = lower.dropFirst(family.count).first else { return true }
            return !next.isLetter
        }
    }

    private static func continues(_ word: String) -> Bool {
        word.contains(where: \.isNumber) || tiers.contains(word.lowercased()) || isFamily(word)
    }
}

extension Situation {
    /// Whether the target's composer has a model picker worth reading: a web chat, a desktop chat or agent app
    /// (T3 Code, paradev) unless its code or a terminal has focus, or an editor whose own agent's composer has
    /// focus (Grok Build, Devin Desktop). Code, terminals and dictation are left alone: the engine reads CLI
    /// agents' models from their configs.
    public var readsModelPicker: Bool {
        guard case .compile = route else { return false }
        if page != nil { return true }
        switch AppCatalog.kind(bundleId: app.bundleId) {
        case .agentApp: return focus != .codeEditor && focus != .terminal
        case .editor: return focus == .chat
        default: return false
        }
    }

    /// The situation with the picker's model on its target, unless the target already names one.
    public func withModel(_ label: String?) -> Situation {
        guard let label, case .compile(var target) = route, target.model == nil else { return self }
        target.model = label
        var s = self
        s.route = .compile(target)
        return s
    }

    /// Whether the picker read also looks for the repo button: a coding agent's session page (claude.ai/code,
    /// chatgpt.com/codex, Devin, Jules), whose address and title don't name the repo it works in.
    public var readsRepoButton: Bool { readsModelPicker && page?.showsRepo == true }

    /// The situation with what the picker read found: its model on the target (as `withModel`) and its repo on the
    /// page, unless the page already has one. A repo changes the place, so the context is gathered again.
    public func withPicker(_ reading: ModelPicker.Reading) -> Situation {
        var s = withModel(reading.model)
        if let repo = reading.repo, var page = s.page, page.repo == nil {
            page.repo = repo
            s.page = page
        }
        return s
    }

    /// Equal apart from the target's model: a model arriving after key-down needs no new context.
    public func sameExceptModel(_ other: Situation?) -> Bool {
        guard let other else { return false }
        func bare(_ s: Situation) -> Situation {
            guard case .compile(var t) = s.route else { return s }
            t.model = nil
            var copy = s
            copy.route = .compile(t)
            return copy
        }
        return bare(self) == bare(other)
    }
}

extension Target {
    /// The card's agent pill: the harness's name, and the model Sotto wrote for ("claude.ai · Opus 5.5"). The model
    /// is the chat picker's label when there was one, else the one the engine read from the agent's own files
    /// (`pack.model`), if it was read for this harness.
    public func pillName(packModel: ModelPick? = nil) -> String {
        let base = harness == nil && agent == .geminiCLI ? "Gemini" : displayName
        if let model, !model.isEmpty { return "\(base) · \(model)" }
        // A catalog default ("source": "default") is a guess, not what the user runs: not shown.
        if let packModel, packModel.harness == harnessId, packModel.source != "default", let name = ModelLabel.display(packModel.id) {
            return "\(base) · \(name)"
        }
        return base
    }

    public var pillName: String { pillName() }
}

extension Target {
    /// The provider to show for a multi-model harness (T3 Code, paradev, Grok Build, Devin Desktop): the
    /// detected model's, when the catalog gives the harness none. Nil when the harness has its own provider
    /// (its tile already says it) or no model was detected.
    public func modelProvider(packModel: ModelPick? = nil) -> String? {
        if let own = TargetCatalog.entry(id: harnessId)?.provider, own != "unknown" { return nil }
        if let model, !model.isEmpty { return ModelLabel.provider(model) }
        guard let packModel, packModel.harness == harnessId, packModel.source != "default" else { return nil }
        return ModelLabel.provider(packModel.id)
    }
}

extension ModelLabel {
    /// The provider (catalog/providers.json id) a model name or id belongs to, from its family word: "Opus 5.5"
    /// → "anthropic", "gpt-6.2-sol" → "openai", "DeepSeek-V4" → "deepseek". Nil for names no family claims.
    public static func provider(_ model: String) -> String? {
        let words = model.lowercased().split(whereSeparator: { $0.isWhitespace || $0 == "/" }).map(String.init)
        for word in words {
            let lower = word.trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.symbols))
            if lower.count >= 2, lower.first == "o", lower.dropFirst().first?.isNumber == true { return "openai" }
            for (family, provider) in providers where lower.hasPrefix(family) {
                guard let next = lower.dropFirst(family.count).first else { return provider }
                if !next.isLetter { return provider }
            }
        }
        return nil
    }

    static let providers: [(String, String)] = [
        ("claude", "anthropic"), ("opus", "anthropic"), ("sonnet", "anthropic"), ("haiku", "anthropic"),
        ("fable", "anthropic"), ("mythos", "anthropic"), ("chatgpt", "openai"), ("gpt", "openai"), ("codex", "openai"),
        ("gemini", "google"), ("gemma", "google"), ("grok", "xai"), ("deepseek", "deepseek"), ("qwen", "qwen"),
        ("qwq", "qwen"), ("kimi", "moonshot"), ("glm", "zai"), ("minimax", "minimax"), ("mistral", "mistral"),
        ("devstral", "mistral"), ("codestral", "mistral"), ("magistral", "mistral"), ("swe", "cognition"),
        ("llama", "meta"), ("sonar", "perplexity"),
    ]

    static let brands = ["gpt": "GPT", "glm": "GLM", "swe": "SWE", "deepseek": "DeepSeek", "minimax": "MiniMax",
                         "chatgpt": "ChatGPT", "qwq": "QwQ"]

    /// A model id as an agent writes it, read as a name: "claude-opus-5-5" → "Opus 5.5", "gpt-6.2-sol" →
    /// "GPT-6.2 Sol", "anthropic/claude-sonnet-5-5[1m]" → "Sonnet 5.5", "kimi-k2.7-code" → "Kimi K2.7 Code".
    /// Nil for placeholders ("default", "auto") that name no model.
    public static func display(_ id: String) -> String? {
        var bare = id.split(separator: "/").last.map(String.init) ?? id
        if let bracket = bare.firstIndex(of: "[") { bare = String(bare[..<bracket]) }
        var parts = bare.split(separator: "-").map(String.init).filter { !$0.isEmpty }
        guard !parts.isEmpty, !["default", "auto"].contains(parts[0].lowercased()) else { return nil }
        // Consecutive numbers are one version: "5", "5" → "5.5".
        var merged: [String] = []
        for part in parts {
            if let last = merged.last, Int(part) != nil, last.allSatisfy({ $0.isNumber || $0 == "." }) {
                merged[merged.count - 1] = last + "." + part
            } else {
                merged.append(part)
            }
        }
        parts = merged
        if parts.count > 1, parts[0].lowercased() == "claude" { parts.removeFirst() }
        var words: [String] = []
        for part in parts {
            let lower = part.lowercased()
            let word = brands[lower] ?? (part.first.map { $0.uppercased() + part.dropFirst() } ?? part)
            // "GPT" and "GLM" carry their version with a hyphen.
            if let last = words.last, ["GPT", "GLM", "SWE"].contains(last), part.first?.isNumber == true {
                words[words.count - 1] = last + "-" + part
            } else {
                words.append(word)
            }
        }
        let name = words.joined(separator: " ")
        return name.count <= longest ? name : nil
    }
}
