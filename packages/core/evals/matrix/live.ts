/**
 * Live matrix eval: compile every case for every target through the Rust engine with a real extraction model,
 * then (optionally) have a second model judge each prompt against the case's specialist rubric. Spends money:
 * run `scripts/openrouter-budget.sh` first. Never part of `bun test`.
 *
 *   bun packages/core/evals/matrix/live.ts --gen openrouter/deepseek/deepseek-v4.1-flash-1214 \
 *     [--judge qwen/qwen3.7-plus] [--out path] [--only id,id] [--concurrency 4]
 *   bun packages/core/evals/matrix/live.ts --gen <model> --extract specialist.json
 *   bun packages/core/evals/matrix/live.ts --gen <model> --classify heldout.json
 *
 * --extract compiles each case once and pins the extraction model's specialist suggestions and work-type pick
 * (specialist.json), which `cargo test matrix` merges into the fixed intents. --classify compiles each held-out
 * ramble once and reports how often the work type (cues first, the model's pick when they find nothing) is right.
 * --gen writes outputs in the same shape as outputs.json (score them with report.ts --outputs <path>).
 * --judge reads --out (or generates it first) and prints per-dimension means. Keys: OPENROUTER_API_KEY.
 * Prompts are written to the output file only, never logged.
 */
import { spawn } from "node:child_process";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { createInterface } from "node:readline";
import { loadCatalog, type Target, targetById } from "../../../../catalog/catalog.ts";
import { loadCases, type MatrixCase, type MatrixOutput, mean, targetModel } from "./score.ts";

const ROOT = join(import.meta.dir, "../../../..");
const argv = process.argv.slice(2);
const flag = (name: string) => {
  const i = argv.indexOf(name);
  return i === -1 ? undefined : argv[i + 1];
};
const gen = flag("--gen");
const judgeModel = flag("--judge");
const out = flag("--out") ?? join(tmpdir(), "sotto-matrix-live.json");
const only = flag("--only")?.split(",");
const concurrency = Number(flag("--concurrency") ?? 4) || 4;
const extract = flag("--extract");
const classify = flag("--classify");
if (!gen && !judgeModel) {
  console.error("Usage: live.ts --gen <provider/model> [--judge <openrouter model>] [--out path]");
  process.exit(2);
}

const c = loadCatalog();
const cases = loadCases().filter((k) => !only || only.includes(k.id));

async function pool<T, R>(items: T[], n: number, f: (x: T) => Promise<R>): Promise<R[]> {
  const results: R[] = new Array(items.length);
  let next = 0;
  await Promise.all(
    Array.from({ length: n }, async () => {
      while (next < items.length) {
        const i = next++;
        results[i] = await f(items[i] as T);
      }
    }),
  );
  return results;
}

// ---------- generation through the engine daemon ----------

interface Pending {
  resolve: (v: unknown) => void;
  reject: (e: Error) => void;
}

interface Daemon {
  call: (method: string, params: unknown) => Promise<unknown>;
  stop: () => void;
}

/** `noQuestions`: compile every ramble rather than ask (extraction and classification want a prompt). */
function daemon(model: string, noQuestions = false): Daemon {
  const bin = join(ROOT, "apps/engine/target/debug/sotto");
  const home = join(tmpdir(), `sotto-matrix-${process.pid}`);
  mkdirSync(join(home, "sotto"), { recursive: true });
  writeFileSync(
    join(home, "sotto", "config.json"),
    JSON.stringify({
      compileModel: model,
      readSessions: false,
      ...(noQuestions
        ? {
            agents: Object.fromEntries(
              ["claude-code", "codex", "cursor", "gemini-cli", "other"].map((a) => [
                a,
                { askQuestion: false },
              ]),
            ),
          }
        : {}),
    }),
  );
  const child = spawn(bin, ["daemon"], {
    env: {
      ...process.env,
      XDG_CONFIG_HOME: home,
      OPENROUTER_API_KEY: process.env.OPENROUTER_API_KEY ?? "proxy-injected",
    },
    stdio: ["pipe", "pipe", "inherit"],
  });
  const pending = new Map<number, Pending>();
  createInterface({ input: child.stdout }).on("line", (line) => {
    const msg = JSON.parse(line) as { id?: number; result?: unknown; error?: { message: string } };
    if (typeof msg.id !== "number") return;
    const p = pending.get(msg.id);
    pending.delete(msg.id);
    if (msg.error) p?.reject(new Error(msg.error.message));
    else p?.resolve(msg.result);
  });
  let id = 0;
  const call = (method: string, params: unknown) =>
    new Promise<unknown>((resolve, reject) => {
      const n = ++id;
      pending.set(n, { resolve, reject });
      child.stdin.write(`${JSON.stringify({ jsonrpc: "2.0", id: n, method, params })}\n`);
    });
  return { call, stop: () => child.stdin.end() };
}

