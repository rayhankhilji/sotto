/**
 * Produces design/examples/examples.json: the real compiler outputs shown on the site (rayhankhilji/sotto-app,
 * which copies this file in with its sync script) and in the design/app mockups.
 *
 * Everything runs through @sotto/core: lexicon retrieval, the ambiguity gate, the deterministic render
 * for every target, retarget and the fidelity check. The one model call per example is recorded in
 * intents.json (with the model, the core commit and the date under "_meta"), so the outputs can be replayed
 * offline without calling a model. examples.json is a pinned snapshot: regenerate it deliberately (and sync
 * the site) when core changes, not on every commit.
 *
 *   bun design/examples/examples.ts --live openrouter/anthropic/claude-sonnet-5.5
 *                                     call the model for real, record its replies, write examples.json
 *   … --live <model> --only pool-hall,platformer-jump   re-record just those examples
 *   bun design/examples/examples.ts     replay intents.json and write examples.json
 *   bun design/examples/examples.ts --check   exit 1 if today's core renders the recorded replies differently
 *   bun design/examples/examples.ts --print   show the user message core sends for each example
 */
import type {
  AgentKind,
  CompileRequest,
  ContextPack,
  LLM,
  LLMRequest,
  Target,
} from "../../packages/contracts/src/index.ts";
import { builtinLexicons, compile, retarget } from "../../packages/core/src/index.ts";
import { createLLM, PROVIDERS, parseModelSpec } from "../../packages/providers/src/index.ts";
import type { Example, ExampleRender } from "./types.ts";

const NOW = "2026-12-15T14:32:00.000Z";

function repo(name: string, stack: string[]) {
  return { root: `/Users/sam/code/${name}`, name, stack, tree: [], recentCommits: [], dirty: [] };
}

interface Source {
  id: string;
  title: string;
  utterance: string;
  context: ContextPack;
}

const SOURCES: Source[] = [
  {
    id: "pool-hall",
    title: "Pool hall lighting",
    utterance:
      "ok so the pool hall scene, the lighting's all wrong, it's kind of flat? I want it like those late night pool halls where the only light is the lamps over the tables and everything else just falls off into dark, bit smoky so you can see the beams of light coming down, and the felt should kind of glow green under the lamps. um and it has to run smooth on my laptop",
    context: {
      app: { name: "Ghostty", agent: "claude-code" },
      repo: repo("pool-hall", ["three.js", "vite", "typescript"]),
      gatheredAt: NOW,
    },
  },
  {
    id: "pool-hall-followup",
    title: "Still too bright",
    utterance:
      "no it's still way too bright, the back walls are all lit up, I want the corners basically black, keep the lamps exactly how they are though",
    context: {
      app: { name: "Ghostty", agent: "claude-code" },
      repo: repo("pool-hall", ["three.js", "vite", "typescript"]),
      session: {
        agent: "claude-code",
        recentTurns: [
          {
            role: "user",
            text: "Relight the pool hall scene so the only light is the lamps over the tables.",
          },
          {
            role: "assistant",
            text: "I replaced the hemisphere light with one SpotLight per table lamp (angle 0.5, penumbra 0.4, decay 2) and added shadow maps. I kept the AmbientLight at 0.6 so the room isn't pitch black. Run npm run dev to see it.",
          },
        ],
      },
      gatheredAt: NOW,
    },
  },
  {
    id: "platformer-jump",
    title: "Platformer jump",
    utterance:
      "the jump feels bad, I keep missing my jump right at the edge of a platform, like I press it and nothing happens, and it's floaty, I want it snappy like Celeste",
    context: {
      app: { name: "Cursor", agent: "cursor" },
      repo: repo("moss-runner", ["phaser", "typescript", "vite"]),
      gatheredAt: NOW,
    },
  },
  {
    id: "share-question",
    title: "Share a list",
    utterance: "let people share a list with someone else",
    context: {
      app: { name: "Terminal", agent: "codex" },
      repo: repo("listkeeper", ["next", "typescript", "postgres"]),
      gatheredAt: NOW,
    },
  },
];

