import { afterEach, describe, expect, test } from "bun:test";
import { errorOf, type Harness, harness, json } from "./harness.ts";

let h: Harness;
afterEach(() => h.upstream.stop());

const completion = (content: string) =>
  json({
    id: "gen-1",
    object: "chat.completion",
    model: "vendor/fast-1",
    choices: [{ index: 0, message: { role: "assistant", content }, finish_reason: "stop" }],
    usage: { prompt_tokens: 10, completion_tokens: 5, total_tokens: 15 },
  });

const chatBody = (extra: Record<string, unknown> = {}) => ({
  model: "sotto-fast",
  messages: [
    { role: "system", content: "You compile intent." },
    { role: "user", content: "light up a wall the sun never touches" },
  ],
  ...extra,
});

describe("auth", () => {
  test("missing, malformed and unknown keys get 401 in OpenAI error shape", async () => {
    h = harness();
    for (const key of [undefined, "not-a-key", `sk-sotto-${"0".repeat(48)}`]) {
      const res = await h.call("POST", "/v1/chat/completions", { json: chatBody(), ...(key ? { key } : {}) });
      expect(res.status).toBe(401);
      const error = await errorOf(res);
      expect(error.type).toBe("authentication_error");
      expect(error.code).toBe("invalid_api_key");
      expect(error.message.length).toBeGreaterThan(10);
    }
    expect(h.upstream.requests).toHaveLength(0);
  });
});

