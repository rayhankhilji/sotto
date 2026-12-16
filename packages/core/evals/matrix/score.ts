/**
 * Matrix eval scorer: deterministic checks of each compiled prompt against the catalog (harness, provider, model,
 * work type) and the case's specialist rubric. The prompts come from the Rust engine (outputs.json, pinned by
 * `cargo test matrix` in apps/engine); nothing here calls a model.
 */
import { readFileSync } from "node:fs";
import { join } from "node:path";
import {
  type Catalog,
  type Clause,
  type Layout,
  type Model,
  type Provider,
  presentSpecifics,
  resolveModel,
  scoreWorkTypes,
  type Target,
  targetById,
  type WorkType,
} from "../../../../catalog/catalog.ts";

export interface CaseIntent {
  outcome: string;
  symptom: string;
  specifics: string[];
  constraints: string[];
  avoid: string[];
  doneWhen: string[];
  keep: string[];
  suggestions: string[];
  scope: "minimal" | "normal" | "ambitious";
  question: string;
  options: string[];
}

export interface MatrixCase {
  id: string;
  workType: string;
  note: string;
  utterance: string;
  context: { repo?: { tree: string[]; stack: string[]; name: string } };
  intent: CaseIntent;
  targets: { harness: string; model?: string }[];
  rubric: { files: string[]; keep: string[]; specifics: string[]; forbid: string[] };
}

export interface MatrixOutput {
  case: string;
  harness: string;
  model: string | null;
  agent: string;
  profile: string;
  kind: "prompt" | "question";
  untraced: string[];
  prompt: string;
}

export interface Check {
  name: string;
  pass: boolean;
  detail?: string;
}

export interface Scored {
  output: MatrixOutput;
  checks: Check[];
  score: number;
}

const DIR = import.meta.dir;

export function loadCases(): MatrixCase[] {
  return (JSON.parse(readFileSync(join(DIR, "cases.json"), "utf8")) as { cases: MatrixCase[] }).cases;
}

export function loadOutputs(file = join(DIR, "outputs.json")): MatrixOutput[] {
  return (JSON.parse(readFileSync(file, "utf8")) as { outputs: MatrixOutput[] }).outputs;
}

/** The model a target runs: the one named, else the harness default, resolved against the catalog. */
export function targetModel(c: Catalog, target: Target, model: string | null | undefined): Model {
  return resolveModel(c, model ?? target.defaultModel);
}

function provider(c: Catalog, id: string | null): Provider | undefined {
  return c.providers.find((p) => p.id === id);
}

/** The layout best practice calls for: the harness's own, or the model provider's when the harness is model-led. */
export function expectedLayout(c: Catalog, target: Target, model: Model): Layout {
  if (target.profileSource === "harness" || model.id === "unknown") return target.profile;
  return provider(c, model.provider)?.layout ?? target.profile;
}

/** The scope, continuation and evidence clauses this model should get for this intent on this harness. */
export function expectedClauses(c: Catalog, target: Target, model: Model, intent: CaseIntent): Clause[] {
  const ids = new Set([...(provider(c, model.provider)?.clauses ?? []), ...(model.clauses ?? [])]);
  return c.clauses.filter((x) => {
    if (!ids.has(x.id)) return false;
    const w = x.when;
    if (w.modes && !w.modes.includes("compile")) return false;
    if (w.scopes && !w.scopes.includes(intent.scope)) return false;
    if (w.needsDoneWhen && intent.doneWhen.length === 0) return false;
    if (w.needsRunsCommands && !target.surface.runsCommands) return false;
    return true;
  });
}

type Format = "xml" | "markdown" | "prose";

