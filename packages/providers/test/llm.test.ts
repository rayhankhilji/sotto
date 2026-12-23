import { afterEach, describe, expect, test } from "bun:test";
import type { LLMRequest } from "@sotto/contracts";
import { checkModel, createLLM, ProviderError } from "../src/index.ts";
import { type FakeServer, fakeServer, intentSchema, json, validIntent } from "./fake-server.ts";

let server: FakeServer | undefined;
afterEach(() => server?.stop());

const request: LLMRequest = {
  system: "Compile.",
  messages: [{ role: "user", content: "sunlit room" }],
  jsonSchema: intentSchema,
};

const chat = (content: string) => json({ choices: [{ message: { content } }] });

function local(url: string) {
  return createLLM({ kind: "openai-compatible", model: "m", baseUrl: `${url}/v1` });
}

describe("errors", () => {
  test("401 is auth, names the env var and where to get a key", async () => {
    server = fakeServer(() => json({ error: { message: "Invalid API key" } }, 401));
    const llm = createLLM({
      kind: "openrouter",
      model: "x/y",
      apiKey: "bad",
      baseUrl: `${server.url}/api/v1`,
    });
    const error = (await llm.complete(request).catch((e: unknown) => e)) as ProviderError;
    expect(error).toBeInstanceOf(ProviderError);
    expect(error.kind).toBe("auth");
    expect(error.status).toBe(401);
    expect(error.message).toBe("OpenRouter rejected the key: Invalid API key");
    expect(error.hint).toContain("OPENROUTER_API_KEY");
    expect(error.hint).toContain("https://openrouter.ai/settings/keys");
    expect(server.requests).toHaveLength(1);
  });

  test("a missing hosted key fails before any request", () => {
    expect(() => createLLM({ kind: "anthropic", model: "claude-haiku-5-5" })).toThrow(
      expect.objectContaining({ kind: "auth", message: "No Anthropic key is set." }),
    );
  });

  test("openai-compatible without a base URL is a config error", () => {
    expect(() => createLLM({ kind: "openai-compatible", model: "m" })).toThrow(
      expect.objectContaining({ kind: "config" }),
    );
  });

  test("429 is retried once, honouring Retry-After", async () => {
    server = fakeServer((_, i) =>
      i === 0 ? json({ error: "slow down" }, 429, { "retry-after": "0" }) : chat(JSON.stringify(validIntent)),
    );
    const res = await local(server.url).complete(request);
    expect(JSON.parse(res.text)).toEqual(validIntent);
    expect(server.requests).toHaveLength(2);
  });

  test("5xx twice is unreachable with the status in the message", async () => {
    server = fakeServer(() => new Response("<html>Bad gateway</html>", { status: 502 }));
    const error = (await local(server.url)
      .complete(request)
      .catch((e: unknown) => e)) as ProviderError;
    expect(error.kind).toBe("unreachable");
    expect(error.message).toContain("(502)");
    expect(error.message).not.toContain("<html>");
    expect(server.requests).toHaveLength(2);
  });

  test("402 from OpenRouter is a credits problem with a link", async () => {
    server = fakeServer(() => json({ error: { message: "Insufficient credits" } }, 402));
    const llm = createLLM({ kind: "openrouter", model: "x/y", apiKey: "k", baseUrl: `${server.url}/api/v1` });
    await expect(llm.complete(request)).rejects.toMatchObject({
      kind: "rate_limit",
      hint: "Add credits at https://openrouter.ai/settings/credits.",
    });
  });

  test("nothing listening is unreachable with a next step", async () => {
    const llm = createLLM({ kind: "ollama", model: "qwen3:8b", baseUrl: "http://127.0.0.1:9" });
    await expect(llm.complete(request)).rejects.toMatchObject({
      kind: "unreachable",
      hint: "Start Ollama (ollama serve) and try again.",
    });
  });

  test("a slow server times out as unreachable", async () => {
    server = fakeServer(async () => {
      await Bun.sleep(300);
      return chat("{}");
    });
    const llm = createLLM(
      { kind: "openai-compatible", model: "m", baseUrl: `${server.url}/v1` },
      { timeoutMs: 50 },
    );
    await expect(llm.complete(request)).rejects.toMatchObject({ kind: "unreachable" });
  });

  test("the caller's abort rejects with AbortError, not a provider error", async () => {
    server = fakeServer(async () => {
      await Bun.sleep(300);
      return chat("{}");
    });
    const controller = new AbortController();
    const pending = local(server.url).complete({ ...request, signal: controller.signal });
    setTimeout(() => controller.abort(), 20);
    const error = await pending.catch((e: unknown) => e);
    expect(error).toBeInstanceOf(DOMException);
    expect((error as DOMException).name).toBe("AbortError");
  });
});

