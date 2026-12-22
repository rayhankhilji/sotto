/**
 * Blind judging for the polymath eval. Spends money: run `scripts/openrouter-budget.sh` first.
 *
 *   bun packages/core/evals/polymath/judge.ts --pair <before.json> <after.json> --judge <openrouter model> --out <file>
 *   bun packages/core/evals/polymath/judge.ts --rank <a.json> <b.json> ... --judge <openrouter model> --out <file>
 *
 * --pair: for each case both prompts are shown as A and B in a random order (seeded per case, recorded), and the
 * judge picks a winner per dimension and overall. --rank: every run's prompt for a case, shuffled and labelled,
 * scored 1-10 per dimension. The judge never sees which engine or model wrote what. Prompts are never logged.
 */
import { readFileSync, writeFileSync } from "node:fs";
import { contextFor, loadPolymath, type PolymathCase, type PolymathDraft, type RunFile } from "./score.ts";

const argv = process.argv.slice(2);
const flag = (name: string) => {
  const i = argv.indexOf(name);
  return i === -1 ? undefined : argv[i + 1];
};
const judge = flag("--judge") ?? "openai/gpt-6.3-astra";
const out = flag("--out");
const mode = argv.includes("--pair") ? "pair" : argv.includes("--rank") ? "rank" : undefined;
const files = argv.filter((a, i) => a.endsWith(".json") && argv[i - 1] !== "--out");
if (!mode || !out || files.length < 2) {
  console.error("Usage: judge.ts --pair <before> <after> | --rank <a> <b> ... --judge <model> --out <file>");
  process.exit(2);
}
const runs = files.map((f) => JSON.parse(readFileSync(f, "utf8")) as RunFile);
const { cases, drafts } = loadPolymath();

/** Deterministic per-case coin, so a rerun shows the same order. */
function seeded(id: string): number {
  let h = 2166136261;
  for (const ch of id) h = Math.imul(h ^ ch.charCodeAt(0), 16777619);
  return (h >>> 0) / 4294967296;
}

function shuffle<T>(xs: T[], seed: string): T[] {
  const a = [...xs];
  let s = seeded(seed);
  for (let i = a.length - 1; i > 0; i--) {
    s = seeded(`${seed}:${i}:${s}`);
    const j = Math.floor(s * (i + 1));
    [a[i], a[j]] = [a[j] as T, a[i] as T];
  }
  return a;
}

/** What the judge needs of the context to check "uses real paths, gates and conventions; invents none". */
function contextSummary(c: { fixture?: string; context?: Record<string, unknown> }): string {
  const ctx = contextFor(c);
  const keep = ["repo", "code", "github", "session", "brief", "memory", "research", "changes"];
  const picked = Object.fromEntries(Object.entries(ctx).filter(([k]) => keep.includes(k)));
  const text = JSON.stringify(picked);
  return text.length > 9000 ? `${text.slice(0, 9000)}…` : text;
}

const RUBRIC = `Score each prompt on:
- understood: it understood what the speaker actually meant and wants (intent, priorities, constraints).
- precision: expert precision; the exact terms and mental model a top practitioner of the relevant fields would use, replacing lay wording.
- result: the AI tool receiving it would produce a better result (clear outcome, right depth for the request, concrete, nothing generic or padded, checks that matter).
- fidelity: nothing the speaker said is lost (names, numbers, files, limits) and nothing is invented as a requirement or as a project fact (paths, gates, conventions not in the context).
- context: uses the real project context it was given (files, failing checks, conventions, gate commands, what was already tried) where it matters, and invents none. Score 5 when there is no context to use.`;

