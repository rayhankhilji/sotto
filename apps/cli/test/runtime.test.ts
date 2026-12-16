import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { CompileError } from "@sotto/core";
import { ProviderError } from "@sotto/providers";
import { ERRORS, toRpcError } from "../src/daemon.ts";
import { createRuntime } from "../src/runtime.ts";
import { type FakeModel, fakeModel } from "./fake-model.ts";

let dir: string;
let model: FakeModel;
/** No keys, no local servers: whatever is configured is set per test. */
const bare = { OPENROUTER_API_KEY: "", SOTTO_CLOUD_KEY: "", OLLAMA_HOST: "127.0.0.1:9" };

beforeAll(async () => {
  dir = await mkdtemp(join(tmpdir(), "sotto-runtime-"));
  model = fakeModel();
});
afterAll(async () => {
  model.stop();
  await rm(dir, { recursive: true, force: true });
});

const request = {
  utterance: "make it feel sunlit and light up a wall the sun never touches",
  target: { agent: "claude-code" as const },
  context: { gatheredAt: new Date().toISOString() },
};

describe("provider.warm", () => {
  test("nothing configured: nothing warmed, no throw", async () => {
    const runtime = await createRuntime({ configPath: join(dir, "a.json"), env: { ...bare, HOME: dir } });
    await runtime.setConfig({ compileModel: "anthropic/claude-haiku-5-5" });
    expect(await runtime.warm()).toEqual({ warmed: false, ms: expect.any(Number) });
  });

  test("offline: not warmed, and repeated key-downs don't retry the network", async () => {
    const runtime = await createRuntime({
      configPath: join(dir, "b.json"),
      env: { ...bare, OPENAI_COMPATIBLE_BASE_URL: "http://127.0.0.1:9/v1" },
    });
    await runtime.setConfig({ compileModel: "openai-compatible/fake" });
    expect((await runtime.warm()).warmed).toBe(false);
    expect((await runtime.warm()).ms).toBeLessThan(20);
  });
});

describe("fallback", () => {
  test("a second configured provider answers when the first is down; keys stay with their URLs", async () => {
    const down = Bun.serve({
      port: 0,
      hostname: "127.0.0.1",
      fetch: () =>
        Response.json(
          { error: { message: "upstream exploded" } },
          { status: 502, headers: { "retry-after": "0" } },
        ),
    });
    try {
      const runtime = await createRuntime({
        configPath: join(dir, "c.json"),
        env: {
          ...bare,
          OPENAI_COMPATIBLE_BASE_URL: `http://127.0.0.1:${down.port}/v1`,
          GROQ_API_KEY: "gsk_test",
        },
      });
      await runtime.setConfig({ compileModel: "openai-compatible/fake", endpoints: { groq: model.url } });
      const calls = model.calls;
      const { result, model: answeredBy } = await runtime.compile(request);
      expect(result.kind).toBe("prompt");
      expect(answeredBy).toBe("groq/openai/gpt-oss-120b");
      expect(model.calls).toBe(calls + 1);
    } finally {
      down.stop(true);
    }
  });

  test("only one provider configured: its error, no fallback", async () => {
    const runtime = await createRuntime({
      configPath: join(dir, "d.json"),
      env: { ...bare, OPENAI_COMPATIBLE_BASE_URL: "http://127.0.0.1:9/v1" },
    });
    await runtime.setConfig({ compileModel: "openai-compatible/fake" });
    const error = await runtime.compile(request).catch((e: unknown) => e);
    expect(error).toBeInstanceOf(CompileError);
    expect((error as CompileError).cause).toBeInstanceOf(ProviderError);
  });
});

describe("daemon errors", () => {
  test("a timeout is a provider error (-32001) with a next step", () => {
    const timeout = new ProviderError({
      kind: "unreachable",
      provider: "openrouter",
      message: "OpenRouter didn't answer within 30 s.",
      hint: "Try again in a moment, or switch to another provider.",
    });
    const wrapped = new CompileError("model_failed", "The model didn't respond", "Check it", {
      cause: timeout,
    });
    expect(toRpcError(wrapped)).toEqual({
      code: ERRORS.provider,
      message: "OpenRouter didn't answer within 30 s.",
      data: {
        kind: "unreachable",
        hint: "Try again in a moment, or switch to another provider.",
        provider: "openrouter",
      },
    });
  });
});

