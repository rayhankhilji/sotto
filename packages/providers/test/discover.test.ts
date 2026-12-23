import { afterEach, describe, expect, test } from "bun:test";
import type { ProviderInfo } from "@sotto/contracts";
import {
  bestLocalModel,
  detectLocal,
  listProviders,
  parseModelSpec,
  pickAuto,
  resolveEndpoints,
  resolveSecrets,
  resolveTarget,
  tierFor,
} from "../src/index.ts";
import { type FakeServer, fakeServer, json } from "./fake-server.ts";

const servers: FakeServer[] = [];
afterEach(() => {
  for (const s of servers.splice(0)) s.stop();
});

describe("detectLocal", () => {
  test("finds Ollama and LM Studio, skips embedding models, stays under 300 ms", async () => {
    const ollama = fakeServer((req) =>
      req.path === "/api/tags"
        ? json({
            models: [
              { name: "qwen3:8b", details: { parameter_size: "8.2B" } },
              { name: "nomic-embed-text:latest", details: { parameter_size: "137M" } },
              { name: "llama3.2:1b", details: { parameter_size: "1.2B" } },
            ],
          })
        : json({}, 404),
    );
    const lmstudio = fakeServer((req) =>
      req.path === "/v1/models"
        ? json({ data: [{ id: "google/gemma-4-12b" }, { id: "text-embedding-nomic-embed-text-v1.5" }] })
        : json({}, 404),
    );
    servers.push(ollama, lmstudio);

    const started = performance.now();
    const found = await detectLocal({ endpoints: { ollama: ollama.url, lmstudio: `${lmstudio.url}/v1` } });
    expect(performance.now() - started).toBeLessThan(300);

    const o = found.find((p) => p.kind === "ollama");
    expect(o).toMatchObject({ label: "Ollama (local)", local: true, available: true, baseUrl: ollama.url });
    expect(o?.models.map((m) => m.id)).toEqual(["qwen3:8b", "llama3.2:1b"]);
    expect(o?.models[0]).toMatchObject({ label: "qwen3:8b (8.2B)", tier: "balanced" });
    const l = found.find((p) => p.kind === "lmstudio");
    expect(l).toMatchObject({ label: "LM Studio (local)", baseUrl: `${lmstudio.url}/v1`, available: true });
    expect(l?.models.map((m) => m.id)).toEqual(["google/gemma-4-12b"]);
  });

  test("a slow or wrong server is skipped, not fatal", async () => {
    const slow = fakeServer(async () => {
      await Bun.sleep(400);
      return json({ models: [] });
    });
    const wrong = fakeServer(() => new Response("hello"));
    servers.push(slow, wrong);
    const found = await detectLocal({ endpoints: { ollama: slow.url, lmstudio: wrong.url }, timeoutMs: 100 });
    expect(found.filter((p) => p.kind !== "openai-compatible")).toEqual([]);
  });
});

describe("model choice", () => {
  test("tiers from known metadata and parameter counts", () => {
    expect(tierFor("claude-haiku-5-5")).toBe("fast");
    expect(tierFor("anthropic/claude-sonnet-5.5")).toBe("best");
    expect(tierFor("qwen3:8b")).toBe("balanced");
    expect(tierFor("llama3.2:1b")).toBe("fast");
    expect(tierFor("llama-3.3-70b-versatile")).toBe("best");
    expect(tierFor("mystery-model")).toBeUndefined();
  });

  test("best local model prefers a mid-size chat model", () => {
    const pick = bestLocalModel([
      { id: "llama3.2:1b" },
      { id: "nomic-embed-text" },
      { id: "qwen3:14b" },
      { id: "llama3.3:70b" },
    ]);
    expect(pick?.id).toBe("qwen3:14b");
  });
});

const local: ProviderInfo = {
  kind: "ollama",
  label: "Ollama (local)",
  local: true,
  available: true,
  baseUrl: "http://127.0.0.1:11434",
  models: [{ id: "qwen3:8b" }],
};

describe("pickAuto", () => {
  test("local first when present (SOTTO.md §3), then Sotto Cloud, then keys", () => {
    const providers = listProviders({
      secrets: { "sotto-cloud": "lic", openrouter: "k" },
      endpoints: {},
      local: [local],
    });
    expect(pickAuto({ providerOrder: [] }, providers)).toEqual({
      kind: "ollama",
      model: "qwen3:8b",
      baseUrl: "http://127.0.0.1:11434",
    });
    const noLocal = listProviders({
      secrets: { "sotto-cloud": "sk-sotto-1", openrouter: "k" },
      endpoints: { "sotto-cloud": "https://cloud.example" },
      local: [],
    });
    expect(pickAuto({ providerOrder: [] }, noLocal)).toEqual({
      kind: "sotto-cloud",
      model: "auto",
      baseUrl: "https://cloud.example",
    });
  });

  test("Sotto Cloud with a key but no address is unavailable, so auto moves on", () => {
    const providers = listProviders({
      secrets: { "sotto-cloud": "sk-sotto-1", openrouter: "k" },
      endpoints: {},
      local: [],
    });
    const cloud = providers.find((p) => p.kind === "sotto-cloud");
    expect(cloud?.available).toBe(false);
    expect(cloud?.baseUrl).toBeUndefined();
    expect(pickAuto({ providerOrder: [] }, providers)?.kind).toBe("openrouter");
    expect(pickAuto({ providerOrder: ["sotto-cloud"] }, providers)?.kind).toBe("openrouter");
  });

  test("the user's order wins, and providers outside it still count", () => {
    const providers = listProviders({
      secrets: { openrouter: "k", anthropic: "a" },
      endpoints: {},
      local: [local],
    });
    expect(pickAuto({ providerOrder: ["anthropic"] }, providers)?.kind).toBe("anthropic");
    expect(pickAuto({ providerOrder: ["gemini"] }, providers)?.kind).toBe("ollama");
  });

  test("nothing usable is undefined, so the caller can ask", () => {
    expect(
      pickAuto({ providerOrder: [] }, listProviders({ secrets: {}, endpoints: {}, local: [] })),
    ).toBeUndefined();
  });
});