describe("POST /v1/chat/completions", () => {
  test("proxies to OpenRouter with the server key and the mapped model, and passes the answer back", async () => {
    h = harness();
    h.upstream.on("/openrouter/chat/completions", () => completion("compiled prompt"));
    const { apiKey } = await h.trial();

    const res = await h.call("POST", "/v1/chat/completions", {
      key: apiKey,
      json: chatBody({ temperature: 0.2 }),
    });
    expect(res.status).toBe(200);
    const body = (await res.json()) as { choices: { message: { content: string } }[] };
    expect(body.choices[0]?.message.content).toBe("compiled prompt");

    const sent = h.upstream.requests[0];
    expect(sent?.headers.get("authorization")).toBe("Bearer or-server-key");
    const forwarded = JSON.parse(sent?.body ?? "{}");
    expect(forwarded.model).toBe("vendor/fast-1");
    expect(forwarded.messages).toEqual(chatBody().messages);
    expect(forwarded.temperature).toBe(0.2);
    expect(forwarded.max_tokens).toBe(4096);
    expect(forwarded.provider).toEqual({ data_collection: "deny" });
  });

  test("passes json_schema response_format through and requires a provider that enforces it", async () => {
    h = harness();
    h.upstream.on("/openrouter/chat/completions", () => completion('{"outcome":"a shader"}'));
    const { apiKey } = await h.trial();
    const responseFormat = {
      type: "json_schema",
      json_schema: {
        name: "intent",
        strict: true,
        schema: { type: "object", properties: { outcome: { type: "string" } }, required: ["outcome"] },
      },
    };
    const res = await h.call("POST", "/v1/chat/completions", {
      key: apiKey,
      json: chatBody({ response_format: responseFormat, max_completion_tokens: 999_999 }),
    });
    expect(res.status).toBe(200);
    const forwarded = JSON.parse(h.upstream.requests[0]?.body ?? "{}");
    expect(forwarded.response_format).toEqual(responseFormat);
    expect(forwarded.provider).toEqual({ data_collection: "deny", require_parameters: true });
    expect(forwarded.max_tokens).toBe(16384);
  });

  test("streams server-sent events straight through", async () => {
    h = harness();
    const sse = 'data: {"choices":[{"delta":{"content":"hi"}}]}\n\ndata: [DONE]\n\n';
    h.upstream.on(
      "/openrouter/chat/completions",
      () => new Response(sse, { headers: { "content-type": "text/event-stream" } }),
    );
    const { apiKey } = await h.trial();
    const res = await h.call("POST", "/v1/chat/completions", {
      key: apiKey,
      json: chatBody({ stream: true }),
    });
    expect(res.status).toBe(200);
    expect(res.headers.get("content-type")).toBe("text/event-stream");
    expect(await res.text()).toBe(sse);
    expect(JSON.parse(h.upstream.requests[0]?.body ?? "{}").stream).toBe(true);
  });

  test("free weekly quota: 402 with reset time once used, back on Monday", async () => {
    h = harness(); // FREE_COMPILES_PER_WEEK = 3
    h.upstream.on("/openrouter/chat/completions", () => completion("ok"));
    const { apiKey } = await h.trial();
    for (let i = 0; i < 3; i++) {
      expect((await h.call("POST", "/v1/chat/completions", { key: apiKey, json: chatBody() })).status).toBe(
        200,
      );
    }
    const res = await h.call("POST", "/v1/chat/completions", { key: apiKey, json: chatBody() });
    expect(res.status).toBe(402);
    const error = await errorOf(res);
    expect(error.type).toBe("insufficient_quota");
    expect(error.code).toBe("quota_exceeded");
    expect(error.resets_at).toBe("2026-12-21T00:00:00.000Z");
    expect(Number(res.headers.get("retry-after"))).toBe(5 * 86400 + 12 * 3600);
    expect(h.upstream.requests).toHaveLength(3);

    h.time.set("2026-12-21T00:00:01Z");
    expect((await h.call("POST", "/v1/chat/completions", { key: apiKey, json: chatBody() })).status).toBe(
      200,
    );
  });

  test("concurrent requests never exceed the quota", async () => {
    h = harness();
    h.upstream.on("/openrouter/chat/completions", () => completion("ok"));
    const { apiKey } = await h.trial();
    const statuses = await Promise.all(
      Array.from({ length: 8 }, () =>
        h.call("POST", "/v1/chat/completions", { key: apiKey, json: chatBody() }).then((r) => r.status),
      ),
    );
    expect(statuses.filter((s) => s === 200)).toHaveLength(3);
    expect(statuses.filter((s) => s === 402)).toHaveLength(5);
  });

  test("upstream failures map to clear errors and don't use quota", async () => {
    h = harness();
    const { apiKey } = await h.trial();
    const cases: [() => Response, number, string][] = [
      [() => new Response("boom", { status: 500 }), 502, "upstream_error"],
      [() => new Response("{}", { status: 429, headers: { "retry-after": "7" } }), 503, "upstream_busy"],
      [() => new Response("{}", { status: 401 }), 503, "upstream_unavailable"],
      [() => json({ error: { message: "schema is invalid" } }, { status: 400 }), 400, "upstream_rejected"],
    ];
    for (const [upstreamResponse, status, code] of cases) {
      h.upstream.on("/openrouter/chat/completions", upstreamResponse);
      const res = await h.call("POST", "/v1/chat/completions", { key: apiKey, json: chatBody() });
      expect(res.status).toBe(status);
      const error = await errorOf(res);
      expect(error.code).toBe(code);
      if (code === "upstream_busy") expect(res.headers.get("retry-after")).toBe("7");
      if (code === "upstream_rejected") expect(error.message).toContain("schema is invalid");
    }
    const account = await h.account(apiKey);
    expect(account.usage.compiles.used).toBe(0);
  });

  test("Pro-only models are refused on the free plan and allowed on Pro", async () => {
    h = harness();
    h.upstream.on("/openrouter/chat/completions", () => completion("ok"));
    const { apiKey } = await h.trial();
    const refused = await h.call("POST", "/v1/chat/completions", {
      key: apiKey,
      json: chatBody({ model: "sotto-balanced" }),
    });
    expect(refused.status).toBe(403);
    expect((await errorOf(refused)).code).toBe("model_requires_pro");

    h.makePro(apiKey);
    const allowed = await h.call("POST", "/v1/chat/completions", {
      key: apiKey,
      json: chatBody({ model: "sotto-balanced" }),
    });
    expect(allowed.status).toBe(200);
    expect(JSON.parse(h.upstream.requests[0]?.body ?? "{}").model).toBe("vendor/balanced-2");
  });

  test('"auto" picks the first model the plan can use', async () => {
    h = harness();
    h.upstream.on("/openrouter/chat/completions", () => completion("ok"));
    const { apiKey } = await h.trial();
    expect(
      (await h.call("POST", "/v1/chat/completions", { key: apiKey, json: chatBody({ model: "auto" }) }))
        .status,
    ).toBe(200);
    expect(JSON.parse(h.upstream.requests[0]?.body ?? "{}").model).toBe("vendor/fast-1");
  });

  test("Pro is unlimited weekly but capped daily for fair use", async () => {
    h = harness(); // PRO_REQUESTS_PER_DAY = 5
    h.upstream.on("/openrouter/chat/completions", () => completion("ok"));
    const { apiKey } = await h.trial();
    h.makePro(apiKey);
    for (let i = 0; i < 5; i++) {
      expect((await h.call("POST", "/v1/chat/completions", { key: apiKey, json: chatBody() })).status).toBe(
        200,
      );
    }
    const res = await h.call("POST", "/v1/chat/completions", { key: apiKey, json: chatBody() });
    expect(res.status).toBe(429);
    const error = await errorOf(res);
    expect(error.code).toBe("fair_use_limit");
    expect(error.resets_at).toBe("2026-12-16T00:00:00.000Z");
  });

  test("per-minute rate limit applies to every plan", async () => {
    h = harness({ REQUESTS_PER_MINUTE: "2", FREE_COMPILES_PER_WEEK: "50" });
    h.upstream.on("/openrouter/chat/completions", () => completion("ok"));
    const { apiKey } = await h.trial();
    expect((await h.call("POST", "/v1/chat/completions", { key: apiKey, json: chatBody() })).status).toBe(
      200,
    );
    expect((await h.call("POST", "/v1/chat/completions", { key: apiKey, json: chatBody() })).status).toBe(
      200,
    );
    const limited = await h.call("POST", "/v1/chat/completions", { key: apiKey, json: chatBody() });
    expect(limited.status).toBe(429);
    expect((await errorOf(limited)).code).toBe("rate_limited");
    expect(limited.headers.get("retry-after")).toBe("60");
    // A rate-limited request doesn't count against the weekly quota.
    const account = await h.account(apiKey);
    expect(account.usage.compiles.used).toBe(2);
    h.time.advance(60_000);
    expect((await h.call("POST", "/v1/chat/completions", { key: apiKey, json: chatBody() })).status).toBe(
      200,
    );
  });

  test("rejects bad requests before calling upstream or charging", async () => {
    h = harness();
    const { apiKey } = await h.trial();
    const cases: [unknown, number, string][] = [
      [chatBody({ model: "gpt-nope" }), 404, "model_not_found"],
      [chatBody({ tools: [{ type: "function" }] }), 400, "unsupported_parameter"],
      [chatBody({ messages: [] }), 400, "invalid_request"],
      [chatBody({ messages: [{ role: "tool", content: "x" }] }), 400, "invalid_request"],
      [chatBody({ temperature: 9 }), 400, "invalid_request"],
      [
        chatBody({ response_format: { type: "json_schema", json_schema: { name: "x" } } }),
        400,
        "invalid_request",
      ],
      [[1, 2], 400, "invalid_request"],
    ];
    for (const [json, status, code] of cases) {
      const res = await h.call("POST", "/v1/chat/completions", { key: apiKey, json });
      expect(res.status).toBe(status);
      expect((await errorOf(res)).code).toBe(code);
    }
    const notJson = await h.call("POST", "/v1/chat/completions", { key: apiKey, body: "{nope" });
    expect(notJson.status).toBe(400);
    const huge = await h.call("POST", "/v1/chat/completions", {
      key: apiKey,
      json: chatBody({ messages: [{ role: "user", content: "x".repeat(1_100_000) }] }),
    });
    expect(huge.status).toBe(413);
    expect(h.upstream.requests).toHaveLength(0);
    const account = await h.account(apiKey);
    expect(account.usage.compiles.used).toBe(0);
  });

  test("never logs prompt content or keys", async () => {
    h = harness();
    h.upstream.on("/openrouter/chat/completions", () => completion("the secret answer"));
    const { apiKey } = await h.trial();
    await h.call("POST", "/v1/chat/completions", { key: apiKey, json: chatBody() });
    h.upstream.on("/openrouter/chat/completions", () => new Response("light up a wall", { status: 500 }));
    await h.call("POST", "/v1/chat/completions", { key: apiKey, json: chatBody() });
    const logged = h.logs.join("\n");
    expect(logged).toContain('"route":"/v1/chat/completions","status":200');
    expect(logged).toContain('"event":"upstream_error","status":500');
    expect(logged).not.toContain("light up a wall");
    expect(logged).not.toContain("the secret answer");
    expect(logged).not.toContain(apiKey);
    expect(logged).not.toContain("or-server-key");
  });

  test("a missing server key is a 503, not a crash", async () => {
    h = harness({ OPENROUTER_API_KEY: "" });
    const { apiKey } = await h.trial();
    const res = await h.call("POST", "/v1/chat/completions", { key: apiKey, json: chatBody() });
    expect(res.status).toBe(503);
    expect((await errorOf(res)).code).toBe("not_configured");
  });
});

describe("GET /v1/models", () => {
  test("lists chat and transcription models with their plans", async () => {
    h = harness();
    const res = await h.call("GET", "/v1/models");
    expect(res.status).toBe(200);
    const body = (await res.json()) as { object: string; data: Record<string, unknown>[] };
    expect(body.object).toBe("list");
    expect(body.data.map((m) => [m.id, m.type, m.plans])).toEqual([
      ["sotto-fast", "chat", ["free", "pro"]],
      ["sotto-balanced", "chat", ["pro"]],
      ["sotto-transcribe", "transcription", ["free", "pro"]],
    ]);
    expect(body.data.some((m) => JSON.stringify(m).includes("vendor/"))).toBe(false);
  });
});

describe("unknown routes", () => {
  test("404 in the same error shape", async () => {
    h = harness();
    const res = await h.call("GET", "/v1/nope");
    expect(res.status).toBe(404);
    expect((await errorOf(res)).type).toBe("not_found_error");
  });
});