function formatOf(prompt: string): Format {
  if (/^<[a-z_]+>$/m.test(prompt)) return "xml";
  if (/^## /m.test(prompt)) return "markdown";
  return "prose";
}

/** The phrase verbatim, or every word of it (three letters or more) starting a word of the prompt. */
function kept(phrase: string, lowerPrompt: string): boolean {
  const p = phrase.toLowerCase();
  if (lowerPrompt.includes(p)) return true;
  const words = new Set(lowerPrompt.split(/[^\p{L}\p{N}']+/u));
  const stem = (w: string) => w.replace(/(ing|ed|es|s)$/, "");
  return p
    .split(/[^\p{L}\p{N}']+/u)
    .filter((w) => w.length >= 3)
    .every((w) => [...words].some((x) => x.startsWith(stem(w))));
}

function numbers(text: string): string[] {
  return text.match(/\d+(?:[.:]\d+)?/g) ?? [];
}

const HYGIENE = [
  /\byou are an? (expert|world-class|senior|seasoned|professional)\b/i,
  /\b(think|reason) (step by step|hard|carefully)\b/i,
  /\bshow (your|all) (reasoning|thinking|work)\b/i,
  /\b(IMPORTANT|CRITICAL|MUST|NEVER|ALWAYS)\b/,
];

/** Lines that only make sense where the agent can run commands or open the repo. */
const NEEDS_TOOLS = [
  /show the checks you ran/i,
  /checklist of the done-when items/i,
  /\brun (the|a) (tests|build|real check)/i,
  /^Files: /m,
];

export function scoreOutput(c: Catalog, kase: MatrixCase, out: MatrixOutput): Scored {
  const target = targetById(c, out.harness);
  if (!target) throw new Error(`unknown harness ${out.harness}`);
  const model = targetModel(c, target, out.model);
  const work = c.workTypes.find((w) => w.id === kase.workType);
  if (!work) throw new Error(`unknown work type ${kase.workType}`);
  const checks: Check[] = [];
  const add = (name: string, pass: boolean, detail?: string) =>
    checks.push(detail === undefined || pass ? { name, pass } : { name, pass, detail });
  const prompt = out.prompt;
  const lower = prompt.toLowerCase();

  // 1. Every case asks an AI tool for work: it must compile, not fall back to dictation.
  add("compiled", out.kind === "question" || !out.profile.endsWith("/verbatim@1"), out.profile);
  if (out.kind === "question") {
    add("question-is-the-gap", kase.rubric.specifics.length > 0);
    return finish(out, checks);
  }

  // 2. Layout: XML only for Claude-shaped targets, Markdown for the others; short briefs may be prose anywhere.
  const layout = expectedLayout(c, target, model);
  const format = formatOf(prompt);
  const layoutOk =
    format === "prose" ||
    (format === "xml" && layout === "claude-xml") ||
    (format === "markdown" &&
      layout !== "claude-xml" &&
      (layout !== "gemini-md" || prompt.startsWith("## Constraints")));
  add("layout", layoutOk, `${format} for ${layout}`);

  // 3. Files: named the way the harness reads them, only where the harness can open the repo.
  if (target.surface.repoAccess) {
    for (const f of kase.rubric.files) {
      const want = target.surface.fileRefs === "at-mention" ? `@${f}` : f;
      add(`file ${f}`, prompt.includes(want), `wanted ${want}`);
    }
  }

  // 4. The user's words survive.
  for (const k of kase.rubric.keep) add(`keep "${k}"`, kept(k, lower));

  // 5. No invented facts: every number traces to the utterance or the repo, and no forbidden guess appears.
  const said = `${kase.utterance}\n${kase.context.repo?.tree.join("\n") ?? ""}\n${kase.context.repo?.name ?? ""}`;
  const allowed = new Set(numbers(said));
  const invented = numbers(prompt).filter((n) => !allowed.has(n));
  add("no invented numbers", invented.length === 0, invented.join(", "));
  for (const f of kase.rubric.forbid) add(`not /${f}/`, !new RegExp(f, "iu").test(prompt));

  // 6. Work type: each specific a specialist always states is said, or covered by a clause or the question.
  const stated = presentSpecifics(work, prompt);
  const clauseCovers = (id: string) =>
    work.clauses.some((x) => x.when.missing?.includes(id) && prompt.includes(x.text)) ||
    (work.question?.when.missing?.includes(id) === true && prompt.includes(work.question.text));
  for (const id of kase.rubric.specifics) add(`specific ${id}`, stated.includes(id) || clauseCovers(id));
  // What a specialist adds every time (behaviour unchanged for a refactor, rollback for production, ...).
  for (const x of work.clauses.filter((x) => x.when.always))
    add(`specialist ${x.id}`, prompt.includes(x.text));

  // 7. Harness fit: no instructions a chat tab can't follow.
  if (!target.surface.runsCommands) {
    const bad = NEEDS_TOOLS.filter((re) => re.test(prompt)).map(String);
    add("fits a chat", bad.length === 0, bad.join(" "));
  }

  // 8. Model fit: the model's own clauses, nobody else's, and nothing vendors warn against.
  const expected = expectedClauses(c, target, model, kase.intent);
  for (const x of expected) add(`clause ${x.id}`, prompt.includes(x.text));
  const foreign = c.clauses.filter((x) => !expected.includes(x) && prompt.includes(x.text)).map((x) => x.id);
  add("no foreign clauses", foreign.length === 0, foreign.join(", "));
  add("hygiene", !HYGIENE.some((re) => re.test(prompt)));

  return finish(out, checks);
}

function finish(output: MatrixOutput, checks: Check[]): Scored {
  const passed = checks.filter((x) => x.pass).length;
  return { output, checks, score: checks.length ? passed / checks.length : 1 };
}

export function scoreAll(c: Catalog, cases: MatrixCase[], outputs: MatrixOutput[]): Scored[] {
  const byId = new Map(cases.map((k) => [k.id, k]));
  return outputs.map((o) => {
    const k = byId.get(o.case);
    if (!k) throw new Error(`output for unknown case ${o.case}`);
    return scoreOutput(c, k, o);
  });
}

export function mean(xs: number[]): number {
  return xs.length ? xs.reduce((a, b) => a + b, 0) / xs.length : 0;
}

/** Mean score grouped by a key. */
export function groupBy(scored: Scored[], key: (s: Scored) => string): [string, number, number][] {
  const groups = new Map<string, number[]>();
  for (const s of scored) groups.set(key(s), [...(groups.get(key(s)) ?? []), s.score]);
  return [...groups.entries()].map(([k, v]): [string, number, number] => [k, mean(v), v.length]).sort();
}

/** How often each check fails, worst first. */
export function failureCounts(scored: Scored[]): [string, number, number][] {
  const counts = new Map<string, [number, number]>();
  for (const s of scored) {
    for (const ch of s.checks) {
      const name = ch.name.replace(
        / ".*"$| \S+\/.*$|^(file|specific|clause|specialist|not) .*/,
        (m) => m.split(" ")[0] ?? m,
      );
      const [fail, total] = counts.get(name) ?? [0, 0];
      counts.set(name, [fail + (ch.pass ? 0 : 1), total + 1]);
    }
  }
  return [...counts.entries()]
    .map(([k, [f, t]]): [string, number, number] => [k, f, t])
    .sort((a, b) => b[1] - a[1]);
}

/** Work-type classification: does the catalog's cue scoring pick the case's work type (first or second)? */
export function classify(
  c: Catalog,
  cases: MatrixCase[],
): { id: string; want: string; got: string[]; ok: boolean }[] {
  return cases.map((k) => {
    const got = scoreWorkTypes(c, k.utterance, k.context.repo?.stack.join(", ") ?? "").map((s) => s.id);
    return { id: k.id, want: k.workType, got: got.slice(0, 3), ok: got.slice(0, 2).includes(k.workType) };
  });
}

export type { WorkType };
