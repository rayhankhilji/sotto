import { afterEach, describe, expect, test } from "bun:test";
import type { LLMRequest } from "@sotto/contracts";
import { createLLM } from "../src/index.ts";
import { takesEffort } from "../src/wire.ts";
import { type FakeServer, fakeServer, intentSchema, json, validIntent } from "./fake-server.ts";

let server: FakeServer | undefined;
afterEach(() => server?.stop());

const request: LLMRequest = {
  system: "Compile the user's intent.",
  messages: [{ role: "user", content: "make the room feel sunlit" }],
  jsonSchema: intentSchema,
  maxTokens: 800,
  temperature: 0.2,
};

/** A fixed worked example, then the real request: the shape core's intent call has. */
const withExample: LLMRequest = {
  ...request,
  messages: [
    { role: "user", content: "example ramble" },
    { role: "assistant", content: "example answer" },
    { role: "user", content: "make the room feel sunlit" },
  ],
  cachePrefix: 2,
};
const cachedText = (text: string) => [{ type: "text", text, cache_control: { type: "ephemeral" } }];

type Body = Record<string, unknown>;

describe("Chat Completions wire", () => {
  test("OpenRouter: bearer key, strict json_schema, require_parameters, no temperature", async () => {
    server = fakeServer(() =>
      json({
        choices: [
          { message: { role: "assistant", content: JSON.stringify(validIntent) }, finish_reason: "stop" },
        ],
        usage: { prompt_tokens: 120, completion_tokens: 30 },
      }),
    );
    const llm = createLLM({
      kind: "openrouter",
      model: "anthropic/claude-haiku-5.5",
      apiKey: "sk-or-test",
      baseUrl: `${server.url}/api/v1`,
    });
    const res = await llm.complete(request);

    expect(llm.id).toBe("openrouter/anthropic/claude-haiku-5.5");
    expect(JSON.parse(res.text)).toEqual(validIntent);
    expect(res.usage).toEqual({ inputTokens: 120, outputTokens: 30 });
    expect(res.ms).toBeGreaterThanOrEqual(0);
    const sent = server.requests[0];
    expect(sent?.path).toBe("/api/v1/chat/completions");
    expect(sent?.headers.get("authorization")).toBe("Bearer sk-or-test");
    const body = sent?.body as Body;
    expect(body.messages).toEqual([
      { role: "system", content: request.system },
      { role: "user", content: "make the room feel sunlit" },
    ]);
    expect(body.response_format).toEqual({
      type: "json_schema",
      json_schema: { name: "intent", strict: true, schema: intentSchema.schema },
    });
    expect(body.provider).toEqual({ require_parameters: true });
    expect(body.max_tokens).toBe(800);
    expect(body.temperature).toBeUndefined();
    expect(body.reasoning).toEqual({ effort: "low" });
  });

  test("OpenRouter: a model that can't take reasoning or schemas still compiles", async () => {
    // OpenRouter's real 404 when require_parameters leaves no upstream (checked live, 2026-12-15).
    const unroutable = () =>
      json(
        {
          error: {
            message: "No endpoints found that can handle the requested parameters.",
            code: 404,
          },
        },
        404,
      );
    server = fakeServer((_, i) =>
      i < 2 ? unroutable() : json({ choices: [{ message: { content: JSON.stringify(validIntent) } }] }),
    );
    const llm = createLLM({
      kind: "openrouter",
      model: "meta-llama/llama-4-maverick",
      apiKey: "sk-or-test",
      baseUrl: `${server.url}/api/v1`,
    });
    expect(JSON.parse((await llm.complete(request)).text)).toEqual(validIntent);
    const bodies = server.requests.map((r) => r.body as Body);
    expect(bodies[0]?.reasoning).toEqual({ effort: "low" });
    expect(bodies[1]?.reasoning).toBeUndefined();
    expect(bodies[1]?.response_format).toBeDefined();
    // Then no native schema, so no require_parameters: instructed and validated locally.
    expect(bodies[2]?.response_format).toBeUndefined();
    expect(bodies[2]?.provider).toBeUndefined();
  });

  test("OpenRouter: a model found not to reason isn't asked again in the same process", async () => {
    const unroutable = json(
      { error: { message: "No endpoints found that can handle the requested parameters.", code: 404 } },
      404,
    );
    server = fakeServer((_, i) =>
      i === 0 ? unroutable : json({ choices: [{ message: { content: JSON.stringify(validIntent) } }] }),
    );
    const target = {
      kind: "openrouter",
      model: "x/no-think",
      apiKey: "k",
      baseUrl: `${server.url}/api/v1`,
    } as const;
    await createLLM(target).complete(request);
    await createLLM(target).complete(request);
    expect(server.requests.length).toBe(3);
    expect((server.requests[2]?.body as Body | undefined)?.reasoning).toBeUndefined();
  });

  test("OpenRouter Claude: cache_control ends the stable prefix; other models get plain strings", async () => {
    server = fakeServer(() => json({ choices: [{ message: { content: JSON.stringify(validIntent) } }] }));
    const baseUrl = `${server.url}/api/v1`;
    await createLLM({
      kind: "openrouter",
      model: "anthropic/claude-haiku-5.5",
      apiKey: "k",
      baseUrl,
    }).complete(withExample);
    await createLLM({ kind: "openrouter", model: "google/gemini-3.8-flash", apiKey: "k", baseUrl }).complete(
      withExample,
    );
    const [claude, gemini] = server.requests.map((r) => (r.body as Body).messages);
    expect(claude).toEqual([
      { role: "system", content: request.system },
      { role: "user", content: "example ramble" },
      { role: "assistant", content: cachedText("example answer") },
      { role: "user", content: "make the room feel sunlit" },
    ]);
    expect(gemini).toEqual([
      { role: "system", content: request.system },
      ...(withExample.messages as object[]),
    ]);
  });

  test("Groq: best-effort schema (strict off) and temperature passed through", async () => {
    server = fakeServer(() => json({ choices: [{ message: { content: JSON.stringify(validIntent) } }] }));
    const llm = createLLM({ kind: "groq", model: "openai/gpt-oss-120b", apiKey: "gsk", baseUrl: server.url });
    await llm.complete(request);
    const body = server.requests[0]?.body as Body;
    expect(server.requests[0]?.path).toBe("/v1/chat/completions");
    expect((body.response_format as Body).json_schema).toMatchObject({ strict: false });
    expect(body.temperature).toBe(0.2);
  });

  test("Sotto Cloud: device key as bearer, bare host gets /v1", async () => {
    server = fakeServer(() => json({ choices: [{ message: { content: JSON.stringify(validIntent) } }] }));
    const llm = createLLM({
      kind: "sotto-cloud",
      model: "auto",
      apiKey: "sk-sotto-123",
      baseUrl: server.url,
    });
    await llm.complete(request);
    expect(server.requests[0]?.path).toBe("/v1/chat/completions");
    expect(server.requests[0]?.headers.get("authorization")).toBe("Bearer sk-sotto-123");
    expect((server.requests[0]?.body as Body | undefined)?.model).toBe("auto");
  });

  test("LM Studio needs no key and content can arrive as parts", async () => {
    server = fakeServer(() =>
      json({ choices: [{ message: { content: [{ type: "text", text: JSON.stringify(validIntent) }] } }] }),
    );
    const llm = createLLM({ kind: "lmstudio", model: "qwen3-8b", baseUrl: `${server.url}/v1` });
    const res = await llm.complete(request);
    expect(JSON.parse(res.text)).toEqual(validIntent);
    expect(server.requests[0]?.headers.get("authorization")).toBeNull();
  });

  test("plain text requests carry no response_format", async () => {
    server = fakeServer(() => json({ choices: [{ message: { content: "hello" } }] }));
    const llm = createLLM({ kind: "openai-compatible", model: "local", baseUrl: `${server.url}/v1` });
    const res = await llm.complete({ system: "s", messages: [{ role: "user", content: "hi" }] });
    expect(res.text).toBe("hello");
    expect((server.requests[0]?.body as Body | undefined)?.response_format).toBeUndefined();
  });
});