describe("structured output fallbacks", () => {
  test("a server that rejects response_format gets an instructed retry, validated locally", async () => {
    server = fakeServer((req, i) => {
      const body = req.body as Record<string, unknown>;
      if (i === 0) {
        expect(body.response_format).toBeDefined();
        return json({ error: { message: "response_format is not supported" } }, 400);
      }
      expect(body.response_format).toBeUndefined();
      const messages = body.messages as { content: string }[];
      expect(messages[0]?.content).toContain("Reply with only a JSON object");
      return chat(`Sure! Here it is:\n\`\`\`json\n${JSON.stringify(validIntent)}\n\`\`\``);
    });
    const res = await local(server.url).complete(request);
    expect(JSON.parse(res.text)).toEqual(validIntent);
  });

  test("output that misses the schema gets one repair turn listing the problems", async () => {
    server = fakeServer((req, i) => {
      if (i === 0) return chat(JSON.stringify({ outcome: "x" }));
      const messages = (req.body as { messages: { role: string; content: string }[] }).messages;
      expect(messages.at(-1)?.content).toContain("$.specifics is missing");
      return chat(JSON.stringify(validIntent));
    });
    const res = await local(server.url).complete(request);
    expect(JSON.parse(res.text)).toEqual(validIntent);
    expect(server.requests).toHaveLength(2);
  });

  test("still wrong after repair is bad_output", async () => {
    server = fakeServer(() => chat("I think the room should be bright."));
    await expect(local(server.url).complete(request)).rejects.toMatchObject({ kind: "bad_output" });
    expect(server.requests).toHaveLength(2);
  });
});

describe("checkModel", () => {
  test("reports ok with timing, or the error and its next step", async () => {
    server = fakeServer((_, i) => (i === 0 ? chat('{"ok":true}') : json({ error: "nope" }, 401)));
    const ok = await checkModel(local(server.url));
    expect(ok.ok).toBe(true);
    const llm = createLLM({ kind: "groq", model: "m", apiKey: "k", baseUrl: server.url });
    const bad = await checkModel(llm);
    expect(bad.ok).toBe(false);
    expect(bad.error).toContain("Groq rejected the key");
    expect(bad.error).toContain("GROQ_API_KEY");
  });
});

describe("Sotto Cloud errors (apps/cloud/README.md#errors)", () => {
  const cloud = (url: string) =>
    createLLM({ kind: "sotto-cloud", model: "auto", apiKey: "sk-sotto-x", baseUrl: url });

  test("402 quota says when it resets and what to do", async () => {
    server = fakeServer(() =>
      json(
        {
          error: {
            message: "Free weekly quota used.",
            code: "quota_exceeded",
            resets_at: "2026-12-21T00:00:00Z",
          },
        },
        402,
      ),
    );
    const error = (await cloud(server.url)
      .complete(request)
      .catch((e: unknown) => e)) as ProviderError;
    expect(error.kind).toBe("rate_limit");
    expect(error.message).toContain("Free weekly quota used.");
    expect(error.message).toContain("It resets on");
    expect(error.hint).toBe("Upgrade your Sotto Cloud plan, or add your own provider key.");
  });

  test("403 model_requires_pro is a settings problem, not a bad key", async () => {
    server = fakeServer(() =>
      json({ error: { message: "sotto-balanced needs Pro.", code: "model_requires_pro" } }, 403),
    );
    await expect(cloud(server.url).complete(request)).rejects.toMatchObject({
      kind: "config",
      hint: "Use a model on your plan (sotto-cloud/auto), or upgrade.",
    });
  });

  test("a long Retry-After fails at once instead of waiting", async () => {
    server = fakeServer(() =>
      json({ error: { message: "Daily fair-use limit.", code: "fair_use_limit" } }, 429, {
        "retry-after": "3600",
      }),
    );
    await expect(cloud(server.url).complete(request)).rejects.toMatchObject({ kind: "rate_limit" });
    expect(server.requests).toHaveLength(1);
  });
});
