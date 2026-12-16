@preconcurrency import CoreML
import Foundation

/// Decode-time shallow-fusion hotword biasing for the Nemotron streaming
/// RNN-T greedy decode loop.
///
/// The sliding-window (Parakeet TDT) path boosts custom vocabulary by
/// rescoring decoded text against CTC log-probabilities
/// (`SlidingWindow/CustomVocabulary/`). The Nemotron multilingual export
/// ships no CTC head, so this biases inside the greedy decode instead: at
/// every emission step the tokens that would *extend a partially matched
/// vocabulary term* receive a flat log-prob bonus, and the boosted best is
/// emitted when it beats the unbiased argmax. Adding a constant before the
/// argmax is equivalent to boosting the token's log-softmax probability by
/// the same amount (the normalizer is shared), so the bonus lives on the
/// same "context-biasing weight" scale as the CTC path's — see
/// `defaultBoost`.
///
/// Matching is on *piece text*, not on one fixed token segmentation:
/// whichever segmentation of the term the decoder is drifting toward stays
/// boostable, because every vocab piece that continues the term from a
/// viable match offset is a candidate. Three details carry the
/// multilingual weight:
///
/// - Comparison runs in NFC **Unicode-scalar space**, because SentencePiece
///   pieces split grapheme clusters (a Devanagari conjunct arrives as
///   `स्` + `ते`, an Arabic diacritic as a lone mark) and a cluster-level
///   tail could never re-join them.
/// - **Every viable match offset** is tracked, not just the longest —
///   a term that repeats its leading word ("ab ab c" hearing "ab ab ab c")
///   stays boostable through the shorter overlap.
/// - Space-delimited scripts anchor at word starts (the term's piece form
///   leads with `▁`, and `▁` appears only at word boundaries), which is
///   what keeps "ran" from matching into "CRAN" — the over-fire mode
///   issue #702 documents; the `minTermLength` guard applies here too.
///   CJK terms are indexed *unanchored* instead (the shipped vocab marks
///   almost no CJK piece with `▁`) and accept 2-cluster terms (a
///   two-character CJK word is a full word, not a short keyword).
///
/// Scaling: the fresh-start candidate set (offset 0 for every term) does
/// not depend on decode state, so it is computed once at init. Per step,
/// only terms whose prefix matches a suffix of the emitted tail need work;
/// those are found through a trie over term piece-forms, so the per-step
/// cost is bounded by the tail length and the number of *live* partial
/// matches — not by the vocabulary size.
///
/// Greedy-decoding caveat: this biases a greedy argmax, so once a boosted
/// token wins it is committed — there is no beam to recover an over-fire.
/// Chunk boundaries are NOT a barrier, unlike the sliding-window CTC path:
/// the decoder state and this match tail both persist across chunks (only
/// `reset()`/`finish()` clear them), so a term whose audio spans a
/// boundary keeps its bias. Verified by a boundary-phase sweep — leading
/// silence stepped through a full chunk period leaves term recovery intact
/// at every phase.
final class NemotronVocabularyBias {

    /// One boostable token continuation at the current match state.
    struct Candidate {
        let tokenId: Int
        let boost: Float
    }

    private struct Entry {
        /// NFC scalars of the term's piece form: `"▁steve▁jobs"`, or the
        /// bare characters for an unanchored (CJK-initial) term.
        let pieceForm: [Unicode.Scalar]
        let boost: Float
        /// Exact-spelling single-letter start pieces ("Giano" is spelled
        /// `▁G` + `ian` + `o`), kept boostable when the term has no
        /// multi-letter start piece in its own spelling and the caller
        /// opted in. Empty otherwise.
        let singleLetterStartIds: [Int]
    }

    /// Trie over entry piece-forms. Each node at depth `d` records every
    /// entry whose form starts with the node's path, so one walk of a tail
    /// suffix yields all entries continuable from offset `d`.
    private final class TrieNode {
        var children: [UInt32: TrieNode] = [:]
        var entryIndices: [Int] = []
    }

    /// Terms shorter than this (letters, not counting whitespace) are
    /// skipped — the CTC rescorer's own guard against short-keyword
    /// over-firing. CJK surfaces accept two clusters (see `isUsable`).
    static let minTermLength = 3

    /// Per-token log-prob bonus for terms without their own weight.
    /// Measured on the issue #841 rig (8 rare-term clips + 4 phonetic
    /// neighbours + 2 neutrals): 3.0 recalled 2/8, 4.5 recalled 5/8, 6.0
    /// fell back to 4/8 with over-boost artifacts ("build today" splitting
    /// into "build to day"); every weight left neighbours and neutrals
    /// untouched. 4.5 is also the cbw the tuned CTC rescorer settled on
    /// (`ContextBiasingConstants.rescorerConfig`).
    static let defaultBoost: Float = 4.5

