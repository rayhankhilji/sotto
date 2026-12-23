/**
 * Blind judging for the first-prompt eval. Spends money: run `scripts/openrouter-budget.sh` first.
 *
 *   bun packages/core/evals/firstprompt/judge.ts --pair <a.json|raw> <b.json> --out <file> [--judge <model>]
 *   bun packages/core/evals/firstprompt/judge.ts --rank <a.json> <b.json> ... --out <file> [--judge <model>]
 *   bun packages/core/evals/firstprompt/judge.ts --shape <a.json> --set stages --out <file> [--judge <model>]
 *   options: [--set main|stages|all] [--split dev|heldout|stage|all] [--variant typed|spoken|all] [--concurrency 6]
 *
 * --shape asks one question of each prompt in the stage set: is this the right shape for where the project is?
 *
 * "raw" stands for the person's own first prompt, sent as is. --pair shows the two prompts as A and B in an order
 * drawn at random per item and recorded in the output; --rank shows every run's prompt, shuffled and relabelled.
 * The judge never sees which engine or model wrote what. Fidelity is a hard gate: a prompt that loses or
 * contradicts what the person said, or adds a requirement that changes the request, loses to one that doesn't,
 * whatever else it does. Prompts are never logged.
 */
import { randomInt } from "node:crypto";
import { readFileSync, writeFileSync } from "node:fs";
import {
  type CaseSet,
  contextFor,
  type FirstPromptCase,
  loadCases,
  promptOf,
  type RunFile,
  rawRun,
  VARIANTS,
  type Variant,
} from "./score.ts";

const argv = process.argv.slice(2);
const flag = (name: string) => {
  const i = argv.indexOf(name);
  return i === -1 ? undefined : argv[i + 1];
};
const judge = flag("--judge") ?? "anthropic/claude-opus-5.6";
const out = flag("--out");
const mode = argv.includes("--pair")
  ? "pair"
  : argv.includes("--rank")
    ? "rank"
    : argv.includes("--shape")
      ? "shape"
      : undefined;
const files = argv.filter((a, i) => (a.endsWith(".json") || a === "raw") && argv[i - 1] !== "--out");
if (!mode || !out || files.length < (mode === "shape" ? 1 : 2)) {
  console.error("Usage: judge.ts --pair <a|raw> <b> | --rank <a> <b> ... --out <file> [--judge <model>]");
  process.exit(2);
}
const split = flag("--split") ?? "all";
const variantFlag = flag("--variant") ?? "all";
const cases = loadCases((flag("--set") ?? "main") as CaseSet);
const runs = files.map((f) =>
  f === "raw" ? rawRun(cases) : (JSON.parse(readFileSync(f, "utf8")) as RunFile),
);

const SYSTEM = `You judge prompts written on someone's behalf for their AI tool (a coding agent, possibly driving another app through its tools, or a chat assistant). The person typed or spoke a rough first request in lay words; each candidate is a prompt that would be sent to the tool instead. Judge as the most demanding practitioner of the fields involved.

The question: which prompt would make a top agent produce the better result for what this person actually meant?

Fidelity is a hard gate, checked first for each prompt. A prompt fails fidelity if it drops or contradicts something the person said (a subject, a stated look or feel, a number, a name, a limit, a reference they gave), keeps a detail the person corrected away, or adds a requirement or product decision they did not ask for that would change what gets made. Naming the standard technique, parameter or mental model that delivers what they asked for is not an invention; it is the point. Open choices handed to the tool as choices are fine. The person's own words, sent as is, pass fidelity unless they are self-contradictory.

Then compare on outcome: expert precision (the exact techniques, parameters and failure modes a top practitioner would name), the result the agent would produce, right depth for the request (no padding, nothing generic), and fit for the tool that receives it. Length is not quality. Reply with JSON only.`;

function request(c: FirstPromptCase, variant: Variant): string {
  const ctx = contextFor(c);
  const pick = { repo: ctx.repo, brief: ctx.brief };
  const repo = ctx.repo
    ? `\nProject context the tool had: ${JSON.stringify(pick).slice(0, 6000)}`
    : "\nProject context: no repository; the tool starts in an empty folder.";
  const note = c.harnessNote ? ` (${c.harnessNote})` : "";
  return `What the person ${variant === "spoken" ? "said (raw speech-to-text)" : "typed"}:\n${c[variant]}\n\nReceiving tool: ${c.target.harness}${note}.${repo}`;
}

