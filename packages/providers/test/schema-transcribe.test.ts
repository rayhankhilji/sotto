import { afterEach, describe, expect, test } from "bun:test";
import { extractJson, isStrictCompatible, TRANSCRIBE_KINDS, transcribe, validate } from "../src/index.ts";
import { type FakeServer, fakeServer, intentSchema, json } from "./fake-server.ts";

describe("validate", () => {
  test("accepts a matching value and reports precise paths otherwise", () => {
    expect(validate(intentSchema.schema, { outcome: "x", specifics: ["a"] })).toEqual([]);
    expect(validate(intentSchema.schema, { outcome: 1, specifics: ["a", 2], extra: true })).toEqual([
      "$.outcome must be string",
      "$.specifics[1] must be string",
      "$.extra isn't allowed",
    ]);
  });

  test("enums, nullable unions and anyOf", () => {
    const schema = {
      type: "object",
      properties: {
        scope: { enum: ["minimal", "normal", "ambitious"] },
        question: { type: ["string", "null"] },
        answer: { anyOf: [{ type: "string" }, { type: "array", items: { type: "string" } }] },
      },
    };
    expect(validate(schema, { scope: "normal", question: null, answer: ["a"] })).toEqual([]);
    expect(validate(schema, { scope: "huge", answer: 3 })).toHaveLength(2);
  });
});

describe("isStrictCompatible", () => {
  test("only when every object requires all keys and forbids extras", () => {
    expect(isStrictCompatible(intentSchema.schema)).toBe(true);
    expect(isStrictCompatible({ type: "object", properties: { a: {} }, required: [] })).toBe(false);
    expect(
      isStrictCompatible({
        type: "object",
        properties: { inner: { type: "object", properties: { b: {} }, required: ["b"] } },
        required: ["inner"],
        additionalProperties: false,
      }),
    ).toBe(false);
  });
});

describe("extractJson", () => {
  test("plain, fenced, and wrapped in prose (braces inside strings included)", () => {
    expect(extractJson('{"a":1}')).toEqual({ a: 1 });
    expect(extractJson('```json\n{"a":2}\n```')).toEqual({ a: 2 });
    expect(extractJson('Here you go: {"a":"}{"} hope that helps')).toEqual({ a: "}{" });
    expect(extractJson("no json here")).toBeUndefined();
  });
});

describe("transcribe", () => {
  let server: FakeServer | undefined;
  afterEach(() => server?.stop());
  const audio = new Uint8Array([82, 73, 70, 70, 0, 0, 0, 0]);

  test("Groq: whisper-large-v3-turbo, singular language, trimmed prompt", async () => {
    server = fakeServer(() => json({ text: "  make the room sunlit " }));
    const result = await transcribe(
      { kind: "groq", apiKey: "gsk", baseUrl: server.url },
      { audio, mimeType: "audio/wav", prompt: "three.js ".repeat(200), language: "en" },
    );
    expect(result.text).toBe("make the room sunlit");
    const sent = server.requests[0];
    expect(sent?.path).toBe("/v1/audio/transcriptions");
    expect(sent?.headers.get("authorization")).toBe("Bearer gsk");
    expect(sent?.form?.get("model")).toBe("whisper-large-v3-turbo");
    expect(sent?.form?.get("language")).toBe("en");
    expect(String(sent?.form?.get("prompt")).length).toBe(800);
    const file = sent?.form?.get("file") as File;
    expect(file.name).toBe("audio.wav");
    expect(new Uint8Array(await file.arrayBuffer())).toEqual(audio);
  });

  test("OpenAI: gpt-transcribe with languages[]", async () => {
    server = fakeServer(() => json({ text: "hello" }));
    await transcribe(
      { kind: "openai", apiKey: "sk", baseUrl: `${server.url}/v1` },
      { audio, mimeType: "audio/mp4", language: "fr" },
    );
    const form = server.requests[0]?.form;
    expect(form?.get("model")).toBe("gpt-transcribe");
    expect(form?.getAll("languages[]")).toEqual(["fr"]);
    expect(form?.get("language")).toBeNull();
    expect((form?.get("file") as File | undefined)?.name).toBe("audio.m4a");
  });

  test("Sotto Cloud: device key, OpenAI's classic shape, the deployment picks the model", async () => {
    server = fakeServer(() => json({ text: "hello" }));
    await transcribe(
      { kind: "sotto-cloud", apiKey: "sk-sotto-1", baseUrl: server.url },
      { audio, mimeType: "audio/webm", prompt: "godot ".repeat(300), language: "en" },
    );
    const sent = server.requests[0];
    expect(sent?.path).toBe("/v1/audio/transcriptions");
    expect(sent?.headers.get("authorization")).toBe("Bearer sk-sotto-1");
    expect(sent?.form?.get("model")).toBeNull();
    expect(sent?.form?.get("language")).toBe("en");
    expect(String(sent?.form?.get("prompt")).length).toBe(800);
  });

  test("Sotto Cloud without an address says where to set one", async () => {
    await expect(
      transcribe({ kind: "sotto-cloud", apiKey: "sk-sotto-1" }, { audio, mimeType: "audio/wav" }),
    ).rejects.toMatchObject({ kind: "config", message: "Sotto Cloud has no address set." });
    expect(TRANSCRIBE_KINDS[0]).toBe("sotto-cloud");
  });

  test("unsupported audio and missing keys fail with next steps", async () => {
    await expect(
      transcribe({ kind: "groq", apiKey: "k" }, { audio, mimeType: "audio/aiff" }),
    ).rejects.toMatchObject({ kind: "config", hint: "Send wav, m4a, webm, ogg, mp3 or flac." });
    await expect(
      transcribe({ kind: "openai", apiKey: undefined }, { audio, mimeType: "audio/wav" }),
    ).rejects.toMatchObject({ kind: "auth" });
  });
});