    /// Ceiling for per-term `weight` overrides. `CustomVocabularyTerm.weight`
    /// predates this engine and is set to 10.0 by the simple text-list
    /// loader — a CTC-rescoring scale, not a per-token logit bonus. Applied
    /// raw it would over-bias badly (degradation is measurable from 6.0),
    /// so weights above this fall back to `defaultBoost` (see
    /// `effectiveBoost`).
    static let maxBoost: Float = 6.0

    private let entries: [Entry]
    private let trieRoot: TrieNode
    /// Offset-0 candidates for every term — decode-state independent, so
    /// computed once. `candidates()` starts from a copy of this map.
    private let freshStartCandidates: [Int: Float]
    /// Lowercased NFC piece text → every token id whose piece folds to it
    /// (`"▁the"` → ids of `"▁The"`, `"▁the"`, …).
    private let idsByPiece: [String: [Int]]
    /// Lowercased NFC piece per id, for tracking emissions. Special pieces
    /// (`<unk>`, lang tags) are absent — they never advance a match.
    private let pieceById: [Int: String]
    /// Lowercased NFC scalars of the most recent emissions, long enough to
    /// hold any term's partial match.
    private var tail: [Unicode.Scalar] = []
    private let tailCap: Int
    private var cached: [Candidate]?
    private var cachedBoosts: [Int: Float]?
    /// Every entry's `singleLetterStartIds`: frequent pieces (` I` of "IBM") that
    /// `pick` only lets replace another single letter.
    let singleLetterStartIdSet: Set<Int>
    /// Every single-letter word-start piece of the vocabulary (` T`, ` g`), when
    /// `singleLetterStarts` is on: the only labels a single-letter start may replace.
    let singleLetterPieceIds: Set<Int>

    /// Builds the biasing state, or `nil` when no usable term remains.
    ///
    /// - Parameters:
    ///   - terms: vocabulary; `weight` is a per-term flat log-prob bonus
    ///     override (clamped to `maxBoost`), `aliases` are additional
    ///     surface forms boosted (and emitted) as themselves.
    ///   - pieces: the model's id → piece table (`▁` markers intact, case
    ///     preserved).
    ///   - defaultBoost: bonus for terms without a `weight`.
    ///   - singleLetterStarts: let a term open with its exact-spelling
    ///     single-letter piece when no multi-letter piece starts it.
    init?(
        terms: [CustomVocabularyTerm],
        pieces: [Int: String],
        defaultBoost: Float = NemotronVocabularyBias.defaultBoost,
        singleLetterStarts: Bool = false
    ) {
        var exactIds: [String: [Int]] = [:]
        if singleLetterStarts {
            for (id, piece) in pieces { exactIds[piece.precomposedStringWithCanonicalMapping, default: []].append(id) }
        }
        var entries: [Entry] = []
        var maxLen = 0
        for term in terms {
            let boost = Self.effectiveBoost(of: term, defaultBoost: defaultBoost)
            for surface in Self.usableSurfaces(of: term, defaultBoost: defaultBoost) {
                let form = Self.pieceForm(surface)
                let single = singleLetterStarts ? Self.singleLetterStartIds(surface, exactIds: exactIds) : []
                entries.append(Entry(pieceForm: form, boost: boost, singleLetterStartIds: single))
                maxLen = max(maxLen, form.count)
            }
        }
        guard !entries.isEmpty else { return nil }
        self.entries = entries
        self.tailCap = maxLen
        self.singleLetterStartIdSet = Set(entries.flatMap(\.singleLetterStartIds))
        self.singleLetterPieceIds =
            singleLetterStarts
            ? Set(
                pieces.compactMap { id, piece in
                    let scalars = Array(piece.unicodeScalars)
                    return scalars.count == 2 && scalars[0] == Self.marker
                        && scalars[1].properties.isAlphabetic ? id : nil
                }) : []

        var idsByPiece: [String: [Int]] = [:]
        var pieceById: [Int: String] = [:]
        for (id, piece) in pieces {
            // Special tokens (`<unk>`, `<en-US>`, …) are not text the
            // decoder spells words with; letting one into the index would
            // boost it, and letting one into the tail would corrupt the
            // match position.
            if piece.hasPrefix("<") && piece.hasSuffix(">") { continue }
            let folded = piece.lowercased().precomposedStringWithCanonicalMapping
            idsByPiece[folded, default: []].append(id)
            pieceById[id] = folded
        }
        self.idsByPiece = idsByPiece
        self.pieceById = pieceById

        let root = TrieNode()
        for (index, entry) in entries.enumerated() {
            var node = root
            for scalar in entry.pieceForm {
                let next =
                    node.children[scalar.value]
                    ?? {
                        let created = TrieNode()
                        node.children[scalar.value] = created
                        return created
                    }()
                next.entryIndices.append(index)
                node = next
            }
        }
        self.trieRoot = root

        var fresh: [Int: Float] = [:]
        for entry in entries {
            Self.accumulate(from: entry, offset: 0, idsByPiece: idsByPiece, into: &fresh)
        }
        self.freshStartCandidates = fresh
    }