async function ask(system: string, user: string): Promise<Record<string, unknown> | null> {
  for (let attempt = 0; attempt < 2; attempt++) {
    const res = await fetch("https://openrouter.ai/api/v1/chat/completions", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${process.env.OPENROUTER_API_KEY ?? "proxy-injected"}`,
      },
      body: JSON.stringify({
        model: judge,
        messages: [
          { role: "system", content: system },
          { role: "user", content: user },
        ],
        temperature: 0,
        max_tokens: 1500,
        reasoning: { effort: "low" },
        response_format: { type: "json_object" },
      }),
    });
    if (!res.ok) {
      console.error(`judge ${res.status}`);
      continue;
    }
    const body = (await res.json()) as { choices?: { message?: { content?: string } }[] };
    const text = body.choices?.[0]?.message?.content ?? "";
    const m = /\{[\s\S]*\}/.exec(text);
    if (!m) continue;
    try {
      return JSON.parse(m[0]);
    } catch {}
  }
  return null;
}

type Item = { id: string; request: string; kind: "ramble" | "draft"; ctx: string; tier?: string };

function items(): Item[] {
  const out: Item[] = [];
  for (const c of cases as PolymathCase[])
    out.push({
      id: c.id,
      kind: "ramble",
      request: c.utterance,
      ctx: contextSummary(c),
      tier: c.tier + (c.mode === "followup" ? " (follow-up to the agent's last turn)" : ""),
    });
  for (const d of drafts as PolymathDraft[])
    out.push({ id: d.id, kind: "draft", request: d.text, ctx: contextSummary(d) });
  return out;
}

function promptOf(run: RunFile, id: string, kind: string): string | null {
  const r = run.records.find((x) => x.id === id && x.kind === kind && x.run === 0);
  if (!r || r.error || !r.result) return null;
  if (r.result.kind === "question") return `(asked a clarifying question instead: ${r.result.question})`;
  if (r.result.kind === "suggestion" && r.result.worth !== true) return "(offered no rewrite)";
  return String(r.result.prompt ?? "");
}

const SYSTEM = `You are evaluating prompts that a tool wrote on someone's behalf for their AI agent (a coding agent, chat assistant or app builder). The person spoke or typed a rough request; each prompt is a candidate rewrite. Judge as a demanding senior practitioner of the fields involved. Prefer the prompt that would get the person the best result from their agent. Length is not quality: a small fix deserves a few tight lines, a kickoff deserves a full brief. Reply with JSON only.`;

const results: unknown[] = [];
const all = items();
const queue = [...all];
async function worker() {
  for (;;) {
    const it = queue.shift();
    if (!it) return;
    if (mode === "pair") {
      const [before, after] = [
        promptOf(runs[0] as RunFile, it.id, it.kind),
        promptOf(runs[1] as RunFile, it.id, it.kind),
      ];
      if (before === null || after === null) continue;
      const flip = seeded(it.id) < 0.5;
      const [A, B] = flip ? [after, before] : [before, after];
      const user = `Request (${it.kind === "draft" ? "typed draft" : `spoken ramble, ${it.tier}`}):\n${it.request}\n\nContext the tool had (JSON):\n${it.ctx}\n\nPrompt A:\n<<<\n${A}\n>>>\n\nPrompt B:\n<<<\n${B}\n>>>\n\n${RUBRIC}\n\nFor each dimension say which is better: "A", "B" or "tie". Then "overall" (A, B or tie) and "reason" (one sentence). JSON keys: understood, precision, result, fidelity, context, overall, reason.`;
      const v = await ask(SYSTEM, user);
      if (!v) continue;
      const map = (x: unknown) => (x === "tie" ? "tie" : (x === "A") !== flip ? "before" : "after");
      results.push({
        id: it.id,
        kind: it.kind,
        flip,
        verdict: Object.fromEntries(
          ["understood", "precision", "result", "fidelity", "context", "overall"].map((k) => [k, map(v[k])]),
        ),
        reason: v.reason,
      });
    } else {
      const entries = runs
        .map((r, i) => ({ i, p: promptOf(r, it.id, it.kind) }))
        .filter((e): e is { i: number; p: string } => e.p !== null);
      if (entries.length < 2) continue;
      const order = shuffle(entries, it.id);
      const labels = order.map((_, k) => String.fromCharCode(65 + k));
      const blocks = order.map((e, k) => `Prompt ${labels[k]}:\n<<<\n${e.p}\n>>>`).join("\n\n");
      const user = `Request (${it.kind === "draft" ? "typed draft" : `spoken ramble, ${it.tier}`}):\n${it.request}\n\nContext the tool had (JSON):\n${it.ctx}\n\n${blocks}\n\n${RUBRIC}\n\nScore every prompt 1-10 on each dimension and overall. JSON: {"scores": {"A": {"understood": n, "precision": n, "result": n, "fidelity": n, "context": n, "overall": n}, ...}}`;
      const v = await ask(SYSTEM, user);
      const scores = (v?.scores ?? {}) as Record<string, Record<string, number>>;
      results.push({
        id: it.id,
        kind: it.kind,
        scores: Object.fromEntries(order.map((e, k) => [String(e.i), scores[labels[k] as string] ?? null])),
      });
    }
  }
}
await Promise.all(Array.from({ length: Number(flag("--concurrency") ?? 4) }, worker));
writeFileSync(out, `${JSON.stringify({ mode, judge, files, results }, null, 2)}\n`);

if (mode === "pair") {
  const rs = results as { kind: string; verdict: Record<string, string> }[];
  for (const k of ["overall", "understood", "precision", "result", "fidelity", "context"]) {
    const c = { after: 0, before: 0, tie: 0 };
    for (const r of rs) c[r.verdict[k] as keyof typeof c]++;
    console.log(`${k.padEnd(11)} after ${c.after}  before ${c.before}  tie ${c.tie}  (n=${rs.length})`);
  }
} else {
  const rs = results as { scores: Record<string, Record<string, number> | null> }[];
  files.forEach((f, i) => {
    const s = rs.map((r) => r.scores[String(i)]).filter((x): x is Record<string, number> => Boolean(x));
    const m = (k: string) =>
      (s.reduce((a, b) => a + (Number(b[k]) || 0), 0) / Math.max(1, s.length)).toFixed(2);
    console.log(
      `${f.split("/").pop()}: overall ${m("overall")} understood ${m("understood")} precision ${m("precision")} result ${m("result")} fidelity ${m("fidelity")} context ${m("context")} (n=${s.length})`,
    );
  });
}