describe("OpenAI Responses wire", () => {
  test("developer message first, text.format json_schema, store off, low reasoning", async () => {
    server = fakeServer(() =>
      json({
        status: "completed",
        output: [
          { type: "reasoning", summary: [] },
          { type: "message", content: [{ type: "output_text", text: JSON.stringify(validIntent) }] },
        ],
        usage: { input_tokens: 90, output_tokens: 25 },
      }),
    );
    const llm = createLLM({
      kind: "openai",
      model: "gpt-6.2-sol",
      apiKey: "sk-test",
      baseUrl: `${server.url}/v1`,
    });
    const res = await llm.complete(request);
    expect(JSON.parse(res.text)).toEqual(validIntent);
    expect(res.usage).toEqual({ inputTokens: 90, outputTokens: 25 });
    const sent = server.requests[0];
    expect(sent?.path).toBe("/v1/responses");
    expect(sent?.headers.get("authorization")).toBe("Bearer sk-test");
    const body = sent?.body as Body;
    expect((body.input as unknown[])[0]).toEqual({ role: "developer", content: request.system });
    expect(body.text).toEqual({
      format: { type: "json_schema", name: "intent", schema: intentSchema.schema, strict: true },
    });
    expect(body.store).toBe(false);
    expect(body.reasoning).toEqual({ effort: "low" });
    expect(body.max_output_tokens).toBe(800);
    expect(body.temperature).toBeUndefined();
  });

  test("a refusal is bad_output, not a crash", async () => {
    server = fakeServer(() =>
      json({
        output: [{ type: "message", content: [{ type: "refusal", refusal: "I can't help with that." }] }],
      }),
    );
    const llm = createLLM({ kind: "openai", model: "gpt-6.2-sol", apiKey: "k", baseUrl: `${server.url}/v1` });
    await expect(llm.complete(request)).rejects.toMatchObject({ kind: "bad_output" });
  });
});