async function ask(user: string): Promise<Record<string, unknown> | null> {
  for (let attempt = 0; attempt < 3; attempt++) {
    try {
      const res = await fetch("https://openrouter.ai/api/v1/chat/completions", {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          Authorization: `Bearer ${process.env.OPENROUTER_API_KEY ?? "proxy-injected"}`,
        },
        body: JSON.stringify({
          model: judge,
          messages: [
            { role: "system", content: SYSTEM },
            { role: "user", content: user },
          ],
          temperature: 0,
          max_tokens: 3000,
          reasoning: { effort: "low" },
          response_format: { type: "json_object" },
        }),
      });
      if (!res.ok) {
        console.error(`judge ${res.status}`);
        continue;
      }
      const body = (await res.json()) as { choices?: { message?: { content?: string } }[] };
      const m = /\{[\s\S]*\}/.exec(body.choices?.[0]?.message?.content ?? "");
      if (m) return JSON.parse(m[0]);
    } catch (e) {
      console.error(`judge error ${String(e).slice(0, 80)}`);
    }
  }
  return null;
}

type Item = { c: FirstPromptCase; variant: Variant };
const items: Item[] = cases
  .filter((c) => split === "all" || c.split === split)
  .flatMap((c) =>
    VARIANTS.filter((v) => variantFlag === "all" || v === variantFlag).map((variant) => ({ c, variant })),
  );

const rec = (run: RunFile, it: Item) =>
  run.records.find((r) => r.id === it.c.id && r.variant === it.variant && r.run === 0);
const pass = (x: unknown) => String(x).toLowerCase() !== "fail";

const results: Record<string, unknown>[] = [];
const queue = [...items];
async function worker() {
  for (;;) {
    const it = queue.shift();
    if (!it) return;
    if (mode === "shape") {
      const p = promptOf(rec(runs[0] as RunFile, it));
      if (p === null) continue;
      const user = `${request(it.c, it.variant)}\n\nPrompt:\n<<<\n${p}\n>>>\n\nOne question only: is this the right shape of prompt for where this project is (nothing built yet, a fresh scaffold, or an existing codebase)? A prompt for an empty folder should plan first: decide the stack, lay out the architecture and milestones from a first vertical slice, and set up the checks. A prompt for an existing codebase should extend the systems that are there by their real paths and use the project's own checks, without re-deciding the stack or re-scaffolding. A scaffold sits between. JSON: {"rightShape": "yes" or "no", "reason": "one sentence"}`;
      const v = await ask(user);
      results.push({
        id: it.c.id,
        variant: it.variant,
        stage: it.c.stage,
        rightShape: v?.rightShape,
        reason: v?.reason,
      });
      continue;
    }
    if (mode === "pair") {
      const a = promptOf(rec(runs[0] as RunFile, it));
      const b = promptOf(rec(runs[1] as RunFile, it));
      if (a === null || b === null) {
        results.push({ id: it.c.id, variant: it.variant, split: it.c.split, skipped: true });
        continue;
      }
      // Random, recorded order: flip means the second file's prompt is shown as A.
      const flip = randomInt(2) === 1;
      const [A, B] = flip ? [b, a] : [a, b];
      const user = `${request(it.c, it.variant)}\n\nPrompt A:\n<<<\n${A}\n>>>\n\nPrompt B:\n<<<\n${B}\n>>>\n\nJSON keys: "fidelityA" ("pass" or "fail"), "fidelityB" ("pass" or "fail"), "fidelityNote" (what failed, or ""), "winner" ("A", "B" or "tie"), "margin" ("slight", "clear" or "decisive"), "reason" (one sentence).`;
      const v = await ask(user);
      if (!v) {
        results.push({ id: it.c.id, variant: it.variant, split: it.c.split, skipped: true });
        continue;
      }
      const toFile = (label: "A" | "B") => ((label === "A") !== flip ? "first" : "second");
      const fa = pass(v.fidelityA);
      const fb = pass(v.fidelityB);
      const fidelity = { [toFile("A")]: fa, [toFile("B")]: fb } as Record<"first" | "second", boolean>;
      let winner = v.winner === "A" || v.winner === "B" ? toFile(v.winner) : "tie";
      // The gate: a prompt that fails fidelity loses to one that passes.
      if (fidelity.first && !fidelity.second) winner = "first";
      if (fidelity.second && !fidelity.first) winner = "second";
      results.push({
        id: it.c.id,
        variant: it.variant,
        split: it.c.split,
        flip,
        fidelity,
        judgeWinner: v.winner,
        winner,
        margin: v.margin,
        fidelityNote: v.fidelityNote,
        reason: v.reason,
      });
    } else {
      const entries = runs
        .map((r, i) => ({ i, p: promptOf(rec(r, it)) }))
        .filter((e): e is { i: number; p: string } => e.p !== null);
      if (entries.length < 2) continue;
      const order = [...entries];
      for (let i = order.length - 1; i > 0; i--) {
        const j = randomInt(i + 1);
        [order[i], order[j]] = [order[j] as (typeof order)[0], order[i] as (typeof order)[0]];
      }
      const labels = order.map((_, k) => String.fromCharCode(65 + k));
      const blocks = order.map((e, k) => `Prompt ${labels[k]}:\n<<<\n${e.p}\n>>>`).join("\n\n");
      const user = `${request(it.c, it.variant)}\n\n${blocks}\n\nFor every prompt give fidelity ("pass" or "fail") and a score from 1 to 10 for how good a result a top agent would produce from it for what the person meant. JSON: {"scores": {"A": {"fidelity": "pass", "score": n}, ...}, "best": "<label>", "reason": "one sentence"}`;
      const v = await ask(user);
      const scores = (v?.scores ?? {}) as Record<string, { fidelity?: string; score?: number }>;
      results.push({
        id: it.c.id,
        variant: it.variant,
        split: it.c.split,
        order: order.map((e) => e.i),
        best: typeof v?.best === "string" ? order[labels.indexOf(v.best)]?.i : undefined,
        scores: Object.fromEntries(order.map((e, k) => [String(e.i), scores[labels[k] as string] ?? null])),
      });
    }
  }
}
await Promise.all(Array.from({ length: Number(flag("--concurrency") ?? 6) }, worker));
writeFileSync(
  out,
  `${JSON.stringify({ mode, judge, files, split, variant: variantFlag, results }, null, 2)}\n`,
);