interface Compiled {
  kind?: string;
  prompt?: string;
  question?: string;
  profile?: string;
  workType?: string;
  intent?: { specialist?: string[] };
  fidelity?: { untracedClaims: string[] };
}

/** One compile per case, for a harness that can open the repo, keeping what the extraction model added. */
async function extractAll(model: string, file: string) {
  const { call, stop } = daemon(model, true);
  const picks = await pool(cases, concurrency, async (k) => {
    const t = k.targets.find((t) => targetById(c, t.harness)?.surface.repoAccess) ?? k.targets[0];
    const target = targetById(c, t?.harness ?? "other") as Target;
    try {
      const r = (await call("compile.run", {
        requestId: `extract/${k.id}`,
        utterance: k.utterance,
        target: { agent: target.legacyAgent ?? "other", harness: target.id },
        context: target.surface.repoAccess ? k.context : { ...k.context, repo: undefined },
        answers: {},
      })) as Compiled;
      return [k.id, { specialist: r.intent?.specialist ?? [], workType: r.workType ?? null }] as const;
    } catch (e) {
      console.error(`${k.id}: ${String(e)}`);
      return [k.id, null] as const;
    }
  });
  stop();
  const ok = picks.filter(([, v]) => v !== null);
  writeFileSync(file, `${JSON.stringify({ version: 1, model, cases: Object.fromEntries(ok) }, null, 2)}\n`);
  console.log(`extracted ${ok.length}/${cases.length} with ${model} → ${file}`);
}

/** Held-out rambles: the work type each compile reports, against the accepted readings. */
async function classifyAll(model: string, file: string) {
  const { call, stop } = daemon(model, true);
  const held = (
    JSON.parse(readFileSync(file, "utf8")) as {
      cases: { id: string; utterance: string; stack: string; accept: string[] }[];
    }
  ).cases;
  const got = await pool(held, concurrency, async (h) => {
    const stack = h.stack ? h.stack.split(/,\s*/) : [];
    try {
      const r = (await call("compile.run", {
        requestId: `classify/${h.id}`,
        utterance: h.utterance,
        target: { agent: "claude-code" },
        context: {
          gatheredAt: "2026-12-16T10:00:00.000Z",
          ...(stack.length
            ? {
                repo: {
                  root: "/tmp/x",
                  name: "x",
                  branch: "main",
                  stack,
                  tree: [],
                  recentCommits: [],
                  dirty: [],
                },
              }
            : {}),
        },
        answers: {},
      })) as Compiled;
      return r.workType ?? null;
    } catch {
      return null;
    }
  });
  stop();
  let right = 0;
  held.forEach((h, i) => {
    const w = got[i] ?? null;
    if (w !== null && h.accept.includes(w)) right++;
    else console.log(`${h.id} ${h.accept.join("|")} -> ${w ?? "none"}`);
  });
  console.log(`${file}: top-1 with the model fallback ${right}/${held.length}`);
}