describe("resolveTarget", () => {
  const providers = listProviders({ secrets: { openrouter: "k" }, endpoints: {}, local: [local] });

  test("explicit spec keeps slashes in the model id and attaches the key", () => {
    expect(
      resolveTarget({
        compileModel: "openrouter/anthropic/claude-sonnet-5.5",
        providerOrder: [],
        secrets: { openrouter: "k" },
        endpoints: {},
        providers,
      }),
    ).toEqual({
      kind: "openrouter",
      model: "anthropic/claude-sonnet-5.5",
      baseUrl: "https://openrouter.ai/api/v1",
      apiKey: "k",
    });
  });

  test("a bare local provider picks its best installed model", () => {
    expect(
      resolveTarget({ compileModel: "ollama", providerOrder: [], secrets: {}, endpoints: {}, providers }),
    ).toEqual({ kind: "ollama", model: "qwen3:8b", baseUrl: "http://127.0.0.1:11434" });
  });

  test("auto with nothing available explains how to fix it", () => {
    expect(() =>
      resolveTarget({
        compileModel: "auto",
        providerOrder: [],
        secrets: {},
        endpoints: {},
        providers: listProviders({ secrets: {}, endpoints: {}, local: [] }),
      }),
    ).toThrow(expect.objectContaining({ kind: "config", message: "No model is available to compile with." }));
  });

  test("a key only goes to the address it was configured for, never to a server found by probing", () => {
    const probed: ProviderInfo = {
      kind: "openai-compatible",
      label: "Local server on :8080",
      local: true,
      available: true,
      baseUrl: "http://127.0.0.1:8080/v1",
      models: [{ id: "qwen3-8b" }],
    };
    const endpoints = { "openai-compatible": "https://llm.internal.example/v1" };
    const secrets = { "openai-compatible": "remote-key" };
    const input = {
      providerOrder: [],
      secrets,
      endpoints,
      providers: listProviders({ secrets, endpoints, local: [probed] }),
    };
    expect(resolveTarget({ ...input, compileModel: "auto" })).toEqual({
      kind: "openai-compatible",
      model: "qwen3-8b",
      baseUrl: "http://127.0.0.1:8080/v1",
    });
    expect(resolveTarget({ ...input, compileModel: "openai-compatible/big" })).toEqual({
      kind: "openai-compatible",
      model: "big",
      baseUrl: "https://llm.internal.example/v1",
      apiKey: "remote-key",
    });
    const unconfigured = { ...input, endpoints: {}, compileModel: "openai-compatible/qwen3-8b" };
    expect(resolveTarget(unconfigured).apiKey).toBeUndefined();
  });

  test("unknown providers are config errors listing the real ones", () => {
    expect(() => parseModelSpec("mistral/large")).toThrow(expect.objectContaining({ kind: "config" }));
    expect(parseModelSpec("ollama")).toEqual({ kind: "ollama", model: undefined });
  });
});

describe("secrets and endpoints", () => {
  test("env keys, overridden by keys the app hands over", () => {
    const secrets = resolveSecrets(
      { OPENROUTER_API_KEY: "env-or", ANTHROPIC_API_KEY: " ", SOTTO_CLOUD_KEY: "sk-sotto-1" },
      { openrouter: "app-or" },
    );
    expect(secrets).toEqual({ openrouter: "app-or", "sotto-cloud": "sk-sotto-1" });
  });

  test("OLLAMA_HOST in its usual shapes", () => {
    expect(resolveEndpoints({ OLLAMA_HOST: "0.0.0.0" }).ollama).toBe("http://127.0.0.1:11434");
    expect(resolveEndpoints({ OLLAMA_HOST: "localhost:11500" }).ollama).toBe("http://localhost:11500");
    expect(resolveEndpoints({ OLLAMA_HOST: "x" }, { ollama: "http://box:1" }).ollama).toBe("http://box:1");
    expect(resolveEndpoints({ SOTTO_CLOUD_URL: "http://localhost:8787" })["sotto-cloud"]).toBe(
      "http://localhost:8787",
    );
  });
});