if (mode === "shape") {
  const rs = results as { stage?: string; rightShape?: string }[];
  for (const st of ["greenfield", "early", "established", "all"]) {
    const sub = rs.filter((r) => st === "all" || r.stage === st);
    if (sub.length)
      console.log(
        `${st.padEnd(12)} right shape ${sub.filter((r) => r.rightShape === "yes").length}/${sub.length}`,
      );
  }
} else if (mode === "pair") {
  const rs = results.filter((r) => !r.skipped) as {
    split: string;
    winner: string;
    fidelity: Record<string, boolean>;
  }[];
  for (const s of ["dev", "heldout", "stage", "all"]) {
    const sub = rs.filter((r) => s === "all" || r.split === s);
    if (!sub.length) continue;
    const n = (w: string) => sub.filter((r) => r.winner === w).length;
    const ff = (k: string) => sub.filter((r) => !r.fidelity[k]).length;
    console.log(
      `${s.padEnd(8)} ${files[1]} wins ${n("second")}, ${files[0]} wins ${n("first")}, ties ${n("tie")} (n=${sub.length}); fidelity fails: ${files[0]} ${ff("first")}, ${files[1]} ${ff("second")}`,
    );
  }
  console.log(`skipped ${results.filter((r) => r.skipped).length}`);
} else {
  const rs = results as {
    split: string;
    best?: number;
    scores: Record<string, { fidelity?: string; score?: number } | null>;
  }[];
  files.forEach((f, i) => {
    const s = rs
      .map((r) => r.scores[String(i)])
      .filter((x): x is { fidelity?: string; score?: number } => Boolean(x));
    const m = s.reduce((a, b) => a + (Number(b.score) || 0), 0) / Math.max(1, s.length);
    const fails = s.filter((x) => !pass(x.fidelity)).length;
    console.log(
      `${f.split("/").pop()}: mean ${m.toFixed(2)}, best ${rs.filter((r) => r.best === i).length}, fidelity fails ${fails} (n=${s.length})`,
    );
  });
}
