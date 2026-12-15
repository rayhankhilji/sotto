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
