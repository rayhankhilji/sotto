/**
 * Live first-prompt eval: every case's typed and spoken form through a `sotto daemon` binary with a real compile
 * model (compile.run, no clarifying questions), timing the first `compile.partial` preview and the result as the
 * app sees them. Spends money: run `scripts/openrouter-budget.sh` first. Never part of `bun test`. Prompts go to
 * the output file only, never the log.
 *
 *   bun packages/core/evals/firstprompt/live.ts --bin <sotto> --model openrouter/<vendor>/<model> --out <file> \
 *     [--set main|stages|all] [--split dev|heldout|stage|all] [--variant typed|spoken|all] [--only id,id]
 *     [--concurrency 4] [--repeat 1] [--no-context]
 *
 * --set stages runs the stage set: each case once per project pack, ids `<case>@<stage>`.
 * --no-context compiles every case as if from an empty folder (no repository), as build.ts needs.
 */
import { spawn } from "node:child_process";
import { mkdirSync, mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { createInterface } from "node:readline";
import {
  type CaseSet,
  contextFor,
  type FirstPromptCase,
  loadCases,
  type RunRecord,
  VARIANTS,
  type Variant,
} from "./score.ts";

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
    "Usage: live.ts --bin <sotto> --model <provider/model> --out <file> [--split dev|heldout|all]",
  );
  process.exit(2);
}
const only = flag("--only")?.split(",");
const split = flag("--split") ?? "all";
const variantFlag = flag("--variant") ?? "all";
const concurrency = Number(flag("--concurrency") ?? 4) || 4;
const repeat = Number(flag("--repeat") ?? 1) || 1;
const noContext = process.argv.includes("--no-context");

interface Pending {
  resolve: (v: unknown) => void;
  reject: (e: Error) => void;
}

function daemon(binPath: string, compileModel: string) {
  const home = mkdtempSync(join(tmpdir(), "sotto-firstprompt-"));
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
    let msg: {
      id?: number;
      method?: string;
      params?: { requestId?: string };
      result?: unknown;
      error?: { message: string };
    };
    try {
      msg = JSON.parse(line);
    } catch {
      return;
    }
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

const cases = loadCases((flag("--set") ?? "main") as CaseSet).filter(
  (c) => (split === "all" || c.split === split) && (!only || only.includes(c.id)),
);
const variants = VARIANTS.filter((v) => variantFlag === "all" || v === variantFlag);
const d = daemon(bin, model);
await d.call("sotto.hello", { client: "firstprompt-eval", version: "1" });
type Job = { c: FirstPromptCase; variant: Variant; run: number };
const jobs: Job[] = [];
for (let run = 0; run < repeat; run++)
  for (const c of cases) for (const variant of variants) jobs.push({ c, variant, run });

const records = await pool(jobs, concurrency, async ({ c, variant, run }): Promise<RunRecord> => {
  const requestId = `${c.id}/${variant}/${run}`;
  const started = performance.now();
  try {
    // A provider.warm on key-down, as the app does, so the first byte isn't paying for TLS. Older builds may lack it.
    await d.call("provider.warm", { target: c.target }).catch(() => undefined);
    const t0 = performance.now();
    const result = (await d.call("compile.run", {
      requestId,
      utterance: c[variant],
      target: c.target,
      context: noContext ? { gatheredAt: "2026-12-23T10:00:00.000Z" } : contextFor(c),
    })) as Record<string, unknown>;
    const first = d.firstPartial.get(requestId);
    return {
      id: c.id,
      variant,
      run,
      result,
      firstPreviewMs: first === undefined ? null : Math.round(first - t0),
      totalMs: Math.round(performance.now() - t0),
      previews: d.partials.get(requestId) ?? 0,
    };
  } catch (e) {
    return {
      id: c.id,
      variant,
      run,
      error: String(e).slice(0, 400),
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
for (const e of errors) console.log(`  ${e.id}/${e.variant}: ${e.error?.slice(0, 160)}`);