async function generate(model: string): Promise<MatrixOutput[]> {
  const { call, stop } = daemon(model);
  const jobs = cases.flatMap((k) => k.targets.map((t) => ({ k, t })));
  const results = await pool(jobs, concurrency, async ({ k, t }): Promise<MatrixOutput> => {
    const target = targetById(c, t.harness) as Target;
    const context = target.surface.repoAccess ? k.context : { ...k.context, repo: undefined };
    const base = {
      case: k.id,
      harness: t.harness,
      model: t.model ?? null,
      agent: target.legacyAgent ?? "other",
    };
    try {
      const r = (await call("compile.run", {
        requestId: `${k.id}/${t.harness}/${t.model ?? ""}`,
        utterance: k.utterance,
        target: {
          agent: target.legacyAgent ?? "other",
          harness: t.harness,
          ...(t.model ? { model: t.model } : {}),
        },
        context,
      })) as Compiled;
      const question = r.question !== undefined && r.prompt === undefined;
      return {
        ...base,
        profile: r.profile ?? "",
        kind: question ? "question" : "prompt",
        untraced: r.fidelity?.untracedClaims ?? [],
        prompt: (question ? r.question : r.prompt) ?? "",
      };
    } catch (e) {
      return { ...base, profile: "error", kind: "prompt", untraced: [String(e)], prompt: "" };
    }
  });
  stop();
  writeFileSync(out, `${JSON.stringify({ version: 1, outputs: results }, null, 2)}\n`);
  const errors = results.filter((r) => r.profile === "error").length;
  console.log(`generated ${results.length} prompts with ${model} (${errors} errors) → ${out}`);
  return results;
}

// ---------- judging ----------

const DIMENSIONS = [
  ["faithful", "Keeps what the person asked for and their own wording; drops nothing that matters."],
  [
    "specialist",
    "States, or asks the one question about, what a specialist in this kind of work always specifies; does not make those details up.",
  ],
  [
    "harness",
    "Fits the tool: refers to files the way it reads them, and asks only for what it can do (no test runs in a chat tab, no repo paths it cannot open).",
  ],
  [
    "model",
    "Suits the model: its preferred structure, and scope or stopping instructions that its vendor recommends.",
  ],
  ["clean", "No invented facts or numbers, no persona, no 'think step by step', no shouting, no filler."],
] as const;

function judgePrompt(k: MatrixCase, o: MatrixOutput): string {
  const target = targetById(c, o.harness) as Target;
  const model = targetModel(c, target, o.model);
  const work = c.workTypes.find((w) => w.id === k.workType);
  const surface = target.surface;
  const provider = c.providers.find((p) => p.id === model.provider);
  return [
    `What the person said: """${k.utterance}"""`,
    target.surface.repoAccess && k.context.repo
      ? `Repo the tool has open: ${k.context.repo.name} (stack: ${k.context.repo.stack.join(", ")}; files: ${k.context.repo.tree.join(", ")}).`
      : "No repo: the person is talking to a chat or builder.",
    `Tool: ${target.name} (${target.kind}; ${surface.repoAccess ? "can open the repo" : "no repo access"}; ${surface.runsCommands ? "runs commands" : "cannot run commands"}; files referenced as ${surface.fileRefs === "at-mention" ? "@path" : "`path`"}).`,
    `Model: ${model.name} by ${provider?.name ?? model.provider}. Vendor guidance: ${[...(provider?.guidance.structure ?? []), ...(provider?.guidance.scope ?? []), ...(model.guidance ?? [])].map((g) => g.text).join(" ") || "none published"}`,
    `Kind of work: ${work?.name}. A specialist always specifies: ${work?.specify.map((s) => s.label).join("; ")}.`,
    `The prompt Sotto wrote (${o.kind}):\n"""\n${o.prompt}\n"""`,
    `Score each dimension 1 (poor) to 5 (excellent):\n${DIMENSIONS.map(([k, d]) => `- ${k}: ${d}`).join("\n")}`,
    `Reply with JSON only: {"faithful": n, "specialist": n, "harness": n, "model": n, "clean": n, "worst": "one sentence on the biggest problem"}`,
  ].join("\n\n");
}

interface Judged {
  scores: Record<string, number>;
  worst: string;
  cost: number;
}

async function judgeOne(
  model: string,
  k: MatrixCase,
  o: MatrixOutput,
  attempt = 0,
): Promise<Judged | undefined> {
  if (!o.prompt) return undefined;
  try {
    return await judgeOnce(model, k, o);
  } catch {
    // A dropped connection: try once more, then count it as unjudged.
    return attempt === 0 ? judgeOne(model, k, o, 1) : undefined;
  }
}

