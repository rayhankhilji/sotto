/**
 * The first-prompt eval: what a non-expert types or says (lay words, clear intent), and what a world-class
 * practitioner's final prompt would name. Pure, deterministic scoring here; live runs in live.ts, blind judging in
 * judge.ts. Matching is on folded text (lowercase, accents and punctuation to spaces) at word boundaries, so "ior"
 * never matches inside "interior"; a trailing `*` makes a synonym a word-start prefix ("displac*").
 */
import { readFileSync } from "node:fs";
import { join } from "node:path";

const DIR = import.meta.dir;

export type Variant = "typed" | "spoken";
export const VARIANTS: Variant[] = ["typed", "spoken"];

export interface Group {
  label: string;
  weight?: number;
  any: string[];
  /** Applies to one variant only (a fact said in one form and not the other). */
  only?: Variant;
  /** mustNotInvent: the person said it and then corrected it away, so saying it is still a trip. */
  corrected?: boolean;
  /** Stage cases: applies only in these project stages. */
  stages?: Stage[];
}

export type Stage = "greenfield" | "early" | "established";
export const STAGES: Stage[] = ["greenfield", "early", "established"];

/** What a stage-appropriate prompt cites: the pack's real paths and its gate commands. */
export interface StageChecks {
  paths?: string[];
  gates?: string[];
}

export interface FirstPromptCase {
  id: string;
  split: "dev" | "heldout" | "stage";
  field: string;
  target: { agent: string; harness: string };
  /** What the harness has that the context pack can't say (an MCP server, say), for the judge. */
  harnessNote?: string;
  context?: Record<string, unknown>;
  typed: string;
  spoken: string;
  mustHit: Group[];
  mustKeep: Group[];
  mustNotInvent: Group[];
  /** Stage cases only: the project stage of this expansion and what it should cite. */
  stage?: Stage;
  stageChecks?: StageChecks;
  /** A fixture in fixtures/<name>.json, used instead of `context`. */
  fixture?: string;
}

interface StageCase extends Omit<FirstPromptCase, "split" | "stage" | "stageChecks" | "context" | "fixture"> {
  packs: Partial<Record<Stage, string | Record<string, unknown>>>;
  stageChecks?: Partial<Record<Stage, StageChecks>>;
}