describe("account.usage", () => {
  const usage = (limit: number | null) => ({
    plan: limit === null ? "pro" : "free",
    usage: {
      compiles: { used: 2, limit },
      transcriptions: { used: 5, limit: limit === null ? null : 300 },
      resetsAt: "2026-12-21T00:00:00.000Z",
    },
    subscription: null,
    devices: [],
    deviceLimit: 3,
  });

  test("Sotto Cloud: this week's numbers from GET /v1/account; Pro has no limits", async () => {
    let limit: number | null = 100;
    const cloud = Bun.serve({
      port: 0,
      hostname: "127.0.0.1",
      fetch: (req) =>
        new URL(req.url).pathname === "/v1/account" &&
        req.headers.get("authorization") === "Bearer sk-sotto-t"
          ? Response.json(usage(limit))
          : new Response("no", { status: 404 }),
    });
    try {
      const runtime = await createRuntime({
        configPath: join(dir, "usage-cloud.json"),
        env: { ...bare, SOTTO_CLOUD_URL: `http://127.0.0.1:${cloud.port}`, SOTTO_CLOUD_KEY: "sk-sotto-t" },
      });
      await runtime.setConfig({ compileModel: "sotto-cloud" });
      expect(await runtime.accountUsage()).toEqual({
        kind: "cloud",
        compilesUsed: 2,
        compilesLimit: 100,
        transcriptionsUsed: 5,
        transcriptionsLimit: 300,
        resetsAt: "2026-12-21T00:00:00.000Z",
      });
      limit = null;
      expect(await runtime.accountUsage()).toEqual({
        kind: "cloud",
        compilesUsed: 2,
        transcriptionsUsed: 5,
        resetsAt: "2026-12-21T00:00:00.000Z",
      });
    } finally {
      cloud.stop(true);
    }
  });

  test("own key and local model: the kind only, no numbers and no network", async () => {
    const own = await createRuntime({
      configPath: join(dir, "usage-own.json"),
      env: { ...bare, ANTHROPIC_API_KEY: "sk-ant-test" },
    });
    await own.setConfig({ compileModel: "anthropic/claude-haiku-5-5" });
    expect(await own.accountUsage()).toEqual({ kind: "own-key" });

    const local = await createRuntime({
      configPath: join(dir, "usage-local.json"),
      env: { ...bare, LM_STUDIO_BASE_URL: `${model.url}/v1` },
      fetch: (input, init) => fetch(input, init),
    });
    await local.setConfig({ compileModel: "lmstudio/fake", endpoints: { lmstudio: `${model.url}/v1` } });
    expect(await local.accountUsage()).toEqual({ kind: "local" });
  });

  test("nothing set up: a provider config error (-32001) with a next step", async () => {
    const runtime = await createRuntime({
      configPath: join(dir, "usage-none.json"),
      env: { ...bare, HOME: dir },
    });
    const error = await runtime.accountUsage().catch((e: unknown) => e);
    expect(toRpcError(error)).toMatchObject({ code: ERRORS.provider, data: { kind: "config" } });
  });
});

describe("lexicon.list and the user's own terms", () => {
  test("fields, paging, field and query filters, lean entries", async () => {
    const runtime = await createRuntime({ configPath: join(dir, "lex.json"), env: bare });
    const first = await runtime.lexiconList({});
    expect(first.fields.length).toBeGreaterThan(1);
    expect(first.total).toBe(first.fields.reduce((n, f) => n + f.count, 0));
    expect(first.entries).toHaveLength(50);
    expect(Object.keys(first.entries[0] ?? {}).sort()).toEqual([
      "definition",
      "field",
      "id",
      "settles",
      "term",
    ]);
    expect(first.user).toEqual([]);
    expect(first.suggestions).toBeUndefined();

    const next = await runtime.lexiconList({ offset: 50, limit: 1000 });
    expect(next.entries.length).toBe(Math.min(200, first.total - 50));
    expect(next.entries[0]?.id).not.toBe(first.entries[0]?.id);

    const field = first.fields[0]?.field ?? "";
    const one = await runtime.lexiconList({ field, limit: 200 });
    expect(one.total).toBe(first.fields[0]?.count ?? -1);
    expect(one.entries.every((e) => e.field === field)).toBe(true);

    const found = await runtime.lexiconList({ query: "global illumination" });
    expect(found.entries[0]?.id).toBe("graphics/global-illumination");
    expect(found.total).toBeLessThan(first.total);
  });

  test("setUserTerms tidies, saves beside the config, survives a restart, and feeds the compile", async () => {
    const configPath = join(dir, "terms", "config.json");
    const env = { ...bare, OPENAI_COMPATIBLE_BASE_URL: `${model.url}/v1` };
    const runtime = await createRuntime({ configPath, env });
    await runtime.setConfig({ compileModel: "openai-compatible/fake" });
    const saved = await runtime.setUserTerms([
      { term: "  moss-runner ", definition: " the platformer  this repo builds " },
      { term: "Moss-Runner" },
      { term: "" },
      { term: "SottoKit", definition: "" },
    ]);
    expect(saved).toEqual([
      { term: "moss-runner", definition: "the platformer this repo builds" },
      { term: "SottoKit" },
    ]);
    expect(JSON.parse(await Bun.file(join(dir, "terms", "user-terms.json")).text())).toEqual(saved);
    await expect(runtime.setUserTerms([{ term: 7 }])).rejects.toThrow("{ term, definition? }");

    const again = await createRuntime({ configPath, env });
    expect((await again.lexiconList({ limit: 1 })).user).toEqual(saved);
    const { result } = await again.compile({
      ...request,
      utterance: "make the moss runner level feel sunlit and light up a wall the sun never touches",
    });
    expect(result.kind).toBe("prompt");
    expect(model.said).toContain("<names>");
    expect(model.said).toContain("- moss-runner: the platformer this repo builds");
    expect(model.said).not.toContain("SottoKit");
  });

  test("suggestions come from the project at cwd and leave out terms already kept; nothing is saved", async () => {
    const configPath = join(dir, "suggest", "config.json");
    const runtime = await createRuntime({ configPath, env: bare });
    const repo = join(import.meta.dir, "..", "..", "..");
    const listed = await runtime.lexiconList({ cwd: repo, limit: 1 });
    expect(listed.suggestions).toContain("sotto");
    expect(listed.suggestions).toContain("contracts");
    expect(listed.suggestions).not.toContain("core");
    await runtime.setUserTerms([{ term: "Contracts" }]);
    expect((await runtime.lexiconList({ cwd: repo, limit: 1 })).suggestions).not.toContain("contracts");
    expect(await Bun.file(join(dir, "suggest", "config.json")).exists()).toBe(false);
  });
});