async function judgeOnce(model: string, k: MatrixCase, o: MatrixOutput): Promise<Judged | undefined> {
  const res = await fetch("https://openrouter.ai/api/v1/chat/completions", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${process.env.OPENROUTER_API_KEY ?? "proxy-injected"}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      model,
      temperature: 0,
      max_tokens: 600,
      reasoning: { enabled: false },
      usage: { include: true },
      response_format: { type: "json_object" },
      messages: [
        {
          role: "system",
          content: "You grade prompts written for AI tools. Be strict and literal. Reply with JSON only.",
        },
        { role: "user", content: judgePrompt(k, o) },
      ],
    }),
  });
  if (!res.ok) return undefined;
  const body = (await res.json()) as {
    choices?: { message: { content: string } }[];
    usage?: { cost?: number };
  };
  const text = body.choices?.[0]?.message.content ?? "";
  try {
    const parsed = JSON.parse(text.slice(text.indexOf("{"), text.lastIndexOf("}") + 1)) as Record<
      string,
      unknown
    >;
    const scores: Record<string, number> = {};
    for (const [d] of DIMENSIONS) scores[d] = Number(parsed[d]) || 0;
    return { scores, worst: String(parsed.worst ?? ""), cost: body.usage?.cost ?? 0 };
  } catch {
    return undefined;
  }
}

async function judgeAll(model: string, outputs: MatrixOutput[]) {
  const byId = new Map(cases.map((k) => [k.id, k]));
  const items = outputs.filter((o) => byId.has(o.case));
  const verdicts = await pool(items, concurrency, (o) => judgeOne(model, byId.get(o.case) as MatrixCase, o));
  const ok = verdicts.filter((v): v is Judged => v !== undefined);
  const cost = ok.reduce((a, v) => a + v.cost, 0);
  console.log(`judged ${ok.length}/${items.length} with ${model}, cost $${cost.toFixed(4)}`);
  for (const [d] of DIMENSIONS)
    console.log(`  ${d.padEnd(11)} ${mean(ok.map((v) => v.scores[d] ?? 0)).toFixed(2)} / 5`);
  console.log(
    `  ${"overall".padEnd(11)} ${mean(ok.map((v) => mean(Object.values(v.scores)))).toFixed(2)} / 5`,
  );
  const byKind = new Map<string, number[]>();
  items.forEach((o, i) => {
    const v = verdicts[i];
    if (!v) return;
    const kind = targetById(c, o.harness)?.kind ?? "?";
    byKind.set(kind, [...(byKind.get(kind) ?? []), mean(Object.values(v.scores))]);
  });
  for (const [kind, xs] of byKind)
    console.log(`  ${kind.padEnd(11)} ${mean(xs).toFixed(2)} / 5 (${xs.length})`);
  // Per work type: faithfulness and specialist depth, the two the specialist suggestions trade off.
  const byWork = new Map<string, { faithful: number[]; specialist: number[] }>();
  items.forEach((o, i) => {
    const v = verdicts[i];
    const w = byId.get(o.case)?.workType;
    if (!v || !w) return;
    const e = byWork.get(w) ?? { faithful: [], specialist: [] };
    e.faithful.push(v.scores.faithful ?? 0);
    e.specialist.push(v.scores.specialist ?? 0);
    byWork.set(w, e);
  });
  console.log("  per work type: faithful / specialist");
  for (const [w, e] of [...byWork].sort((a, b) => a[0].localeCompare(b[0])))
    console.log(
      `    ${w.padEnd(18)} ${mean(e.faithful).toFixed(2)} / ${mean(e.specialist).toFixed(2)} (${e.faithful.length})`,
    );
  writeFileSync(
    out.replace(/\.json$/, ".judged.json"),
    `${JSON.stringify(
      items.map((o, i) => ({
        case: o.case,
        harness: o.harness,
        model: o.model,
        verdict: verdicts[i] ?? null,
      })),
      null,
      2,
    )}\n`,
  );
}

if (gen && extract) {
  await extractAll(gen, extract);
  process.exit(0);
}
if (gen && classify) {
  await classifyAll(gen, classify);
  process.exit(0);
}
const outputs = gen
  ? await generate(gen)
  : (JSON.parse(readFileSync(out, "utf8")) as { outputs: MatrixOutput[] }).outputs;
if (judgeModel) await judgeAll(judgeModel, outputs);
