import type { CompileResult } from "@sotto/contracts";
import type { Lexicon } from "../src/lexicon.ts";
import { inferMode } from "../src/mode.ts";
import { retrieve } from "../src/retrieve.ts";
import { contentStems, coverage, fold } from "../src/text.ts";
import type { Fixture } from "./fixtures.ts";

export interface Check {
  name: string;
  pass: boolean;
  detail?: string;
}

/** What research says never belongs in a builder's prompt (prompt-patterns.md §5). */
const HYGIENE: [string, RegExp][] = [
  ["persona", /\byou are an? (expert|world-class|senior|seasoned|professional)\b/i],
  ["chain-of-thought incantation", /\bthink (step by step|hard|carefully)\b/i],
  ["shouted emphasis", /\b(IMPORTANT|CRITICAL|MUST|NEVER|ALWAYS)\b/],
];

/** The user's words survive: verbatim, or every content word of the phrase woven into the prompt. */
export function lostWords(phrases: readonly string[], prompt: string): string[] {
  const folded = fold(prompt);
  const stems = new Set(contentStems(prompt));
  return phrases.filter((p) => !folded.includes(fold(p)) && coverage(p, stems) < 1);
}

/** Sentences and bullets of a rendered prompt, without tags, headings or the suggestions label. */
function units(prompt: string): string[] {
  const out: string[] = [];
  for (const raw of prompt.split("\n")) {
    const line = raw.trim();
    if (!line || /^<\/?[a-z_]+>$/.test(line) || line.startsWith("#") || line.endsWith(":")) continue;
    if (line.startsWith("- ")) out.push(line.slice(2));
    else out.push(...line.split(/(?<=[.!?])\s+(?=[A-Z"])/));
  }
  return out.map((u) => u.trim()).filter(Boolean);
}

const FRAGMENT = /^(so|which|because|and|but|or|like|plus|since)\b/i;

/** "Realistic." or "So we can kill the dead ones.": pieces of speech pasted as sentences. */
export function fragments(prompt: string): string[] {
  return units(prompt).filter((u) => /[.!?]$/.test(u) && (u.split(/\s+/).length <= 2 || FRAGMENT.test(u)));
}

/** Sentences another sentence already says (most of its content words, at least three of them). */
export function duplicates(prompt: string): string[] {
  const all = units(prompt);
  const out: string[] = [];
  all.forEach((u, i) => {
    if (contentStems(u).length < 3) return;
    const twin = all.find(
      (o, j) => j !== i && o.length >= u.length && coverage(u, new Set(contentStems(o))) >= 0.8,
    );
    if (twin && !out.includes(twin)) out.push(u);
  });
  return out;
}

/** Checks that hold for any model: mode, retrieval, kind, the user's words, fidelity, hygiene, scope. */
export function scoreResult(fx: Fixture, result: CompileResult, lexicons: readonly Lexicon[]): Check[] {
  const checks: Check[] = [];
  const mode = fx.request.mode ?? inferMode(fx.request);
  checks.push({ name: "mode", pass: mode === fx.expect.mode, detail: mode });

  const offered = new Set(
    retrieve(fx.request.utterance, fx.request.context, lexicons).map((c) => c.entry.id),
  );
  const missing = fx.expect.candidates.filter((id) => !offered.has(id));
  checks.push({ name: "retrieval", pass: missing.length === 0, detail: missing.join(", ") });

  checks.push({ name: "kind", pass: result.kind === fx.expect.kind, detail: result.kind });
  if (result.kind !== "prompt") return checks;

  const lost = lostWords(fx.expect.keepVerbatim ?? [], result.prompt);
  checks.push({ name: "verbatim", pass: lost.length === 0, detail: lost.map((l) => `"${l}"`).join(", ") });
  checks.push({ name: "specifics", pass: result.fidelity.specificsPreserved });
  checks.push({
    name: "untraced",
    pass: result.fidelity.untracedClaims.length === 0,
    detail: result.fidelity.untracedClaims.join(" | "),
  });
  checks.push({
    name: "grounded",
    pass: result.fidelity.ungroundedTerms.length === 0,
    detail: result.fidelity.ungroundedTerms.join(", "),
  });
  const dirty = HYGIENE.filter(([, re]) => re.test(result.prompt)).map(([n]) => n);
  checks.push({ name: "hygiene", pass: dirty.length === 0, detail: dirty.join(", ") });
  if (mode !== "verbatim") {
    const broken = fragments(result.prompt);
    checks.push({ name: "fragments", pass: broken.length === 0, detail: broken.join(" | ") });
    const twice = duplicates(result.prompt);
    checks.push({ name: "dupes", pass: twice.length === 0, detail: twice.join(" | ") });
    // A term reads as applied to this request, never as the lexicon's generic advice pasted in.
    const pasted = result.terms
      .map((t) => lexicons.flatMap((l) => l.entries).find((e) => e.id === t.entryId)?.implies ?? "")
      .filter((implies) => implies && fold(result.prompt).includes(fold(implies).slice(0, 40)));
    checks.push({ name: "term-prose", pass: pasted.length === 0, detail: pasted.join(" | ") });
  }
  if (fx.expect.terms) {
    const chosen = new Set(result.terms.map((t) => t.entryId));
    const missed = fx.expect.terms.filter((id) => !chosen.has(id));
    checks.push({ name: "terms", pass: missed.length === 0, detail: missed.join(", ") });
  }
  if (fx.expect.paths) {
    const missing = fx.expect.paths.filter((p) => !result.prompt.includes(p));
    checks.push({ name: "paths", pass: missing.length === 0, detail: missing.join(", ") });
  }
  if (fx.expect.scope && mode !== "verbatim") {
    checks.push({
      name: "scope",
      pass: result.intent.scope === fx.expect.scope,
      detail: result.intent.scope,
    });
  }
  return checks;
}
