/**
 * Live polymath eval: run every case through a `sotto daemon` binary with a real compile model, timing the first
 * `compile.partial` preview and the final result as the app sees them. Spends money: run
 * `scripts/openrouter-budget.sh` first. Never part of `bun test`. Prompts go to the output file only, never the log.
 *
 *   bun packages/core/evals/polymath/live.ts --bin <path/to/sotto> --model openrouter/<vendor>/<model> \
 *     --out <file.json> [--only id,id] [--set rambles|drafts|all] [--concurrency 3] [--repeat 1]
 *
 * Rambles go through compile.run (answering no questions, as the eval wants a prompt); drafts through
 * prompt.suggest. An old binary without prompt.suggest just records the error for drafts.
 */
import { spawn } from "node:child_process";
import { mkdirSync, mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { createInterface } from "node:readline";
import { contextFor, loadPolymath, type PolymathCase, type PolymathDraft, type RunRecord } from "./score.ts";

const argv = process.argv.slice(2);
const flag = (name: string) => {
  const i = argv.indexOf(name);
  return i === -1 ? undefined : argv[i + 1];
};
const bin = flag("--bin");
const model = flag("--model");
const out = flag("--out");
if (!bin || !model || !out) {
  console.error(
    "Usage: live.ts --bin <sotto> --model <provider/model> --out <file> [--only ids] [--set rambles|drafts|all]",
  );
  process.exit(2);
}
const only = flag("--only")?.split(",");
const set = flag("--set") ?? "all";
const concurrency = Number(flag("--concurrency") ?? 3) || 3;
const repeat = Number(flag("--repeat") ?? 1) || 1;

interface Pending {
  resolve: (v: unknown) => void;
  reject: (e: Error) => void;
}

function daemon(binPath: string, compileModel: string) {
  const home = mkdtempSync(join(tmpdir(), "sotto-polymath-"));
  mkdirSync(join(home, "sotto"), { recursive: true });
  const agents = Object.fromEntries(
    ["claude-code", "codex", "cursor", "gemini-cli", "other"].map((a) => [a, { askQuestion: false }]),
  );
  writeFileSync(
    join(home, "sotto", "config.json"),
    JSON.stringify({ compileModel, readSessions: false, readGitHub: false, agents }),
  );
  const child = spawn(binPath, ["daemon"], {
    env: {
      ...process.env,
      XDG_CONFIG_HOME: home,
      SOTTO_CONFIG_DIR: join(home, "sotto"),
      OPENROUTER_API_KEY: process.env.OPENROUTER_API_KEY ?? "proxy-injected",
    },
    stdio: ["pipe", "pipe", "ignore"],
  });
  const pending = new Map<number, Pending>();
  const firstPartial = new Map<string, number>();
  const partials = new Map<string, number>();
  createInterface({ input: child.stdout }).on("line", (line) => {
    const msg = JSON.parse(line) as {
      id?: number;
      method?: string;
      params?: { requestId?: string };
      result?: unknown;
      error?: { message: string };
    };
    if (msg.method === "compile.partial" && msg.params?.requestId) {
      const id = msg.params.requestId;
      if (!firstPartial.has(id)) firstPartial.set(id, performance.now());
      partials.set(id, (partials.get(id) ?? 0) + 1);
      return;
    }
    if (typeof msg.id !== "number") return;
    const p = pending.get(msg.id);
    pending.delete(msg.id);
    if (msg.error) p?.reject(new Error(msg.error.message));
    else p?.resolve(msg.result);
  });
  let n = 0;
  const call = (method: string, params: unknown) =>
    new Promise<unknown>((resolve, reject) => {
      const id = ++n;
      pending.set(id, { resolve, reject });
      child.stdin.write(`${JSON.stringify({ jsonrpc: "2.0", id, method, params })}\n`);
    });
  return { call, firstPartial, partials, stop: () => child.stdin.end() };
}

async function pool<T, R>(items: T[], k: number, f: (x: T) => Promise<R>): Promise<R[]> {
  const results: R[] = new Array(items.length);
  let next = 0;
  await Promise.all(
    Array.from({ length: k }, async () => {
      while (next < items.length) {
        const i = next++;
        results[i] = await f(items[i] as T);
      }
    }),
  );
  return results;
}

const { cases, drafts } = loadPolymath();
const d = daemon(bin, model);
await d.call("sotto.hello", { client: "polymath-eval", version: "1" });
type Job =
  { kind: "ramble"; c: PolymathCase; run: number } | { kind: "draft"; c: PolymathDraft; run: number };
const jobs: Job[] = [];
for (let run = 0; run < repeat; run++) {
  if (set !== "drafts")
    for (const c of cases) if (!only || only.includes(c.id)) jobs.push({ kind: "ramble", c, run });
  if (set !== "rambles")
    for (const c of drafts) if (!only || only.includes(c.id)) jobs.push({ kind: "draft", c, run });
}
const records = await pool(jobs, concurrency, async (job): Promise<RunRecord> => {
  const requestId = `${job.kind}/${job.c.id}/${job.run}`;
  const started = performance.now();
  try {
    if (job.kind === "ramble") {
      // A provider.warm on "key-down", as the app does, so the first byte isn't paying for TLS.
      await d.call("provider.warm", { target: job.c.target });
      const t0 = performance.now();
      const r = (await d.call("compile.run", {
        requestId,
        utterance: job.c.utterance,
        target: job.c.target,
        context: contextFor(job.c),
        ...(job.c.mode ? { mode: job.c.mode } : {}),
      })) as Record<string, unknown>;
      const first = d.firstPartial.get(requestId);
      return {
        id: job.c.id,
        kind: "ramble",
        run: job.run,
        result: r,
        firstPreviewMs: first === undefined ? null : Math.round(first - t0),
        totalMs: Math.round(performance.now() - t0),
        previews: d.partials.get(requestId) ?? 0,
      };
    }
    const t0 = performance.now();
    const r = (await d.call("prompt.suggest", {
      requestId,
      text: job.c.text,
      target: job.c.target,
      context: contextFor(job.c),
    })) as Record<string, unknown>;
    const first = d.firstPartial.get(requestId);
    return {
      id: job.c.id,
      kind: "draft",
      run: job.run,
      result: r,
      firstPreviewMs: first === undefined ? null : Math.round(first - t0),
      totalMs: Math.round(performance.now() - t0),
      previews: d.partials.get(requestId) ?? 0,
    };
  } catch (e) {
    return {
      id: job.c.id,
      kind: job.kind,
      run: job.run,
      error: String(e),
      firstPreviewMs: null,
      totalMs: Math.round(performance.now() - started),
      previews: 0,
    };
  }
});
d.stop();
writeFileSync(
  out,
  `${JSON.stringify({ version: 1, model, bin, at: new Date().toISOString(), records }, null, 2)}\n`,
);
const errors = records.filter((r) => r.error);
console.log(`${records.length - errors.length}/${records.length} ok with ${model} → ${out}`);
for (const e of errors) console.log(`  ${e.id}: ${e.error?.slice(0, 160)}`);
