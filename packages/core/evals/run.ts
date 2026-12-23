/**
 * Live eval: run every fixture through a real model and score it.
 *
 *   bun run eval -- --model openrouter/qwen/qwen3-8b [--judge openrouter/anthropic/claude-sonnet-5-5] [--only graphics]
 *
 * Keys come from the environment the same way the CLI reads them (OPENROUTER_API_KEY, OLLAMA_HOST, ...).
 * Prints a compact table; prompts are shown only with --show. Exits 1 when any deterministic check fails.
 */
import type { CompileResult, LLM, LLMRequest } from "@sotto/contracts";
import {
  createLLM,
  isProviderError,
  listProviders,
  resolveEndpoints,
  resolveSecrets,
  resolveTarget,
} from "@sotto/providers";
import { builtinLexicons } from "../src/builtin.ts";
import { compile } from "../src/compile.ts";
import { CompileError } from "../src/errors.ts";
import { type Fixture, loadFixtures } from "./fixtures.ts";
import { judge, RUBRIC, type Verdict } from "./judge.ts";
import { type Check, scoreResult } from "./score.ts";

interface Args {
  model: string;
  judge?: string;
  only?: string;
  show: boolean;
  concurrency: number;
}

const USAGE =
  "Usage: bun run eval -- --model <provider/model> [--judge <provider/model>] [--only <text,text>] [--show]";

function parseArgs(argv: string[]): Args {
  const value = (flag: string): string | undefined => {
    const i = argv.indexOf(flag);
    return i === -1 ? undefined : argv[i + 1];
  };
  const model = value("--model");
  if (!model) {
    console.error(`${USAGE}\nExample: bun run eval -- --model openrouter/qwen/qwen3-8b`);
    process.exit(2);
  }
  const args: Args = {
    model,
    show: argv.includes("--show"),
    concurrency: Number(value("--concurrency") ?? 3) || 3,
  };
  const j = value("--judge");
  if (j) args.judge = j;
  const only = value("--only");
  if (only) args.only = only;
  return args;
}

function llmFor(spec: string): LLM {
  const secrets = resolveSecrets(process.env);
  const endpoints = resolveEndpoints(process.env);
  const providers = listProviders({ secrets, endpoints, local: [] });
  return createLLM(resolveTarget({ compileModel: spec, providerOrder: [], secrets, endpoints, providers }));
}

/** Counts model calls and time so the table can show what each compile cost. */
class Metered implements LLM {
  calls = 0;
  ms = 0;
  constructor(private readonly inner: LLM) {}
  get id(): string {
    return this.inner.id;
  }
  async complete(request: LLMRequest) {
    this.calls++;
    // New OpenRouter accounts get ~20 requests a minute per model: wait it out instead of scoring an error.
    for (let attempt = 0; ; attempt++) {
      try {
        const reply = await this.inner.complete(request);
        this.ms += reply.ms;
        return reply;
      } catch (err) {
        if (!isProviderError(err) || err.kind !== "rate_limit" || attempt >= 4) throw err;
        await Bun.sleep(15_000 * (attempt + 1));
      }
    }
  }
}

interface Row {
  fx: Fixture;
  checks: Check[];
  calls: number;
  ms: number;
  verdict?: Verdict;
  error?: string;
  prompt?: string;
}

async function runOne(fx: Fixture, llm: LLM, judgeLlm: LLM | undefined): Promise<Row> {
  const lexicons = builtinLexicons();
  const metered = new Metered(llm);
  try {
    let result: CompileResult = await compile(fx.request, { llm: metered, lexicons });
    const checks = scoreResult(fx, result, lexicons);
    // Ambiguous cases: answer the question, then score the prompt that comes back as well.
    if (result.kind === "question" && fx.answer) {
      result = await compile(
        { ...fx.request, answers: { [result.id]: fx.answer.answer } },
        { llm: metered, lexicons },
      );
      const after = scoreResult({ ...fx, expect: { ...fx.expect, kind: "prompt" } }, result, lexicons);
      checks.push(...after.filter((c) => c.name !== "mode" && c.name !== "retrieval" && c.name !== "kind"));
      checks.push({ name: "answered", pass: result.kind === "prompt", detail: result.kind });
    }
    const row: Row = { fx, checks, calls: metered.calls, ms: metered.ms };
    if (result.kind === "prompt") {
      row.prompt = result.prompt;
      if (judgeLlm && fx.expect.mode !== "verbatim")
        row.verdict = await judge(judgeLlm, fx.request, result.prompt);
    }
    return row;
  } catch (err) {
    if (isProviderError(err) && (err.kind === "auth" || err.kind === "config")) throw err;
    if (err instanceof CompileError && isProviderError(err.cause) && err.cause.kind === "auth")
      throw err.cause;
    const error = err instanceof CompileError || isProviderError(err) ? err.message : String(err);
    return {
      fx,
      checks: [{ name: "error", pass: false, detail: error }],
      calls: metered.calls,
      ms: metered.ms,
      error,
    };
  }
}