export const TARGETS: { agent: AgentKind; target: Target }[] = [
  { agent: "claude-code", target: { agent: "claude-code", model: "claude-opus-5-5" } },
  { agent: "codex", target: { agent: "codex", model: "gpt-6.3-astra" } },
  { agent: "cursor", target: { agent: "cursor" } },
  { agent: "gemini-cli", target: { agent: "gemini-cli" } },
];

function first<T>(items: readonly T[]): T {
  const item = items[0];
  if (item === undefined) throw new Error("expected at least one item");
  return item;
}

async function printUserMessages(): Promise<void> {
  const lexicons = builtinLexicons();
  const primary = first(TARGETS).target;
  for (const s of SOURCES) {
    let printed = false;
    const printer: LLM = {
      id: "print/print",
      async complete(r: LLMRequest) {
        console.log(`\n===== ${s.id}\n${r.messages.at(-1)?.content ?? ""}`);
        printed = true;
        throw new Error("printed");
      },
    };
    // Core wraps provider errors, so the stop signal comes back as a CompileError; only rethrow real failures.
    await compile(
      { utterance: s.utterance, target: primary, context: s.context },
      { llm: printer, lexicons },
    ).catch((e: unknown) => {
      if (!printed) throw e;
    });
  }
}

const ROOT = new URL("../..", import.meta.url).pathname;
export const INTENTS_FILE = new URL("./intents.json", import.meta.url);

/** Who produced the recorded replies. Shown on the site next to the demo. */
export interface IntentsMeta {
  model: string;
  label: string;
  /** Last commit that touched packages/core or packages/contracts when the replies were last recorded. */
  coreCommit: string;
  /** The same, per example, when examples were re-recorded at different times (--only). */
  recordedAt?: Record<string, string>;
  generatedAt: string;
}

export async function readIntents(): Promise<{ meta: IntentsMeta; replies: Record<string, unknown> }> {
  const raw: unknown = await Bun.file(INTENTS_FILE).json();
  if (typeof raw !== "object" || raw === null) throw new Error("intents.json must be an object");
  const { _meta, ...replies } = raw as Record<string, unknown>;
  const m = _meta as Partial<IntentsMeta> | undefined;
  if (!m?.model || !m.label || !m.coreCommit || !m.generatedAt) throw new Error("intents.json needs _meta");
  return { meta: m as IntentsMeta, replies };
}

/** A model that always answers with the recorded reply for one example. */
function replay(id: string, reply: unknown): LLM {
  return {
    id,
    async complete() {
      return { text: JSON.stringify(reply), ms: 0 };
    },
  };
}

/**
 * Calls a real model once per example and records exactly what it returned. With `only`, re-records just
 * those examples and keeps the other replies, so a core change that breaks one example costs one call.
 */
async function recordLive(spec: string, only?: string[]): Promise<void> {
  // The team's OpenRouter budget is capped; the script exits non-zero once spend reaches the stop line.
  const budget = Bun.spawnSync(["bash", `${ROOT}scripts/openrouter-budget.sh`], {
    stdout: "inherit",
    stderr: "inherit",
  });
  if (budget.exitCode !== 0) throw new Error("OpenRouter budget check failed; not calling a model");
  const { kind, model } = parseModelSpec(spec);
  const provider = PROVIDERS[kind];
  const chosen = model ?? provider.defaultModel;
  if (!chosen) throw new Error(`${spec}: name a model`);
  const apiKey = provider.envKey ? process.env[provider.envKey] : undefined;
  const live = createLLM({ kind, model: chosen, ...(apiKey ? { apiKey } : {}) });
  const lexicons = builtinLexicons();
  const primary = first(TARGETS).target;
  const previous = only ? await readIntents() : undefined;
  const replies: Record<string, unknown> = { ...previous?.replies };
  for (const s of SOURCES) {
    if (only && !only.includes(s.id)) continue;
    const recorder: LLM = {
      id: live.id,
      async complete(r: LLMRequest) {
        const res = await live.complete(r);
        replies[s.id] = JSON.parse(res.text);
        return res;
      },
    };
    const result = await compile(
      { utterance: s.utterance, target: primary, context: s.context, learn: true },
      {
        llm: recorder,
        lexicons,
      },
    );
    console.log(`${s.id}: ${result.kind}`);
  }
  const coreCommit = (
    await Bun.$`git log -1 --format=%h -- packages/core packages/contracts`.cwd(ROOT).text()
  ).trim();
  const label = provider.models.find((m) => m.id === chosen)?.label ?? chosen;
  const recordedAt: Record<string, string> = {};
  for (const s of SOURCES) {
    recordedAt[s.id] =
      !only || only.includes(s.id)
        ? coreCommit
        : (previous?.meta.recordedAt?.[s.id] ?? previous?.meta.coreCommit ?? "");
  }
  if (previous && previous.meta.model !== `${kind}/${chosen}`) {
    throw new Error(`--only must use the model the other replies came from (${previous.meta.model})`);
  }
  const meta: IntentsMeta = {
    model: `${kind}/${chosen}`,
    label,
    coreCommit,
    recordedAt,
    generatedAt: new Date().toISOString(),
  };
  await Bun.write(INTENTS_FILE, `${JSON.stringify({ _meta: meta, ...replies }, null, 2)}\n`);
  console.log(`recorded replies from ${meta.model} at core ${coreCommit}`);
}

