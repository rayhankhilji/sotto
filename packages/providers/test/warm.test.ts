import { afterEach, describe, expect, test } from "bun:test";
import { warmTarget } from "../src/index.ts";
import { type FakeServer, fakeServer, json } from "./fake-server.ts";

let server: FakeServer | undefined;
afterEach(() => server?.stop());

describe("warmTarget", () => {
  test("hosted: one bodiless HEAD to the API base, no key, any answer counts", async () => {
    server = fakeServer(() => new Response("not here", { status: 404 }));
    const warmed = await warmTarget({
      kind: "openrouter",
      model: "anthropic/claude-haiku-5.5",
      apiKey: "sk-or-secret",
      baseUrl: `${server.url}/api/v1`,
    });
    expect(warmed).toBe(true);
    expect(server.requests).toHaveLength(1);
    expect(server.requests[0]?.method).toBe("HEAD");
    expect(server.requests[0]?.path).toBe("/api/v1");
    expect(server.requests[0]?.headers.get("authorization")).toBeNull();
  });

  test("Ollama: an empty chat loads the model", async () => {
    server = fakeServer(() => json({ model: "qwen3:8b", done: true, done_reason: "load" }));
    expect(await warmTarget({ kind: "ollama", model: "qwen3:8b", baseUrl: server.url })).toBe(true);
    expect(server.requests[0]?.path).toBe("/api/chat");
    expect(server.requests[0]?.body).toEqual({ model: "qwen3:8b", messages: [] });
  });

  test("offline, unconfigured or slow: false, never a throw", async () => {
    expect(
      await warmTarget({ kind: "openai-compatible", model: "m", baseUrl: "http://127.0.0.1:9/v1" }),
    ).toBe(false);
    expect(await warmTarget({ kind: "openai-compatible", model: "m" })).toBe(false);
    server = fakeServer(async () => {
      await Bun.sleep(500);
      return new Response(null);
    });
    expect(await warmTarget({ kind: "groq", model: "m", baseUrl: server.url }, { timeoutMs: 50 })).toBe(
      false,
    );
  });
});
