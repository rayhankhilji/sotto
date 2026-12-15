import type { ContextPack } from "@sotto/contracts";
import type { Lexicon, LexiconEntry } from "./lexicon.ts";
import { containsSequence, contentStems, stem, stems, tokens } from "./text.ts";

/** A lexicon entry the utterance plausibly reaches for, with the words that matched. */
export interface Candidate {
  entry: LexiconEntry;
  score: number;
  /** The alias or term that matched, as written in the lexicon. */
  matched: string;
  /** Where it matched: the utterance itself, or surrounding context (selection, the agent's last turn). */
  via: "utterance" | "context";
}

interface Phrase {
  text: string;
  stems: string[];
  content: string[];
}

interface IndexedEntry {
  entry: LexiconEntry;
  phrases: Phrase[];
  stack: string[];
  /** Every content stem across term and aliases, for the bag-of-words fallback. */
  words: Set<string>;
}

interface Index {
  entries: IndexedEntry[];
  /** 0..1 per stem: 1 for a word only one entry uses, near 0 for one every entry uses. */
  rarity: Map<string, number>;
}

/** "three.js", "threejs" and "Three" meet; "@react-three/fiber" and "react-three-fiber" meet. */
export function stackKey(name: string): string {
  return name
    .toLowerCase()
    .replace(/^@/, "")
    .replace(/\.?js$/, "")
    .replace(/[^a-z0-9]/g, "");
}

const indexCache = new WeakMap<readonly Lexicon[], Index>();

function index(lexicons: readonly Lexicon[]): Index {
  const cached = indexCache.get(lexicons);
  if (cached) return cached;
  const out: IndexedEntry[] = [];
  for (const lex of lexicons) {
    for (const entry of lex.entries) {
      const seen = new Set<string>();
      const phrases: Phrase[] = [];
      for (const text of [entry.term, ...entry.aliases]) {
        const key = text.toLowerCase();
        if (seen.has(key)) continue;
        seen.add(key);
        phrases.push({ text, stems: stems(text), content: contentStems(text) });
      }
      const words = new Set(phrases.flatMap((p) => p.content));
      out.push({ entry, phrases, stack: entry.stackHints.map(stackKey), words });
    }
  }
  const df = new Map<string, number>();
  for (const e of out) for (const w of e.words) df.set(w, (df.get(w) ?? 0) + 1);
  const n = Math.max(out.length, 2);
  const rarity = new Map<string, number>();
  for (const [w, count] of df) rarity.set(w, Math.max(Math.log(n / count), 0.01) / Math.log(n));
  const built: Index = { entries: out, rarity };
  indexCache.set(lexicons, built);
  return built;
}

/**
 * Bag-of-words fallback for phrasings no alias anticipated ("a spaghetti mess of lines"):
 * sums the rarity of the entry's words the user said. Distinctive words count, common ones barely do.
 * Needs more than one strong word, so a single coincidence can't make a candidate.
 */
function bagScore(
  said: ReadonlySet<string>,
  item: IndexedEntry,
  rarity: ReadonlyMap<string, number>,
): number {
  let total = 0;
  let hits = 0;
  for (const w of item.words) {
    if (!said.has(w)) continue;
    total += rarity.get(w) ?? 0;
    hits++;
  }
  return hits >= 2 && total >= BAG_THRESHOLD ? total : 0;
}

const BAG_THRESHOLD = 1.5;

/** All content stems of `phrase` occur within a window no wider than the phrase plus `slack` tokens. */
function looseMatch(hay: readonly string[], phrase: Phrase, slack: number): boolean {
  if (phrase.content.length < 2) return false;
  const width = phrase.stems.length + slack;
  const first = phrase.content[0];
  for (let i = 0; i < hay.length; i++) {
    if (hay[i] !== first) continue;
    const window = new Set(hay.slice(Math.max(0, i - width + 1), i + width));
    if (phrase.content.every((w) => window.has(w))) return true;
  }
  return false;
}

function phraseScore(hay: readonly string[], phrase: Phrase): number {
  if (phrase.stems.length === 0) return 0;
  // A single stopword-like alias would match everything; ignore it.
  if (phrase.content.length === 0) return 0;
  if (containsSequence(hay, phrase.stems)) return 2 + phrase.content.length;
  if (looseMatch(hay, phrase, 3)) return 1 + phrase.content.length * 0.5;
  return 0;
}

export interface RetrieveOptions {
  /** Maximum candidates returned. Default 10. */
  limit?: number;
}

/**
 * Deterministic candidate selection: which lexicon terms the utterance reaches for, weighted by the repo stack.
 * No model, no IO. Terms are only candidates; the intent step decides whether one actually settles a decision.
 */
export function retrieve(
  utterance: string,
  context: ContextPack,
  lexicons: readonly Lexicon[],
  options: RetrieveOptions = {},
): Candidate[] {
  const limit = options.limit ?? 10;
  const said = stems(utterance);
  const saidWords = new Set(contentStems(utterance));
  const { entries, rarity } = index(lexicons);
  const around = contextText(context);
  const aroundStems = around ? stems(around) : [];
  const stack = new Set((context.repo?.stack ?? []).map(stackKey));

  const out: Candidate[] = [];
  for (const item of entries) {
    let best = 0;
    let matched = "";
    let via: Candidate["via"] = "utterance";
    for (const phrase of item.phrases) {
      const s = phraseScore(said, phrase);
      if (s > best) {
        best = s;
        matched = phrase.text;
        via = "utterance";
      }
    }
    if (best === 0) {
      const bag = bagScore(saidWords, item, rarity);
      if (bag > 0) {
        best = bag;
        matched = [...new Set(tokens(utterance).filter((t) => item.words.has(stem(t))))].join(" ");
      }
    }
    if (best === 0 && aroundStems.length > 0) {
      for (const phrase of item.phrases) {
        // Context only counts on an exact phrase hit, at a discount: the user didn't say it.
        if (phrase.content.length > 0 && containsSequence(aroundStems, phrase.stems)) {
          const s = (2 + phrase.content.length) * 0.4;
          if (s > best) {
            best = s;
            matched = phrase.text;
            via = "context";
          }
        }
      }
    }
    if (best === 0) continue;
    if (item.stack.some((h) => stack.has(h))) best = best * 1.3 + 0.5;
    out.push({ entry: item.entry, score: Math.round(best * 100) / 100, matched, via });
  }
  out.sort((a, b) => b.score - a.score || a.entry.id.localeCompare(b.entry.id));
  return out.slice(0, limit);
}

/** Context the user is reacting to: their selection, the agent's most recent turn and the request before it. */
function contextText(context: ContextPack): string {
  const parts: string[] = [];
  if (context.selection) parts.push(context.selection);
  const turns = context.session?.recentTurns ?? [];
  const wanted = new Set<"user" | "assistant">(["user", "assistant"]);
  for (let i = turns.length - 1; i >= 0 && wanted.size > 0; i--) {
    const turn = turns[i];
    if (turn && (turn.role === "user" || turn.role === "assistant") && wanted.has(turn.role)) {
      parts.push(turn.text);
      wanted.delete(turn.role);
    }
  }
  return parts.join("\n").slice(0, 4000);
}