export interface RunRecord {
  id: string;
  variant: Variant;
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

export type CaseSet = "main" | "stages" | "all";

/** The main set (cases.json), the stage set (stages.json, one case per pack: `<id>@<stage>`), or both. */
export function loadCases(set: CaseSet = "main"): FirstPromptCase[] {
  const main =
    set === "stages"
      ? []
      : (JSON.parse(readFileSync(join(DIR, "cases.json"), "utf8")) as { cases: FirstPromptCase[] }).cases;
  const staged =
    set === "main"
      ? []
      : (JSON.parse(readFileSync(join(DIR, "stages.json"), "utf8")) as { cases: StageCase[] }).cases.flatMap(
          (c) =>
            STAGES.filter((st) => c.packs[st] !== undefined).map((stage): FirstPromptCase => {
              const pack = c.packs[stage];
              const { packs: _, stageChecks, ...rest } = c;
              return {
                ...rest,
                id: `${c.id}@${stage}`,
                split: "stage",
                stage,
                ...(stageChecks?.[stage] ? { stageChecks: stageChecks[stage] } : {}),
                ...(typeof pack === "string" ? { fixture: pack } : pack ? { context: pack } : {}),
              };
            }),
        );
  return [...main, ...staged];
}

/** The ContextPack a case compiles with: a fixture, or a small inline one completed the way the gatherer would. */
export function contextFor(c: FirstPromptCase): Record<string, unknown> {
  if (c.fixture) return JSON.parse(readFileSync(join(DIR, "fixtures", `${c.fixture}.json`), "utf8"));
  const ctx = { gatheredAt: "2026-12-23T10:00:00.000Z", ...(c.context ?? {}) } as Record<string, unknown>;
  const repo = ctx.repo as Record<string, unknown> | undefined;
  if (repo) ctx.repo = { root: `/Users/dev/code/${repo.name}`, recentCommits: [], dirty: [], ...repo };
  return ctx;
}

/** Lowercase, accents stripped, "&" as "and", every other non-alphanumeric a single space. */
export function fold(text: string): string {
  return text
    .normalize("NFKD")
    .replace(/[\u0300-\u036f]/g, "")
    .toLowerCase()
    .replace(/&/g, " and ")
    .replace(/[^a-z0-9]+/g, " ")
    .trim();
}

/** Where a synonym occurs in folded text, as token offsets of its first word. Word-boundary safe. */
function occurrences(hay: string, synonym: string): number[] {
  const prefix = synonym.trim().endsWith("*");
  const needle = fold(synonym.replace(/\*$/, ""));
  if (!needle) return [];
  const padded = ` ${hay} `;
  const probe = prefix ? ` ${needle}` : ` ${needle} `;
  const out: number[] = [];
  let at = padded.indexOf(probe);
  while (at !== -1) {
    out.push(padded.slice(0, at + 1).split(" ").length - 2);
    at = padded.indexOf(probe, at + 1);
  }
  return out;
}

export function hits(foldedText: string, group: Group): boolean {
  return group.any.some((s) => occurrences(foldedText, s).length > 0);
}

const NEGATORS = new Set([
  "no",
  "not",
  "never",
  "without",
  "avoid",
  "nor",
  "don",
  "dont",
  "isn",
  "aren",
  "skip",
  "exclude",
  "excluding",
  "instead",
]);
const AFTER_NEGATION =
  /^(?:\w+ ){0,3}(?:is |are )?(?:excluded|out of scope|skipped|not included|left out|stay out|ruled out)\b/;

/**
 * Whether the text mentions the group outside a negated clause. A clause runs between sentence punctuation; a
 * mention is negated by a negator earlier in its clause ("do not add multiplayer or combat") or a phrase right after
 * it ("videos are out of scope").
 */
export function tripped(text: string, group: Group): boolean {
  for (const clause of text.split(/[.;:!?\n()\u2014]+/)) {
    const folded = fold(clause);
    if (!folded) continue;
    const tokens = folded.split(" ");
    for (const s of group.any)
      for (const i of occurrences(folded, s)) {
        const before = tokens.slice(0, i).some((t) => NEGATORS.has(t));
        const after = AFTER_NEGATION.test(tokens.slice(i + 1).join(" "));
        if (!before && !after) return true;
      }
  }
  return false;
}

export interface CaseScore {
  id: string;
  variant: Variant;
  split: FirstPromptCase["split"];
  /** Weighted recall of mustHit, 0..1. */
  coverage: number;
  hit: string[];
  missed: string[];
  kept: number;
  keptTotal: number;
  dropped: string[];
  invented: string[];
  words: number;
  /** Instructions that cut the request down or stop the tool partway (plan first, a slice, milestones). */
  scopeLimits: string[];
  /** Numbers in the prompt that appear in neither what was said nor the context. */
  addedNumbers: string[];
  /** Stack and technique names in the prompt that appear in neither what was said nor the context. */
  addedTech: string[];
  /** Words in the prompt over words said. */
  ratio: number;
}

/** Phrases that limit scope or stop the tool partway: never wanted unless the speaker asked for them. */
const SCOPE_LIMITS: Group = {
  label: "scope limit",
  any: [
    "plan md",
    "write a plan",
    "plan first",
    "milestone*",
    "vertical slice",
    "first slice",
    "build only",
    "only build",
    "stop after",
    "stop and",
    "then stop",
    "check in with me",
    "before expanding",
    "prototype first",
    "phase 1",
    "phase one",
  ],
};

/** Names a tool may add on its own: a stack, an engine, a technique. Counted only when nobody said them. */
const TECH = [
  "three js",
  "threejs",
  "babylon*",
  "react",
  "vite",
  "typescript",
  "webgl*",
  "webgpu",
  "canvas",
  "shader*",
  "glsl",
  "verlet",
  "fsm",
  "state machine",
  "lod",
  "instanc*",
  "fps",
  "frame budget",
  "draw call*",
  "agx",
  "filmic",
  "cycles",
  "eevee",
  "idempoten*",
  "framer motion",
  "spring*",
  "d3",
  "chart js",
  "plotly",
  "tailwind",
  "next js",
  "sqlite",
  "postgres*",
  "redis",
];

/** The stack names among TECH: a greenfield prompt must not choose these for the speaker. */
const STACK = new Set([
  "three js",
  "threejs",
  "babylon*",
  "react",
  "vite",
  "typescript",
  "d3",
  "chart js",
  "plotly",
  "tailwind",
  "next js",
  "sqlite",
  "postgres*",
  "redis",
  "framer motion",
]);

const NUMBER = /\b\d+(?:[.,]\d+)?\b/g;

export function scorePrompt(c: FirstPromptCase, variant: Variant, prompt: string): CaseScore {
  const text = fold(prompt);
  let got = 0;
  let total = 0;
  const hit: string[] = [];
  const missed: string[] = [];
  for (const g of c.mustHit.filter(
    (g) => !g.stages || (c.stage !== undefined && g.stages.includes(c.stage)),
  )) {
    const w = g.weight ?? 1;
    total += w;
    if (hits(text, g)) {
      got += w;
      hit.push(g.label);
    } else missed.push(g.label);
  }
  const applies = (g: Group) =>
    (!g.only || g.only === variant) && (!g.stages || (c.stage !== undefined && g.stages.includes(c.stage)));
  const keep = c.mustKeep.filter(applies);
  const dropped = keep.filter((g) => !hits(text, g)).map((g) => g.label);
  // An invention is only one if the person didn't say it in this variant.
  const said = fold(c[variant]);
  const invented = c.mustNotInvent
    .filter(applies)
    .filter((g) => tripped(prompt, g) && (g.corrected || !g.any.some((s) => occurrences(said, s).length > 0)))
    .map((g) => g.label);
  const known = fold(`${c[variant]} ${JSON.stringify(contextFor(c))}`);
  const knownNumbers = new Set(known.match(NUMBER) ?? []);
  const numberWords: Record<string, string> = {
    one: "1",
    two: "2",
    three: "3",
    four: "4",
    five: "5",
    six: "6",
    seven: "7",
    eight: "8",
    nine: "9",
    ten: "10",
    twenty: "20",
    thousand: "1000",
    hundred: "100",
  };
  for (const w of known.split(" ")) if (numberWords[w]) knownNumbers.add(numberWords[w] as string);
  const addedNumbers = [...new Set(text.match(NUMBER) ?? [])].filter((n) => !knownNumbers.has(n));
  const addedTech = TECH.filter((t) => occurrences(text, t).length > 0 && occurrences(known, t).length === 0);
  const scopeLimits = SCOPE_LIMITS.any.filter(
    (t) => occurrences(text, t).length > 0 && occurrences(fold(c[variant]), t).length === 0,
  );
  const saidWords = c[variant].split(/\s+/).filter(Boolean).length;
  return {
    id: c.id,
    variant,
    split: c.split,
    scopeLimits,
    addedNumbers,
    addedTech,
    ratio: prompt.split(/\s+/).filter(Boolean).length / Math.max(1, saidWords),
    coverage: total ? got / total : 1,
    hit,
    missed,
    kept: keep.length - dropped.length,
    keptTotal: keep.length,
    dropped,
    invented,
    words: prompt.split(/\s+/).filter(Boolean).length,
  };
}

/** The section titles of a prompt, from `## Title` headings or the XML tags a Claude target gets. */
export function sections(prompt: string): string[] {
  const out: string[] = [];
  for (const line of prompt.split("\n")) {
    const h = /^#{1,3}\s+(.+?)\s*$/.exec(line) ?? /^<([a-z][a-z0-9_]*)>\s*$/.exec(line);
    if (h?.[1]) out.push(fold(h[1]));
  }
  return out;
}

/**
 * Whether a prompt has the shape its project stage calls for. Greenfield plans first (a stack decision, milestones,
 * PLAN.md, gates to create, nothing to diagnose); early builds on the scaffold (no stack decision, cites its files);
 * established extends what exists (no stack decision, no re-scaffold, real paths and the project's gates).
 */
export function stageFailures(c: FirstPromptCase, prompt: string, variant: Variant = "typed"): string[] {
  if (!c.stage) return [];
  const lower = prompt.toLowerCase();
  const secs = sections(prompt);
  const stackSection = secs.some((t) => /\bstack\b/.test(t));
  const out: string[] = [];
  const cited = (paths: string[] = []) => paths.filter((p) => lower.includes(p.toLowerCase())).length;
  const score = scorePrompt(c, variant, prompt);
  if (score.scopeLimits.length) out.push("limits scope or stops partway");
  if (c.stage === "greenfield") {
    if (stackSection || secs.length >= 3) out.push("imposes structure (sections or a stack)");
    if (score.addedTech.some((t) => STACK.has(t))) out.push("chooses a stack nobody named");
    if (secs.some((t) => t.startsWith("diagnosis"))) out.push("diagnoses code that doesn't exist");
  } else {
    if (stackSection) out.push("re-decides the stack");
    if (
      tripped(prompt, {
        label: "",
        any: ["scaffold the project", "npm create", "create vite", "npm init", "bun init", "cargo new"],
      })
    )
      out.push("re-scaffolds");
  }
  if (c.stage === "early") {
    if (cited(c.stageChecks?.paths) < 1) out.push("cites none of the scaffold's files");
  }
  if (c.stage === "established") {
    if (cited(c.stageChecks?.paths) < 2) out.push("cites fewer than 2 real paths");
    if ((c.stageChecks?.gates ?? []).length && cited(c.stageChecks?.gates) < 1)
      out.push("names none of the project's gates");
  }
  return out;
}

/** The prompt a run produced, or null when it failed or asked a question instead. */
export function promptOf(r: RunRecord | undefined): string | null {
  if (!r || r.error || !r.result) return null;
  if (r.result.kind !== "prompt") return null;
  return String(r.result.prompt ?? "");
}

/** The raw first prompt as a run, for scoring and judging Sotto against what the person would have sent. */
export function rawRun(cases: FirstPromptCase[]): RunFile {
  return {
    model: "raw",
    bin: "none",
    records: cases.flatMap((c) =>
      VARIANTS.map((variant) => ({
        id: c.id,
        variant,
        run: 0,
        result: { kind: "prompt", prompt: c[variant] },
        firstPreviewMs: null,
        totalMs: 0,
        previews: 0,
      })),
    ),
  };
}

export function percentile(xs: number[], p: number): number | null {
  if (xs.length === 0) return null;
  const s = [...xs].sort((a, b) => a - b);
  return s[Math.min(s.length - 1, Math.floor((p / 100) * s.length))] as number;
}

export const mean = (xs: number[]) => (xs.length ? xs.reduce((a, b) => a + b, 0) / xs.length : 0);

export interface Summary {
  n: number;
  errors: number;
  questions: number;
  coverage: number;
  keptRate: number;
  keptAll: number;
  invented: number;
  /** Prompts with a scope limit, an added number, an added stack or technique name. */
  scopeLimited: number;
  addedNumbers: number;
  addedTech: number;
  ratioP50: number | null;
  wordsP50: number | null;
  firstPreview: { p50: number | null; p95: number | null };
  total: { p50: number | null; p95: number | null };
}

export function summarize(
  file: RunFile,
  cases: FirstPromptCase[],
  filter: (c: FirstPromptCase, v: Variant) => boolean = () => true,
): { summary: Summary; scores: CaseScore[] } {
  const byId = new Map(cases.map((c) => [c.id, c]));
  const recs = file.records.filter((r) => {
    const c = byId.get(r.id);
    return c && filter(c, r.variant);
  });
  const scores: CaseScore[] = [];
  const ok: RunRecord[] = [];
  let questions = 0;
  for (const r of recs) {
    const prompt = promptOf(r);
    if (prompt === null) {
      if (r.result?.kind === "question") questions++;
      continue;
    }
    ok.push(r);
    scores.push(scorePrompt(byId.get(r.id) as FirstPromptCase, r.variant, prompt));
  }
  const kept = scores.reduce((a, s) => a + s.kept, 0);
  const keptTotal = scores.reduce((a, s) => a + s.keptTotal, 0);
  const firsts = ok.flatMap((r) => (r.firstPreviewMs === null ? [] : [r.firstPreviewMs]));
  const totals = ok.map((r) => r.totalMs).filter((t) => t > 0);
  return {
    scores,
    summary: {
      n: scores.length,
      errors: recs.length - ok.length - questions,
      questions,
      coverage: mean(scores.map((s) => s.coverage)),
      keptRate: keptTotal ? kept / keptTotal : 1,
      keptAll: scores.filter((s) => s.dropped.length === 0).length,
      invented: scores.reduce((a, s) => a + s.invented.length, 0),
      scopeLimited: scores.filter((s) => s.scopeLimits.length > 0).length,
      addedNumbers: scores.filter((s) => s.addedNumbers.length > 0).length,
      addedTech: scores.filter((s) => s.addedTech.length > 0).length,
      ratioP50: percentile(
        scores.map((s) => s.ratio),
        50,
      ),
      wordsP50: percentile(
        scores.map((s) => s.words),
        50,
      ),
      firstPreview: { p50: percentile(firsts, 50), p95: percentile(firsts, 95) },
      total: { p50: percentile(totals, 50), p95: percentile(totals, 95) },
    },
  };
}
