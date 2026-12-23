import { afterEach, describe, expect, test } from "bun:test";
import { errorOf, type Harness, harness, json } from "./harness.ts";

let h: Harness;
afterEach(() => h.upstream.stop());

const wav = () =>
  new File([new Uint8Array([82, 73, 70, 70, 0, 1, 2, 3])], "speech.wav", { type: "audio/wav" });

function form(fields: Record<string, string | File>) {
  const f = new FormData();
  for (const [k, v] of Object.entries(fields)) f.set(k, v);
  return f;
}

describe("POST /v1/audio/transcriptions", () => {
  test("forwards the audio to Groq with the server key and returns the text", async () => {
    h = harness();
    h.upstream.on("/groq/audio/transcriptions", () => json({ text: "make the water shimmer" }));
    const { apiKey } = await h.trial();
    const res = await h.call("POST", "/v1/audio/transcriptions", {
      key: apiKey,
      body: form({ file: wav(), model: "sotto-transcribe", prompt: "three.js, GLSL", language: "en" }),
    });
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ text: "make the water shimmer" });

    const sent = h.upstream.requests[0];
    expect(sent?.headers.get("authorization")).toBe("Bearer groq-server-key");
    expect(sent?.form?.get("model")).toBe("whisper-x");
    expect(sent?.form?.get("prompt")).toBe("three.js, GLSL");
    expect(sent?.form?.get("language")).toBe("en");
    expect(sent?.form?.get("response_format")).toBe("json");
    const file = sent?.form?.get("file");
    if (!(file instanceof Blob)) throw new Error("no audio forwarded");
    expect(new Uint8Array(await file.arrayBuffer())).toEqual(new Uint8Array([82, 73, 70, 70, 0, 1, 2, 3]));
    expect((await h.account(apiKey)).usage.transcriptions.used).toBe(1);
  });

  test("has its own weekly free quota", async () => {
    h = harness(); // FREE_TRANSCRIPTIONS_PER_WEEK = 2
    h.upstream.on("/groq/audio/transcriptions", () => json({ text: "ok" }));
    const { apiKey } = await h.trial();
    for (let i = 0; i < 2; i++) {
      expect(
        (await h.call("POST", "/v1/audio/transcriptions", { key: apiKey, body: form({ file: wav() }) }))
          .status,
      ).toBe(200);
    }
    const res = await h.call("POST", "/v1/audio/transcriptions", {
      key: apiKey,
      body: form({ file: wav() }),
    });
    expect(res.status).toBe(402);
    expect((await errorOf(res)).message).toContain("transcriptions");
    expect((await h.account(apiKey)).usage.compiles.used).toBe(0);
  });

  test("rejects missing audio, unknown models and bad fields without charging", async () => {
    h = harness();
    const { apiKey } = await h.trial();
    const cases: [RequestInit["body"], number][] = [
      [form({ model: "sotto-transcribe" }), 400],
      [form({ file: wav(), model: "whisper-1" }), 404],
      [form({ file: wav(), language: "English" }), 400],
      [form({ file: wav(), response_format: "srt" }), 400],
      ["not a form", 400],
    ];
    for (const [body, status] of cases) {
      expect((await h.call("POST", "/v1/audio/transcriptions", { key: apiKey, body })).status).toBe(status);
    }
    expect(h.upstream.requests).toHaveLength(0);
    expect((await h.account(apiKey)).usage.transcriptions.used).toBe(0);
  });

  test("upstream failure refunds the request", async () => {
    h = harness();
    h.upstream.on("/groq/audio/transcriptions", () => new Response("down", { status: 503 }));
    const { apiKey } = await h.trial();
    const res = await h.call("POST", "/v1/audio/transcriptions", {
      key: apiKey,
      body: form({ file: wav() }),
    });
    expect(res.status).toBe(502);
    expect((await h.account(apiKey)).usage.transcriptions.used).toBe(0);
  });
});