/** Check name → short column header, so the table fits a terminal. */
const COLUMNS: [string, string][] = [
  ["mode", "mode"],
  ["retrieval", "retr"],
  ["kind", "kind"],
  ["verbatim", "words"],
  ["specifics", "spec"],
  ["untraced", "trace"],
  ["grounded", "ground"],
  ["hygiene", "hyg"],
  ["fragments", "frag"],
  ["dupes", "dupe"],
  ["term-prose", "tprose"],
  ["terms", "terms"],
  ["paths", "paths"],
  ["scope", "scope"],
];

function cell(checks: Check[], name: string): string {
  const mine = checks.filter((c) => c.name === name);
  if (mine.length === 0) return "-";
  return mine.every((c) => c.pass) ? "ok" : "X";
}

function table(rows: Row[], judged: boolean): string {
  const head = ["fixture", ...COLUMNS.map(([, h]) => h), ...(judged ? ["judge"] : []), "calls", "ms"];
  const body = rows.map((r) => [
    r.fx.id,
    ...COLUMNS.map(([c]) => (r.error ? "ERR" : cell(r.checks, c))),
    ...(judged ? [r.verdict ? `${r.verdict.passed.length}/${RUBRIC.length}` : "-"] : []),
    String(r.calls),
    String(Math.round(r.ms)),
  ]);
  const widths = head.map((h, i) => Math.max(h.length, ...body.map((b) => (b[i] ?? "").length)));
  const line = (cells: string[]) => cells.map((c, i) => c.padEnd(widths[i] ?? 0)).join("  ");
  return [line(head), ...body.map(line)].join("\n");
}

function summary(rows: Row[], judged: boolean): string {
  const out: string[] = [];
  for (const name of [...COLUMNS.map(([c]) => c), "answered"]) {
    const all = rows.flatMap((r) => r.checks.filter((c) => c.name === name));
    if (all.length) out.push(`${name} ${all.filter((c) => c.pass).length}/${all.length}`);
  }
  const clean = rows.filter((r) => r.checks.every((c) => c.pass)).length;
  const ms = rows.map((r) => r.ms).sort((a, b) => a - b);
  const median = ms[Math.floor(ms.length / 2)] ?? 0;
  let text = `\n${clean}/${rows.length} fixtures pass every check. ${out.join(", ")}. Median model time ${Math.round(median)} ms.`;
  if (judged) {
    const verdicts = rows.flatMap((r) => (r.verdict ? [r.verdict] : []));
    const per = RUBRIC.map(
      ([k]) => `${k} ${verdicts.filter((v) => v.passed.includes(k)).length}/${verdicts.length}`,
    );
    text += `\nJudge: ${per.join(", ")}.`;
  }
  return text;
}

function failures(rows: Row[]): string {
  const lines: string[] = [];
  for (const r of rows) {
    for (const c of r.checks)
      if (!c.pass) lines.push(`  ${r.fx.id} ${c.name}${c.detail ? `: ${c.detail}` : ""}`);
    for (const f of r.verdict?.failed ?? []) lines.push(`  ${r.fx.id} judge/${f.key}: ${f.why}`);
  }
  return lines.length ? `\nFailures:\n${lines.join("\n")}` : "";
}

async function main(): Promise<void> {
  const args = parseArgs(process.argv.slice(2));
  const wanted = args.only?.split(",").filter(Boolean) ?? [];
  const fixtures = loadFixtures().filter((f) => wanted.length === 0 || wanted.some((w) => f.id.includes(w)));
  if (fixtures.length === 0) {
    console.error(`No fixture id contains "${args.only}". Ids look like graphics-pool-fresh.`);
    process.exit(2);
  }
  let llm: LLM;
  let judgeLlm: LLM | undefined;
  try {
    llm = llmFor(args.model);
    judgeLlm = args.judge ? llmFor(args.judge) : undefined;
  } catch (err) {
    if (isProviderError(err)) {
      console.error(`${err.message}\n${err.hint}`);
      process.exit(2);
    }
    throw err;
  }
  console.log(
    `Eval: ${fixtures.length} fixtures on ${llm.id}${judgeLlm ? `, judged by ${judgeLlm.id}` : ""}\n`,
  );

  const rows: Row[] = new Array(fixtures.length);
  let next = 0;
  const worker = async () => {
    while (next < fixtures.length) {
      const i = next++;
      const fx = fixtures[i];
      if (fx) rows[i] = await runOne(fx, llm, judgeLlm);
    }
  };
  try {
    await Promise.all(Array.from({ length: Math.min(args.concurrency, fixtures.length) }, worker));
  } catch (err) {
    if (isProviderError(err)) {
      console.error(`${err.message}\n${err.hint}`);
      process.exit(2);
    }
    throw err;
  }

  console.log(table(rows, Boolean(judgeLlm)));
  console.log(summary(rows, Boolean(judgeLlm)));
  console.log(failures(rows));
  if (args.show) {
    for (const r of rows) if (r.prompt) console.log(`\n--- ${r.fx.id}\n${r.prompt}`);
  }
  process.exit(rows.every((r) => r.checks.every((c) => c.pass)) ? 0 : 1);
}

await main();
