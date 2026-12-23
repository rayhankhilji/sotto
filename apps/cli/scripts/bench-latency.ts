/**
 * Latency harness for the compile path: per-stage ms, p50/p95, against real models.
 *
 *   scripts/openrouter-budget.sh && bun apps/cli/scripts/bench-latency.ts \
 *     --models openrouter/anthropic/claude-haiku-5.5,openrouter/google/gemini-3.8-flash --runs 5
 *
 * Options
 *   --models <list>     provider/model specs (default: Haiku 5.5 via OpenRouter)
 *   --runs <n>          compiles per utterance per model (default 3)
 *   --only <ids>        utterances to use (default: pool-hall, pool-hall-followup, platformer-jump)
 *   --variant <name>    rewrite the request body before it leaves (A/B without code changes; see VARIANTS)
 *   --cold-vs-warm <n>  n fresh processes per arm: compile cold, or provider.warm first then compile
 *   --json <path>       also write every sample as JSON
 *   --show              print each compiled prompt (for a quality spot check)
 *
 * Stages: context = gather() on this repository (local, model independent); lexicon = compile start to
 * the intent call; intent = the model call(s) (ttfb = response headers, total = body read); render and
 * fidelity from core's stage callbacks. Keys: OPENROUTER_API_KEY, or "proxy-injected" behind the agent proxy.
 * Every run spends real money: gate it on scripts/openrouter-budget.sh.
 */
import { gather } from "@sotto/context";
import type { CompileRequest, ContextPack, LLM } from "@sotto/contracts";
import { builtinLexicons, compile } from "@sotto/core";
import { createLLM, PROVIDERS, parseModelSpec, resolveSecrets, warmTarget } from "@sotto/providers";

const ROOT = new URL("../../..", import.meta.url).pathname;

interface Example {
  id: string;
  utterance: string;
  agent: CompileRequest["target"]["agent"];
  repo: { name: string; stack: string[] };
  lastAgentTurn: string;
}

interface Call {
  ttfbMs: number;
  totalMs: number;
  status: number;
  usage?: Record<string, unknown>;
}

interface Sample {
  model: string;
  variant: string;
  example: string;
  contextMs: number;
  lexiconMs: number;
  intentTtfbMs: number;
  intentMs: number;
  renderMs: number;
  fidelityMs: number;
  totalMs: number;
  calls: number;
  inputTokens: number;
  outputTokens: number;
  reasoningTokens: number;
  cachedTokens: number;
  cost: number;
  kind: string;
  usage: Record<string, unknown>[];
  prompt?: string;
}

type Body = Record<string, unknown>;

/** Request-body rewrites, applied in the fetch wrapper so a variant can be measured before it is coded. */
const VARIANTS: Record<string, (body: Body) => void> = {
  baseline: () => {},
  "no-reasoning": (b) => {
    delete b.reasoning;
  },
  "reasoning-none": (b) => {
    b.reasoning = { effort: "none" };
  },
  "reasoning-minimal": (b) => {
    b.reasoning = { effort: "minimal" };
  },
  "max-1500": (b) => {
    b.max_tokens = 1500;
  },
  cache: (b) => cacheStablePrefix(b),
  "no-cache": (b) => {
    for (const m of (b.messages ?? []) as { content: unknown }[]) {
      if (Array.isArray(m.content)) m.content = m.content.map((p: { text: string }) => p.text).join("");
    }
  },
  "verbosity-low": (b) => {
    b.verbosity = "low";
  },
};

/** Anthropic-style breakpoints via OpenRouter: system prompt and the last message before the final one. */
function cacheStablePrefix(b: Body): void {
  const messages = b.messages as { role: string; content: unknown }[] | undefined;
  if (!messages || messages.length < 2) return;
  const mark = (m: { content: unknown } | undefined) => {
    if (m && typeof m.content === "string")
      m.content = [{ type: "text", text: m.content, cache_control: { type: "ephemeral" } }];
  };
  mark(messages.at(-2));
}

const args = process.argv.slice(2);
const opt = (name: string) => {
  const i = args.indexOf(`--${name}`);
  return i === -1 ? undefined : args[i + 1];
};
const models = (opt("models") ?? "openrouter/anthropic/claude-haiku-5.5").split(",");
const runs = Number(opt("runs") ?? 3);
const only = (opt("only") ?? "pool-hall,pool-hall-followup,platformer-jump").split(",");
const variant = opt("variant") ?? "baseline";
const show = args.includes("--show");
const rewrite = VARIANTS[variant];
if (!rewrite) throw new Error(`Unknown variant ${variant}. Choose from ${Object.keys(VARIANTS).join(", ")}.`);