/** Runs every source through the real compiler, replaying its one model call from intents.json. */
export async function generateExamples(): Promise<Example[]> {
  const lexicons = builtinLexicons();
  const primary = first(TARGETS).target;
  const { meta, replies } = await readIntents();
  const out: Example[] = [];
  for (const s of SOURCES) {
    const reply = replies[s.id];
    if (reply === undefined) throw new Error(`intents.json has no reply for ${s.id}; run with --live`);
    const llm = replay(meta.model, reply);
    const stages: string[] = [];
    const request: CompileRequest = {
      utterance: s.utterance,
      target: primary,
      context: s.context,
      learn: true,
    };
    const result = await compile(request, { llm, lexicons, onStage: (stage) => stages.push(stage) });
    const base = {
      id: s.id,
      title: s.title,
      utterance: s.utterance,
      agent: s.context.app?.agent ?? "other",
      repo: { name: s.context.repo?.name ?? "", stack: s.context.repo?.stack ?? [] },
      lastAgentTurn: s.context.session?.recentTurns.findLast((t) => t.role === "assistant")?.text ?? "",
      stages,
    };
    if (result.kind === "question") {
      out.push({
        ...base,
        kind: "question",
        question: { question: result.question, options: result.options, why: result.why },
      });
      continue;
    }
    const renders: Record<string, ExampleRender> = {};
    for (const { agent, target } of TARGETS) {
      const r = retarget(result, { ...request, target }, { lexicons });
      renders[agent] = { prompt: r.prompt, profile: r.profile, fidelity: r.fidelity };
    }
    out.push({ ...base, kind: "prompt", renders, terms: result.terms, intent: result.intent });
  }
  return out;
}

export const EXAMPLES_FILE = new URL("./examples.json", import.meta.url);
export const serialize = (examples: Example[]): string => `${JSON.stringify(examples, null, 2)}\n`;

async function main(): Promise<void> {
  if (process.argv.includes("--print")) return printUserMessages();
  if (process.argv.includes("--check")) {
    // Compared as data, not text: the formatter is free to lay the JSON out its own way.
    const fresh: unknown = JSON.parse(serialize(await generateExamples()));
    const same = Bun.deepEquals(fresh, await Bun.file(EXAMPLES_FILE).json());
    console.log(
      same ? "examples.json matches today's core" : "examples.json differs from today's core output",
    );
    process.exit(same ? 0 : 1);
  }
  const liveAt = process.argv.indexOf("--live");
  if (liveAt >= 0) {
    const spec = process.argv[liveAt + 1];
    if (!spec) throw new Error("--live needs a model, e.g. openrouter/anthropic/claude-sonnet-5.5");
    const onlyAt = process.argv.indexOf("--only");
    const only = onlyAt >= 0 ? process.argv[onlyAt + 1]?.split(",") : undefined;
    await recordLive(spec, only);
  }
  const out = await generateExamples();
  const file = EXAMPLES_FILE;
  await Bun.write(file, serialize(out));
  console.log(`wrote ${out.length} examples to ${file.pathname}`);
}

if (import.meta.main) await main();
