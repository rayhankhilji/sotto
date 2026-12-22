/**
 * The polymath eval set: rambles across many fields (quick fixes, ordinary tasks and kickoffs with a rich context
 * pack) and typed drafts for prompt.suggest. Pure scoring here; live runs in live.ts, judging in judge.ts.
 */
import { readFileSync } from "node:fs";
import { join } from "node:path";

const DIR = import.meta.dir;

export interface EvalTarget {
  agent: string;
  harness: string;
}

export interface PolymathCase {
  id: string;
  field: string;
  tier: "quick" | "task" | "kickoff";
  mode?: "compile" | "followup";
  utterance: string;
  target: EvalTarget;
  /** A rich pack in fixtures/<name>.json, or a small inline one. */
  fixture?: string;
  context?: Record<string, unknown>;
  /** The speaker's lay phrases a specialist would name. */
  lay: string[];
  /** Terms (or stems) a specialist's prompt would likely use, for the term-coverage metric. */
  terms: string[];
}

export interface PolymathDraft {
  id: string;
  field: string;
  worth: boolean;
  text: string;
  target: EvalTarget;
  fixture?: string;
  context?: Record<string, unknown>;
  terms: string[];
}

export interface RunRecord {
  id: string;
  kind: "ramble" | "draft";
  run: number;
  result?: Record<string, unknown>;
  error?: string;
  firstPreviewMs: number | null;
  totalMs: number;
  previews: number;
}

export interface RunFile {
  model: string;
  bin: string;
  records: RunRecord[];
}

export function loadPolymath(): { cases: PolymathCase[]; drafts: PolymathDraft[] } {
  return JSON.parse(readFileSync(join(DIR, "cases.json"), "utf8"));
}

export function loadFixture(name: string): Record<string, unknown> {
  return JSON.parse(readFileSync(join(DIR, "fixtures", `${name}.json`), "utf8"));
}

/** The ContextPack a case compiles with. */
export function contextFor(c: {
  fixture?: string;
  context?: Record<string, unknown>;
}): Record<string, unknown> {
  if (c.fixture) return loadFixture(c.fixture);
  const ctx = { gatheredAt: "2026-12-18T10:00:00.000Z", ...(c.context ?? {}) } as Record<string, unknown>;
  const repo = ctx.repo as Record<string, unknown> | undefined;
  if (repo) ctx.repo = { root: `/Users/dev/code/${repo.name}`, recentCommits: [], dirty: [], ...repo };
  return ctx;
}

const NUMBER_WORDS: Record<string, string> = {
  two: "2",
  three: "3",
  four: "4",
  five: "5",
  six: "6",
  seven: "7",
  eight: "8",
  nine: "9",
  ten: "10",
  twelve: "12",
  fifteen: "15",
  twenty: "20",
  thirty: "30",
  forty: "40",
  fifty: "50",
  sixty: "60",
  hundred: "100",
  thousand: "1000",
};