describe("per-agent prompt preferences", () => {
  test("compile and retarget each follow the target agent's prefs", async () => {
    const runtime = await createRuntime({
      configPath: join(dir, "prefs.json"),
      env: { ...bare, OPENAI_COMPATIBLE_BASE_URL: `${model.url}/v1` },
    });
    await runtime.setConfig({ compileModel: "openai-compatible/fake" });
    const plain = await runtime.compile({ ...request, target: { agent: "codex" } });
    if (plain.result.kind !== "prompt") throw new Error("expected a prompt");
    expect(plain.result.prompt).toMatch(/done when/i);

    await runtime.setConfig({ agents: { codex: { doneWhen: false } } });
    const lean = await runtime.compile({ ...request, target: { agent: "codex" } });
    if (lean.result.kind !== "prompt") throw new Error("expected a prompt");
    expect(lean.result.prompt).not.toMatch(/done when/i);

    // From claude-code (defaults) to codex (no Done-when) and back.
    const claude = await runtime.compile(request);
    if (claude.result.kind !== "prompt") throw new Error("expected a prompt");
    expect(claude.result.prompt).toMatch(/done_when|done when/i);
    const toCodex = await runtime.retarget(claude.result, { ...request, target: { agent: "codex" } });
    expect(toCodex.prompt).not.toMatch(/done when/i);
    const back = await runtime.retarget(toCodex, request);
    expect(back.prompt).toBe(claude.result.prompt);
  });
});

describe("config: agents", () => {
  test("merges per agent, null clears, bad shapes are config errors", async () => {
    const configPath = join(dir, "agents", "config.json");
    const runtime = await createRuntime({ configPath, env: bare });
    await runtime.setConfig({ agents: { codex: { doneWhen: false, model: " gpt-5.5 " } } });
    await runtime.setConfig({ agents: { codex: { askQuestion: false }, cursor: { keepVerbatim: false } } });
    expect(runtime.getConfig().agents).toEqual({
      codex: { doneWhen: false, model: "gpt-5.5", askQuestion: false },
      cursor: { keepVerbatim: false },
    });
    await runtime.setConfig({ agents: { codex: { model: null, doneWhen: null }, cursor: null } });
    expect(runtime.getConfig().agents).toEqual({ codex: { askQuestion: false } });
    expect(JSON.parse(await Bun.file(configPath).text()).agents).toEqual({ codex: { askQuestion: false } });
    await runtime.setConfig({ agents: { codex: null } });
    expect(runtime.getConfig().agents).toBeUndefined();

    for (const agents of [{ vim: {} }, { codex: { doneWhen: "no" } }, { codex: { colour: true } }, []]) {
      const error = await runtime.setConfig({ agents }).catch((e: unknown) => e);
      expect(toRpcError(error).code).toBe(ERRORS.config);
    }
  });
});

describe("config: usage", () => {
  test("the Claude limits check is off until set; null clears it", async () => {
    const configPath = join(dir, "usage", "config.json");
    const runtime = await createRuntime({ configPath, env: bare });
    expect(runtime.getConfig().usage).toBeUndefined();
    await runtime.setConfig({ usage: { claudeLimitsCheck: true } });
    expect(runtime.getConfig().usage).toEqual({ claudeLimitsCheck: true });
    expect(JSON.parse(await Bun.file(configPath).text()).usage).toEqual({ claudeLimitsCheck: true });
    await runtime.setConfig({ usage: { claudeLimitsCheck: null } });
    expect(runtime.getConfig().usage).toBeUndefined();
    for (const usage of [{ claudeLimitsCheck: "yes" }, { other: true }, []]) {
      const error = await runtime.setConfig({ usage }).catch((e: unknown) => e);
      expect(toRpcError(error).code).toBe(ERRORS.config);
    }
  });
});
