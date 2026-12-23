/**
 * A local OpenAI-compatible model server for end-to-end runs. It answers structured-output requests with
 * an object that satisfies the request's JSON Schema, built from the speaker's own words, so the real
 * compiler pipeline (validation, render, fidelity) runs unchanged. Plain requests get the ramble back.
 */

export interface RecordedChat {
  path: string;
  authorization: string | null;
  body: Record<string, unknown>;
}

export interface FakeModel {
  /** Base URL including /v1, as an OpenAI-compatible client expects. */
  baseUrl: string;
  modelId: string;
  requests: RecordedChat[];
  /** The next `times` chat requests fail with this HTTP status. */
  failNext(status: number, times?: number): void;
  stop(): void;
}

export function startFakeModel(modelId = "fake-compiler"): FakeModel {
  const requests: RecordedChat[] = [];
  let failures: { status: number; left: number } | null = null;

  const server = Bun.serve({
    port: 0,
    hostname: "127.0.0.1",
    async fetch(req) {
      const path = new URL(req.url).pathname;
      if (req.method === "GET" && path === "/v1/models") {
        return Response.json({ object: "list", data: [{ id: modelId, object: "model", owned_by: "fake" }] });
      }
      if (req.method !== "POST" || path !== "/v1/chat/completions") {
        return Response.json({ error: { message: `no route ${req.method} ${path}` } }, { status: 404 });
      }
      const body = (await req.json()) as Record<string, unknown>;
      requests.push({ path, authorization: req.headers.get("authorization"), body });
      if (failures && failures.left > 0) {
        failures.left--;
        return Response.json(
          { error: { message: "fake failure", type: "server_error" } },
          { status: failures.status },
        );
      }
      const content = answer(body);
      if (body.stream === true) {
        const chunk = {
          id: "fake",
          object: "chat.completion.chunk",
          model: modelId,
          choices: [{ index: 0, delta: { content } }],
        };
        return new Response(`data: ${JSON.stringify(chunk)}\n\ndata: [DONE]\n\n`, {
          headers: { "content-type": "text/event-stream" },
        });
      }
      return Response.json({
        id: "fake",
        object: "chat.completion",
        model: modelId,
        choices: [{ index: 0, message: { role: "assistant", content }, finish_reason: "stop" }],
        usage: { prompt_tokens: 100, completion_tokens: 50, total_tokens: 150 },
      });
    },
  });

  return {
    baseUrl: `http://127.0.0.1:${server.port}/v1`,
    modelId,
    requests,
    failNext: (status, times = 1) => {
      failures = { status, left: times };
    },
    stop: () => server.stop(true),
  };
}

function answer(body: Record<string, unknown>): string {
  const messages = Array.isArray(body.messages)
    ? (body.messages as { role?: string; content?: unknown }[])
    : [];
  const lastUser = [...messages].reverse().find((m) => m.role === "user");
  const text = typeof lastUser?.content === "string" ? lastUser.content : "";
  const ramble = /<ramble>([\s\S]*?)<\/ramble>/.exec(text)?.[1]?.trim() ?? text.trim();

  const format = body.response_format as { type?: string; json_schema?: { schema?: unknown } } | undefined;
  const schema = format?.type === "json_schema" ? format.json_schema?.schema : undefined;
  if (!schema) return ramble;
  return JSON.stringify(fill(schema, intentHints(ramble)));
}

/**
 * Fields a compile schema gets from the speaker's words: the authored `prompt` (the ramble, tidied) or the
 * structured-brief fields; everything else gets its type's empty value.
 */
export function intentHints(ramble: string): Record<string, unknown> {
  const clauses = ramble
    .split(/,|\.|;|\band then\b|\bbut\b|\bso\b/i)
    .map((c) => c.replace(/^\s*(ok|okay|so|um+|uh+|like|and|i want|i'd like)\b[\s,]*/gi, "").trim())
    .filter((c) => c.split(/\s+/).length >= 3);
  const specific = clauses.reduce((a, b) => (b.length > a.length ? b : a), clauses[0] ?? ramble);
  const first = clauses[0] ?? ramble;
  const said = ramble.replace(/^\s*(ok|okay|so|um+|uh+)\b[\s,]*/gi, "").trim();
  return {
    prompt: `${said}.`,
    outcome: `${first.charAt(0).toUpperCase()}${first.slice(1)}.`,
    specifics: specific ? [specific] : [],
    // Echoes the first clause, not the specific: the compiler drops a specific another field already says.
    doneWhen: [`Running it shows ${first}.`],
    scope: "normal",
  };
}

/** A value satisfying `schema` (the subset structured-output schemas use), preferring `hints` for top-level keys. */
export function fill(schema: unknown, hints: Record<string, unknown> = {}): unknown {
  if (typeof schema !== "object" || schema === null) return null;
  const s = schema as Record<string, unknown>;
  if (Array.isArray(s.enum)) return s.enum[0];
  const type = Array.isArray(s.type) ? s.type[0] : s.type;
  switch (type) {
    case "object": {
      const properties = (s.properties ?? {}) as Record<string, unknown>;
      const out: Record<string, unknown> = {};
      for (const [key, sub] of Object.entries(properties)) {
        const hint = hints[key];
        out[key] = hint !== undefined && matches(sub, hint) ? hint : fill(sub);
      }
      return out;
    }
    case "array":
      return [];
    case "string":
      return "";
    case "number":
    case "integer":
      return 0;
    case "boolean":
      return false;
    default:
      return null;
  }
}

function matches(schema: unknown, value: unknown): boolean {
  const s = (schema ?? {}) as Record<string, unknown>;
  if (Array.isArray(s.enum)) return s.enum.includes(value);
  if (s.type === "string") return typeof value === "string";
  if (s.type === "array") return Array.isArray(value) && value.every((v) => matches(s.items, v));
  return false;
}