const examples = ((await Bun.file(`${ROOT}design/examples/examples.json`).json()) as Example[]).filter((e) =>
  only.includes(e.id),
);

function contextFor(e: Example): ContextPack {
  const pack: ContextPack = {
    gatheredAt: new Date().toISOString(),
    app: { name: "Ghostty", agent: e.agent },
    repo: {
      root: `/Users/sam/code/${e.repo.name}`,
      name: e.repo.name,
      stack: e.repo.stack,
      tree: [],
      recentCommits: [],
      dirty: [],
    },
  };
  if (e.lastAgentTurn) {
    pack.session = {
      agent: e.agent,
      recentTurns: [
        { role: "user", text: "Relight the pool hall scene so the only light is the lamps over the tables." },
        { role: "assistant", text: e.lastAgentTurn },
      ],
    };
  }
  return pack;
}

/** fetch that records headers time, body time and usage per call, and applies the variant. */
function recordingFetch(calls: Call[]) {
  return async (input: string | URL | Request, init?: RequestInit): Promise<Response> => {
    let next = init;
    if (init && typeof init.body === "string") {
      const body = JSON.parse(init.body) as Body;
      rewrite?.(body);
      next = { ...init, body: JSON.stringify(body) };
    }
    const started = performance.now();
    const res = await fetch(input, next);
    const ttfbMs = performance.now() - started;
    const text = await res.text();
    const call: Call = { ttfbMs, totalMs: performance.now() - started, status: res.status };
    try {
      const usage = (JSON.parse(text) as Body).usage;
      if (usage && typeof usage === "object") call.usage = usage as Record<string, unknown>;
    } catch {
      // Not JSON (an error page): the call still counts for timing.
    }
    calls.push(call);
    return new Response(text, { status: res.status, statusText: res.statusText, headers: res.headers });
  };
}

function llmFor(spec: string, calls: Call[]): LLM {
  const { kind, model } = parseModelSpec(spec);
  const apiKey = resolveSecrets(process.env)[kind] ?? (kind === "openrouter" ? "proxy-injected" : undefined);
  return createLLM(
    { kind, model: model ?? PROVIDERS[kind].defaultModel ?? "", ...(apiKey ? { apiKey } : {}) },
    { fetch: recordingFetch(calls) },
  );
}

const num = (v: unknown) => (typeof v === "number" ? v : 0);
const nested = (v: unknown, key: string) => (v && typeof v === "object" ? (v as Body)[key] : undefined);

async function one(spec: string, e: Example, contextMs: number): Promise<Sample> {
  const calls: Call[] = [];
  const llm = llmFor(spec, calls);
  const marks: Record<string, number> = {};
  const t0 = performance.now();
  const result = await compile(
    { utterance: e.utterance, target: { agent: e.agent }, context: contextFor(e) },
    {
      llm,
      lexicons: builtinLexicons(),
      onStage: (stage) => {
        marks[stage] = performance.now();
      },
    },
  );
  const end = performance.now();
  const intentAt = marks.intent ?? t0;
  const renderAt = marks.render ?? marks.question ?? end;
  const fidelityAt = marks.fidelity ?? end;
  const usage = calls.map((c) => c.usage ?? {});
  return {
    model: spec,
    variant,
    example: e.id,
    contextMs,
    lexiconMs: intentAt - t0,
    intentTtfbMs: calls[0]?.ttfbMs ?? 0,
    intentMs: renderAt - intentAt,
    renderMs: marks.render ? fidelityAt - marks.render : 0,
    fidelityMs: marks.fidelity ? end - marks.fidelity : 0,
    totalMs: end - t0 + contextMs,
    calls: calls.length,
    inputTokens: usage.reduce((s, u) => s + num(u.prompt_tokens ?? u.input_tokens), 0),
    outputTokens: usage.reduce((s, u) => s + num(u.completion_tokens ?? u.output_tokens), 0),
    reasoningTokens: usage.reduce(
      (s, u) => s + num(nested(u.completion_tokens_details, "reasoning_tokens")),
      0,
    ),
    cachedTokens: usage.reduce(
      (s, u) => s + num(nested(u.prompt_tokens_details, "cached_tokens") ?? u.cache_read_input_tokens),
      0,
    ),
    cost: usage.reduce((s, u) => s + num(u.cost), 0),
    kind: result.kind,
    usage,
    ...(result.kind === "prompt" ? { prompt: result.prompt } : {}),
  };
}

function pct(values: number[], p: number): number {
  const sorted = [...values].sort((a, b) => a - b);
  if (sorted.length === 0) return 0;
  return sorted[Math.min(sorted.length - 1, Math.ceil((p / 100) * sorted.length) - 1)] ?? 0;
}