    /// Whether a term would survive this engine's hygiene — the one copy of
    /// the rule callers use to keep their "applied" accounting honest.
    static func isUsable(_ term: CustomVocabularyTerm) -> Bool {
        !usableSurfaces(of: term, defaultBoost: defaultBoost).isEmpty
    }

    /// The per-token bonus a term will actually receive: its `weight` when
    /// set and within `(0, maxBoost]`, the default otherwise. A weight above
    /// `maxBoost` was tuned for the CTC rescoring scale (the simple text-list
    /// loader assigns 10.0 to every term), not for this engine — treating it
    /// as "untuned" and using the measured default beats pinning those terms
    /// to the aggressive ceiling.
    static func effectiveBoost(of term: CustomVocabularyTerm, defaultBoost: Float = defaultBoost) -> Float {
        guard let weight = term.weight, weight <= maxBoost else { return defaultBoost }
        return weight
    }

    /// The surfaces of `term` (text + aliases) that pass the length and
    /// weight guards.
    private static func usableSurfaces(
        of term: CustomVocabularyTerm, defaultBoost: Float
    ) -> [String] {
        guard effectiveBoost(of: term, defaultBoost: defaultBoost) > 0 else { return [] }
        return ([term.text] + (term.aliases ?? [])).filter { surface in
            let letters = surface.filter { !$0.isWhitespace }
            let minimum = surface.unicodeScalars.contains(where: isCJK) ? 2 : minTermLength
            return letters.count >= minimum
        }
    }

    /// The SentencePiece word-boundary marker.
    private static let marker: Unicode.Scalar = "\u{2581}"