describe("Anthropic wire", () => {
  test("x-api-key, version 2026-10-21, output_config.format, no temperature", async () => {
    server = fakeServer(() =>
      json({
        content: [{ type: "text", text: JSON.stringify(validIntent) }],
        stop_reason: "end_turn",
        usage: { input_tokens: 100, output_tokens: 20 },
      }),
    );
    const llm = createLLM({
      kind: "anthropic",
      model: "claude-haiku-5-5",
      apiKey: "sk-ant",
      baseUrl: server.url,
    });
    const res = await llm.complete(request);
    expect(JSON.parse(res.text)).toEqual(validIntent);
    const sent = server.requests[0];
    expect(sent?.path).toBe("/v1/messages");
    expect(sent?.headers.get("x-api-key")).toBe("sk-ant");
    expect(sent?.headers.get("anthropic-version")).toBe("2026-10-21");
    const body = sent?.body as Body;
    expect(body.system).toBe(request.system);
    expect(body.max_tokens).toBe(800);
    expect(body.output_config).toEqual({
      format: { type: "json_schema", schema: intentSchema.schema },
      effort: "low",
    });
    expect(body.temperature).toBeUndefined();
  });

  test("cache_control on the stable prefix: the example, or the system prompt alone", async () => {
    server = fakeServer(() =>
      json({ content: [{ type: "text", text: JSON.stringify(validIntent) }], stop_reason: "end_turn" }),
    );
    const llm = createLLM({
      kind: "anthropic",
      model: "claude-sonnet-5-5",
      apiKey: "k",
      baseUrl: server.url,
    });
    await llm.complete(withExample);
    await llm.complete({ ...request, cachePrefix: 0 });
    const [first, second] = server.requests.map((r) => r.body as Body);
    expect(first?.system).toBe(request.system);
    expect(first?.messages).toEqual([
      { role: "user", content: "example ramble" },
      { role: "assistant", content: cachedText("example answer") },
      { role: "user", content: "make the room feel sunlit" },
    ]);
    expect(second?.system).toEqual(cachedText(request.system));
    expect(second?.messages).toEqual([{ role: "user", content: "make the room feel sunlit" }]);
  });

  test("effort only goes to models that take it", () => {
    expect(takesEffort("claude-haiku-5-5")).toBe(true);
    expect(takesEffort("claude-sonnet-4-6")).toBe(true);
    expect(takesEffort("claude-opus-4-5")).toBe(true);
    expect(takesEffort("claude-haiku-4-5")).toBe(false);
    expect(takesEffort("claude-sonnet-4-5-20250929")).toBe(false);
    expect(takesEffort("my-proxy-alias")).toBe(false);
  });
});

describe("Gemini wire", () => {
  test("Interactions API: system_instruction, typed steps, response_format, store off", async () => {
    server = fakeServer(() =>
      json({
        status: "completed",
        steps: [
          { type: "thought", content: [] },
          { type: "model_output", content: [{ type: "text", text: JSON.stringify(validIntent) }] },
        ],
        usage: { total_input_tokens: 70, total_output_tokens: 15 },
      }),
    );
    const llm = createLLM({ kind: "gemini", model: "gemini-3.8-flash", apiKey: "AIza", baseUrl: server.url });
    const res = await llm.complete({
      ...request,
      messages: [
        { role: "user", content: "first" },
        { role: "assistant", content: "ok" },
        { role: "user", content: "second" },
      ],
    });
    expect(JSON.parse(res.text)).toEqual(validIntent);
    expect(res.usage).toEqual({ inputTokens: 70, outputTokens: 15 });
    const sent = server.requests[0];
    expect(sent?.path).toBe("/v1beta/interactions");
    expect(sent?.headers.get("x-goog-api-key")).toBe("AIza");
    const body = sent?.body as Body;
    expect(body.system_instruction).toBe(request.system);
    expect(body.input).toEqual([
      { type: "user_input", content: [{ type: "text", text: "first" }] },
      { type: "model_output", content: [{ type: "text", text: "ok" }] },
      { type: "user_input", content: [{ type: "text", text: "second" }] },
    ]);
    expect(body.response_format).toEqual({
      type: "text",
      mime_type: "application/json",
      schema: intentSchema.schema,
    });
    expect(body.store).toBe(false);
    expect(body.generation_config).toEqual({ max_output_tokens: 800 });
  });
});

describe("Ollama wire", () => {
  test("/api/chat with the schema in format, options for temperature and length", async () => {
    server = fakeServer(() =>
      json({
        message: { role: "assistant", content: JSON.stringify(validIntent) },
        prompt_eval_count: 50,
        eval_count: 12,
      }),
    );
    const llm = createLLM({ kind: "ollama", model: "qwen3:8b", baseUrl: server.url });
    const res = await llm.complete(request);
    expect(JSON.parse(res.text)).toEqual(validIntent);
    expect(res.usage).toEqual({ inputTokens: 50, outputTokens: 12 });
    const body = server.requests[0]?.body as Body;
    expect(server.requests[0]?.path).toBe("/api/chat");
    expect(body.format).toEqual(intentSchema.schema);
    expect(body.stream).toBe(false);
    expect(body.options).toEqual({ temperature: 0.2, num_predict: 800 });
  });
});