const ms = (v: number) => (v < 10 ? v.toFixed(1) : Math.round(v).toString());

function report(samples: Sample[]): void {
  const cols: [string, keyof Sample][] = [
    ["context", "contextMs"],
    ["lexicon", "lexiconMs"],
    ["intent ttfb", "intentTtfbMs"],
    ["intent", "intentMs"],
    ["render", "renderMs"],
    ["fidelity", "fidelityMs"],
    ["total", "totalMs"],
  ];
  console.log(
    `\n| model | variant | n | ${cols.map(([c]) => `${c} p50/p95`).join(" | ")} | out tok | reason tok | cached | $ |`,
  );
  console.log(`|${" --- |".repeat(cols.length + 7)}`);
  for (const model of [...new Set(samples.map((s) => s.model))]) {
    const group = samples.filter((s) => s.model === model);
    const cells = cols.map(([, key]) => {
      const values = group.map((s) => s[key] as number);
      return `${ms(pct(values, 50))} / ${ms(pct(values, 95))}`;
    });
    const avg = (key: keyof Sample) =>
      Math.round(group.reduce((s, x) => s + (x[key] as number), 0) / group.length);
    const cost = group.reduce((s, x) => s + x.cost, 0);
    console.log(
      `| ${model.replace(/^openrouter\//, "")} | ${variant} | ${group.length} | ${cells.join(" | ")} | ${avg("outputTokens")} | ${avg("reasoningTokens")} | ${avg("cachedTokens")} | ${cost.toFixed(4)} |`,
    );
  }
  const extra = samples.filter((s) => s.calls > 1);
  if (extra.length > 0) console.log(`\n${extra.length} compiles needed more than one HTTP call.`);
}

/** Child process for --cold-vs-warm: one compile in a fresh process, optionally warmed first. */
async function child(spec: string, warm: boolean): Promise<void> {
  const e = examples[0];
  if (!e) throw new Error("no example");
  if (warm) {
    const { kind, model } = parseModelSpec(spec);
    await warmTarget({ kind, model: model ?? "" });
    await Bun.sleep(1500); // the user is still talking
  }
  const sample = await one(spec, e, 0);
  process.stdout.write(`${JSON.stringify(sample)}\n`);
}

async function coldVsWarm(n: number): Promise<void> {
  for (const spec of models) {
    const arms: Record<string, Sample[]> = { cold: [], warm: [] };
    for (let i = 0; i < n; i++) {
      for (const arm of ["cold", "warm"] as const) {
        const proc = Bun.spawn(
          [
            "bun",
            import.meta.path,
            "--child",
            arm,
            "--models",
            spec,
            "--only",
            only[0] ?? "pool-hall",
            "--variant",
            variant,
          ],
          { stdout: "pipe", stderr: "inherit", env: process.env },
        );
        const out = await new Response(proc.stdout).text();
        if ((await proc.exited) !== 0) throw new Error(`child failed: ${out}`);
        arms[arm]?.push(JSON.parse(out.trim().split("\n").pop() ?? "{}") as Sample);
      }
    }
    for (const [arm, samples] of Object.entries(arms)) {
      const ttfb = samples.map((s) => s.intentTtfbMs);
      const intent = samples.map((s) => s.intentMs);
      console.log(
        `${spec} ${arm}: intent ttfb p50 ${ms(pct(ttfb, 50))} p95 ${ms(pct(ttfb, 95))}, intent p50 ${ms(pct(intent, 50))} p95 ${ms(pct(intent, 95))} (n=${samples.length})`,
      );
    }
  }
}

const childArm = opt("child");
const coldWarm = opt("cold-vs-warm");
if (childArm) {
  await child(models[0] ?? "", childArm === "warm");
} else if (coldWarm) {
  await coldVsWarm(Number(coldWarm));
} else {
  const samples: Sample[] = [];
  for (const spec of models) {
    for (let r = 0; r < runs; r++) {
      for (const e of examples) {
        const g0 = performance.now();
        await gather({ cwd: ROOT, config: { readSessions: true, readGitHub: false } });
        const contextMs = performance.now() - g0;
        const s = await one(spec, e, contextMs);
        samples.push(s);
        process.stderr.write(
          `${spec} ${e.id} #${r + 1}: ${Math.round(s.totalMs)} ms (${s.outputTokens} out, ${s.reasoningTokens} reasoning)\n`,
        );
        if (show && s.prompt) console.log(`\n--- ${spec} ${e.id}\n${s.prompt}\n`);
      }
    }
  }
  report(samples);
  const out = opt("json");
  if (out) await Bun.write(out, JSON.stringify(samples, null, 2));
}
