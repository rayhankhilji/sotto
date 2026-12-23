import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { gather } from "@sotto/context";
import type { CompileRequest, ContextPack, LLM } from "@sotto/contracts";
import { builtinLexicons, compile, retarget } from "@sotto/core";
import { createLLM, isProviderError } from "@sotto/providers";
import { createApp } from "../../apps/cloud/src/app.ts";
import { fakeD1, testEnv } from "../../apps/cloud/test/harness.ts";
import { type FakeModel, startFakeModel } from "./lib/fake-model.ts";
import { type Sandbox, sandbox } from "./lib/sotto.ts";

/**
 * The pipeline across package boundaries, in process: @sotto/context gathers the fixture repo,
 * @sotto/core compiles through a real @sotto/providers client, against (a) a fake OpenAI-compatible
 * model and (b) Sotto Cloud itself, served locally with that fake as its upstream. Runs in the root gate,
 * so cross-agent breaks show up on every `bun run check`, before the CLI binary exists.
 */

const UTTERANCE =
  "ok so I want the garden to feel warmer at dusk, like the fireflies light up the hedges they fly past, and keep it running smooth on my laptop";
const SPECIFIC = "fireflies light up the hedges they fly past";

let model: FakeModel;
let box: Sandbox;
let pack: ContextPack;
const lexicons = builtinLexicons();

beforeAll(async () => {
  model = startFakeModel();
  box = sandbox();
  pack = await gather({
    cwd: box.repo,
    app: { name: "Ghostty", agent: "claude-code" },
    config: { readSessions: false, readGitHub: false },
    home: box.home,
    env: box.env,
    budgetMs: 2000,
  });
});

afterAll(() => {
  model.stop();
  box.dispose();
});

function request(agent: CompileRequest["target"]["agent"]): CompileRequest {
  return { utterance: UTTERANCE, target: { agent }, context: pack };
}

async function compileAndRetarget(llm: LLM) {
  const first = await compile(request("claude-code"), { llm, lexicons });
  expect(first.kind).toBe("prompt");
  if (first.kind !== "prompt") throw new Error("expected a prompt");
  expect(first.profile).toStartWith("claude-code/");
  expect(first.prompt).toContain(SPECIFIC);
  expect(first.fidelity.specificsPreserved).toBe(true);
  expect(first.fidelity.ungroundedTerms).toEqual([]);

  const calls = model.requests.length;
  const codex = retarget(first, request("codex"), { lexicons });
  expect(codex.profile).toStartWith("codex/");
  expect(codex.prompt).toContain(SPECIFIC);
  expect(model.requests.length).toBe(calls);
  return first;
}

describe("context → core → providers", () => {
  test("gather reads the fixture repo", () => {
    expect(pack.repo?.name).toBe("glow-garden");
    expect(pack.repo?.stack).toEqual(expect.arrayContaining(["three.js", "vite"]));
    expect(pack.repo?.dirty).toContain("src/fireflies.ts");
  });

  test("compiles through an OpenAI-compatible server with one structured call", async () => {
    const before = model.requests.length;
    await compileAndRetarget(
      createLLM({ kind: "openai-compatible", model: model.modelId, baseUrl: model.baseUrl }),
    );
    expect(model.requests.length).toBe(before + 1);
    const sent = model.requests.at(-1)?.body ?? {};
    expect((sent.response_format as { type?: string }).type).toBe("json_schema");
    expect(JSON.stringify(sent)).not.toContain("Fireflies drift between the hedges"); // README stays local
  });
});

describe("providers ↔ Sotto Cloud", () => {
  let cloud: ReturnType<typeof Bun.serve>;
  let cloudUrl: string;

  beforeAll(() => {
    const env = testEnv(fakeD1(), "http://unused.invalid", {
      // Cloud's chat upstream is the fake model; its OpenRouter slug for "sotto-fast" is "vendor/fast-1".
      OPENROUTER_BASE_URL: model.baseUrl,
      FREE_COMPILES_PER_WEEK: "2",
    });
    const app = createApp({ log: () => {} });
    cloud = Bun.serve({ port: 0, hostname: "127.0.0.1", fetch: (req) => app.fetch(req, env) });
    cloudUrl = `http://127.0.0.1:${cloud.port}`;
  });

  afterAll(() => cloud.stop(true));

  async function trialKey(): Promise<string> {
    const res = await fetch(`${cloudUrl}/v1/license/trial`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ deviceId: crypto.randomUUID() }),
    });
    expect(res.status).toBe(200);
    return ((await res.json()) as { apiKey: string }).apiKey;
  }

  test("a trial key compiles through Cloud with the providers package's own client", async () => {
    const apiKey = await trialKey();
    const before = model.requests.length;
    await compileAndRetarget(
      createLLM({ kind: "sotto-cloud", model: "auto", baseUrl: `${cloudUrl}/v1`, apiKey }),
    );
    const upstream = model.requests.at(-1);
    expect(model.requests.length).toBe(before + 1);
    expect(upstream?.authorization).toBe("Bearer or-server-key"); // Cloud's key, never the user's
    expect(upstream?.body.model).toBe("vendor/fast-1");
    expect((upstream?.body.response_format as { type?: string } | undefined)?.type).toBe("json_schema");
  });

  test("Cloud's quota and auth errors reach the client as actionable ProviderErrors", async () => {
    const apiKey = await trialKey();
    const llm = createLLM({ kind: "sotto-cloud", model: "auto", baseUrl: `${cloudUrl}/v1`, apiKey });
    await compile(request("claude-code"), { llm, lexicons });
    await compile(request("claude-code"), { llm, lexicons });
    const quota = await compile(request("claude-code"), { llm, lexicons }).then(
      () => null,
      (e: unknown) => e,
    );
    // core may wrap the provider's error; either way the ProviderError (kind + hint) must be reachable.
    const providerError = isProviderError(quota) ? quota : quota instanceof Error ? quota.cause : undefined;
    expect(isProviderError(providerError) && providerError.kind).toBe("rate_limit");

    const bad = createLLM({
      kind: "sotto-cloud",
      model: "auto",
      baseUrl: `${cloudUrl}/v1`,
      apiKey: `sk-sotto-${"0".repeat(48)}`,
    });
    const auth = await bad.complete({ system: "s", messages: [{ role: "user", content: "hi" }] }).then(
      () => null,
      (e: unknown) => e,
    );
    expect(isProviderError(auth) && auth.kind).toBe("auth");
  });
});