    /// Han, kana and Hangul — scripts the vocab writes with unmarked
    /// pieces, where `▁`-anchoring would make every term inert.
    private static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3040...0x30FF,  // hiragana + katakana
            0x3400...0x4DBF, 0x4E00...0x9FFF,  // Han
            0xAC00...0xD7AF, 0xF900...0xFAFF:  // Hangul syllables, compat Han
            return true
        default:
            return false
        }
    }

    /// `"Steve Jobs"` → the NFC scalars of `"▁steve▁jobs"`; a CJK-initial
    /// term stays unanchored (no markers at all), because the vocab spells
    /// CJK with unmarked pieces.
    private static func pieceForm(_ text: String, folding: Bool = true) -> [Unicode.Scalar] {
        let folded = (folding ? text.lowercased() : text).precomposedStringWithCanonicalMapping
        let anchored = !(folded.unicodeScalars.first.map(isCJK) ?? false)
        var form: [Unicode.Scalar] = []
        var atBoundary = true
        for ch in folded {
            if ch.isWhitespace {
                atBoundary = true
                continue
            }
            if atBoundary {
                if anchored { form.append(marker) }
                atBoundary = false
            }
            form.append(contentsOf: ch.unicodeScalars)
        }
        return form
    }

    /// Record an emitted token so the match state follows the decode.
    /// Call for every committed non-blank emission, in order.
    func observe(_ tokenId: Int) {
        guard let piece = pieceById[tokenId] else { return }
        tail.append(contentsOf: piece.unicodeScalars)
        if tail.count > tailCap {
            tail.removeFirst(tail.count - tailCap)
        }
        cached = nil
        cachedBoosts = nil
    }

    /// Forget the match state (stream reset / finish). The vocabulary
    /// itself survives, like the selected language does.
    func resetMatchState() {
        tail.removeAll(keepingCapacity: true)
        cached = nil
        cachedBoosts = nil
    }

    /// Whether two pieces spell the same text up to case (` g` and ` G`).
    func sameLetter(_ a: Int, _ b: Int) -> Bool {
        guard let x = pieceById[a], let y = pieceById[b] else { return false }
        return x == y
    }

    /// `candidates()` as token id → boost, cached like it.
    func candidateBoosts() -> [Int: Float] {
        if let cachedBoosts { return cachedBoosts }
        let map = Dictionary(uniqueKeysWithValues: candidates().map { ($0.tokenId, $0.boost) })
        cachedBoosts = map
        return map
    }

    /// The boostable continuations at the current match state, one entry
    /// per token id with the strongest boost that reaches it. Cached until
    /// the next `observe`/`resetMatchState`.
    ///
    /// For each term, every viable offset is live: the fresh start (a new
    /// word can begin at any time, precomputed) plus every strict prefix of
    /// the term the emitted tail currently ends with (found by walking each
    /// tail suffix through the piece-form trie). The candidates are every
    /// vocab piece equal to a prefix of the term's remaining text from any
    /// of those offsets.
    func candidates() -> [Candidate] {
        if let cached { return cached }
        var best = freshStartCandidates
        if !tail.isEmpty {
            let maxOffset = min(tail.count, tailCap)
            for start in (tail.count - maxOffset)..<tail.count {
                var node = trieRoot
                var matched = true
                for i in start..<tail.count {
                    guard let next = node.children[tail[i].value] else {
                        matched = false
                        break
                    }
                    node = next
                }
                guard matched else { continue }
                let offset = tail.count - start
                for index in node.entryIndices {
                    Self.accumulate(
                        from: entries[index], offset: offset, idsByPiece: idsByPiece, into: &best)
                }
            }
        }
        let result = best.map { Candidate(tokenId: $0.key, boost: $0.value) }
        cached = result
        return result
    }

    /// Merge the boostable pieces that continue `entry` from `offset` —
    /// every vocab piece equal to a prefix of `pieceForm[offset...]`.
    private static func accumulate(
        from entry: Entry, offset: Int, idsByPiece: [String: [Int]], into best: inout [Int: Float]
    ) {
        let form = entry.pieceForm
        guard offset < form.count else { return }
        var piece = ""
        var letters = 0
        for scalar in form[offset...] {
            piece.unicodeScalars.append(scalar)
            if scalar != marker { letters += 1 }
            // The bare `▁` piece is a prefix of every word and narrows
            // nothing; a standing boost on it would sprinkle stray
            // word-boundary tokens through unrelated speech.
            guard piece != String(marker), let ids = idsByPiece[piece] else {
                continue
            }
            // Entry evidence: opening a fresh word needs at least two
            // letters. Single-letter word-initial pieces ("▁a", "▁n") are
            // among the vocab's most common tokens, and a standing boost on
            // one inserts stray word starts through unrelated speech —
            // every step of every utterance is a fresh-start opportunity.
            // A continuation (offset > 0) may still narrow an open match
            // one letter at a time, and an unanchored CJK term's single
            // characters stay (each is a selective full syllable). A term
            // that can only open with one letter keeps that exact piece.
            if offset == 0, form.first == marker, letters < 2 {
                for id in entry.singleLetterStartIds where entry.boost > best[id, default: -.infinity] {
                    best[id] = entry.boost
                }
                continue
            }
            for id in ids where entry.boost > best[id, default: -.infinity] {
                best[id] = entry.boost
            }
        }
    }

    /// The exact-spelling single-letter start pieces of `surface`, or none when a multi-letter
    /// piece in the same spelling starts it (or the term is unanchored).
    private static func singleLetterStartIds(_ surface: String, exactIds: [String: [Int]]) -> [Int] {
        let form = pieceForm(surface, folding: false)
        guard form.first == marker, form.count > 1 else { return [] }
        var piece = ""
        var letters = 0
        for scalar in form {
            piece.unicodeScalars.append(scalar)
            if scalar != marker { letters += 1 }
            if letters >= 2, exactIds[piece] != nil { return [] }
        }
        return exactIds[String(String.UnicodeScalarView(form[0...1]))] ?? []
    }
}

/// `FLUIDAUDIO_BIAS_LOG=1` traces every boosted flip on stderr — which
/// piece the plain argmax wanted, which the vocabulary promoted, and both
/// logits. Off by default; diagnostic rigs read it to attribute
/// split/insert artifacts to the exact flip that caused them.
let nemotronBiasLogEnabled: Bool = {
    let value = ProcessInfo.processInfo.environment["FLUIDAUDIO_BIAS_LOG"] ?? ""
    return !(value.isEmpty || value == "0" || value.lowercased() == "false")
}()