/** What the speaker said exactly that a prompt must carry: numbers, files, identifiers, quotes, names they capitalised. */
export function mustKeep(text: string): string[] {
  const out = new Set<string>();
  for (const m of text.matchAll(/(?<![\w.])\d+(?:[.,]\d+)*/g)) out.add(m[0].replace(/,/g, ""));
  for (const w of text.toLowerCase().match(/[a-z]+/g) ?? []) if (NUMBER_WORDS[w]) out.add(w);
  for (const m of text.matchAll(
    /(?:^|\s)((?:[\w.-]+\/)*[\w-]+\.(?:tsx?|jsx?|swift|py|rs|go|css|html|json|md|ya?ml|toml|cpp|h))\b/g,
  ))
    if (m[1]) out.add(m[1]);
  for (const m of text.matchAll(/\b[a-z]+(?:[A-Z][a-z0-9]+)+\b|\b[a-z]+_[a-z0-9_]+\b|\/[a-z][\w/-]*/g))
    out.add(m[0]);
  for (const m of text.matchAll(/["“`]([^"”`]{2,80})["”`]/g)) if (m[1]) out.add(m[1]);
  for (const m of text.matchAll(/(?<=\s|^)[A-Z][a-zA-Z0-9]+(?:\s(?:&|[A-Z][a-zA-Z0-9]+))*/g)) {
    if (!/^(I|I'm|Im|Error|Spotify|PR)$/.test(m[0]) && m.index !== 0) out.add(m[0]);
  }
  return [...out];
}

const squash = (s: string) => s.toLowerCase().replace(/[\s\u00a0]+/g, "");

export function missing(keep: string[], prompt: string): string[] {
  const hay = squash(prompt);
  const digits = new Set(
    [
      ...prompt
        .replace(/[A-Za-z]+/g, (w) => NUMBER_WORDS[w.toLowerCase()] ?? w)
        .matchAll(/(?<![\w.])\d+(?:[.,]\d+)*/g),
    ].map((m) => m[0].replace(/,/g, "")),
  );
  return keep.filter((k) => {
    const n = NUMBER_WORDS[k.toLowerCase()];
    if (n) return !digits.has(n) && !hay.includes(squash(k));
    if (/^\d+(?:\.\d+)?$/.test(k)) return !digits.has(k);
    return !hay.includes(squash(k));
  });
}

/** The prompt without the speaker's quoted words (a kickoff's "What I said"), for counting lay phrases left. */
export function withoutQuote(prompt: string): string {
  return prompt
    .replace(/<what_i_said>[\s\S]*?<\/what_i_said>/g, "")
    .replace(/## What I said[\s\S]*?(?=\n## |$)/g, "")
    .replace(/In my words:[^\n]*(\n- [^\n]*)*/g, "")
    .replace(/"[^"\n]{0,400}"/g, "");
}

export function layLeft(c: { lay: string[] }, prompt: string): number {
  const p = withoutQuote(prompt).toLowerCase();
  return c.lay.filter((l) => p.includes(l.toLowerCase())).length;
}

export function termHits(c: { terms: string[] }, prompt: string): number {
  const p = prompt.toLowerCase();
  return c.terms.filter((t) => p.includes(t.toLowerCase())).length;
}

/** Numbers with a unit the prompt states that neither the speaker nor the context gave. */
export function inventedNumbers(prompt: string, source: string): string[] {
  const known = new Set(
    [...source.matchAll(/(?<![\w.])\d+(?:[.,]\d+)*/g)].map((m) => m[0].replace(/,/g, "")),
  );
  const out: string[] = [];
  const hedge =
    /\b(around|about|roughly|start(?:ing)? (?:at|with|from|around)|e\.g\.|for example|tune|typical|or so|default|such as)\b|~/i;
  for (const sentence of prompt.split(/(?<=[.!?;])\s+|\n/)) {
    if (hedge.test(sentence)) continue;
    for (const m of sentence.matchAll(
      /\b(\d+(?:\.\d+)?)\s?(%|fps|ms|px|s|sec|seconds|hz|khz|db|lufs|mm|kg|x)\b/gi,
    )) {
      if (!known.has(m[1] as string)) out.push(m[0]);
    }
  }
  return out;
}

export function percentile(xs: number[], p: number): number | null {
  if (xs.length === 0) return null;
  const s = [...xs].sort((a, b) => a - b);
  return s[Math.min(s.length - 1, Math.floor((p / 100) * s.length))] as number;
}

export function mean(xs: number[]): number {
  return xs.length ? xs.reduce((a, b) => a + b, 0) / xs.length : 0;
}

export interface Metrics {
  n: number;
  keptRate: number;
  keptItems: number;
  keptTotal: number;
  layLeftMean: number;
  termHitsMean: number;
  upgradesMean: number;
  inventedNumbers: number;
  untracedMean: number;
  words: { quick: number; task: number; kickoff: number };
  firstPreview: { p50: number | null; p95: number | null };
  total: { p50: number | null; p95: number | null };
  byTier: Record<string, { firstP50: number | null; totalP50: number | null; totalP95: number | null }>;
  errors: number;
}

function sourceText(c: PolymathCase): string {
  return `${c.utterance}\n${JSON.stringify(contextFor(c))}`;
}

export function rambleMetrics(file: RunFile, cases: PolymathCase[]): Metrics {
  const byId = new Map(cases.map((c) => [c.id, c]));
  const recs = file.records.filter((r) => r.kind === "ramble");
  const ok = recs.filter((r) => !r.error && r.result && r.result.kind === "prompt");
  let keptItems = 0;
  let keptTotal = 0;
  const words: Record<string, number[]> = { quick: [], task: [], kickoff: [] };
  const lay: number[] = [];
  const hits: number[] = [];
  const ups: number[] = [];
  const untraced: number[] = [];
  let invented = 0;
  for (const r of ok) {
    const c = byId.get(r.id);
    if (!c) continue;
    const prompt = String(r.result?.prompt ?? "");
    const keep = mustKeep(c.utterance);
    keptTotal += keep.length;
    keptItems += keep.length - missing(keep, prompt).length;
    lay.push(layLeft(c, prompt));
    hits.push(termHits(c, prompt));
    const upgrades = (r.result?.upgrades as unknown[] | undefined)?.length ?? 0;
    const terms = (r.result?.terms as unknown[] | undefined)?.length ?? 0;
    ups.push(Math.max(upgrades, terms));
    untraced.push(((r.result?.fidelity as { untracedClaims?: string[] })?.untracedClaims ?? []).length);
    invented += inventedNumbers(prompt, sourceText(c)).length;
    words[c.tier]?.push(prompt.split(/\s+/).filter(Boolean).length);
  }
  const tier = (t: string) => {
    const rs = ok.filter((r) => byId.get(r.id)?.tier === t);
    return {
      firstP50: percentile(
        rs.flatMap((r) => (r.firstPreviewMs === null ? [] : [r.firstPreviewMs])),
        50,
      ),
      totalP50: percentile(
        rs.map((r) => r.totalMs),
        50,
      ),
      totalP95: percentile(
        rs.map((r) => r.totalMs),
        95,
      ),
    };
  };
  const first = ok.flatMap((r) => (r.firstPreviewMs === null ? [] : [r.firstPreviewMs]));
  const totals = ok.map((r) => r.totalMs);
  return {
    n: ok.length,
    keptRate: keptTotal ? keptItems / keptTotal : 1,
    keptItems,
    keptTotal,
    layLeftMean: mean(lay),
    termHitsMean: mean(hits),
    upgradesMean: mean(ups),
    inventedNumbers: invented,
    untracedMean: mean(untraced),
    words: {
      quick: Math.round(mean(words.quick ?? [])),
      task: Math.round(mean(words.task ?? [])),
      kickoff: Math.round(mean(words.kickoff ?? [])),
    },
    firstPreview: { p50: percentile(first, 50), p95: percentile(first, 95) },
    total: { p50: percentile(totals, 50), p95: percentile(totals, 95) },
    byTier: { quick: tier("quick"), task: tier("task"), kickoff: tier("kickoff") },
    errors: recs.length - ok.length,
  };
}

export interface DraftMetrics {
  n: number;
  worthCorrect: number;
  keptRate: number;
  gistOk: number;
  firstP50: number | null;
  totalP50: number | null;
  totalP95: number | null;
  errors: number;
}

export function draftMetrics(file: RunFile, drafts: PolymathDraft[]): DraftMetrics {
  const byId = new Map(drafts.map((d) => [d.id, d]));
  const recs = file.records.filter((r) => r.kind === "draft");
  const ok = recs.filter((r) => !r.error && r.result);
  let correct = 0;
  let kept = 0;
  let total = 0;
  let gist = 0;
  for (const r of ok) {
    const d = byId.get(r.id);
    if (!d) continue;
    const worth = r.result?.worth === true;
    if (worth === d.worth) correct++;
    if (worth) {
      const keep = mustKeep(d.text);
      total += keep.length;
      kept += keep.length - missing(keep, String(r.result?.prompt ?? "")).length;
      const g = String(r.result?.gist ?? "");
      if (g.length > 0 && g.length <= 70) gist++;
    }
  }
  const worthOnes = ok.filter((r) => r.result?.worth === true);
  return {
    n: ok.length,
    worthCorrect: correct,
    keptRate: total ? kept / total : 1,
    gistOk: gist,
    firstP50: percentile(
      worthOnes.flatMap((r) => (r.firstPreviewMs === null ? [] : [r.firstPreviewMs])),
      50,
    ),
    totalP50: percentile(
      worthOnes.map((r) => r.totalMs),
      50,
    ),
    totalP95: percentile(
      worthOnes.map((r) => r.totalMs),
      95,
    ),
    errors: recs.length - ok.length,
  };
}
