/** A real local HTTP server that records requests and answers with scripted responses. */
export interface Recorded {
  method: string;
  path: string;
  headers: Headers;
  body: unknown;
  form: FormData | undefined;
}

export type Reply = (request: Recorded, index: number) => Response | Promise<Response>;

export interface FakeServer {
  url: string;
  requests: Recorded[];
  stop(): void;
}

export function fakeServer(reply: Reply): FakeServer {
  const requests: Recorded[] = [];
  const server = Bun.serve({
    port: 0,
    hostname: "127.0.0.1",
    async fetch(req) {
      const url = new URL(req.url);
      const type = req.headers.get("content-type") ?? "";
      let body: unknown;
      let form: FormData | undefined;
      if (type.includes("multipart/form-data")) form = (await req.formData()) as unknown as FormData;
      else {
        const text = await req.text();
        body = text ? JSON.parse(text) : undefined;
      }
      const recorded: Recorded = { method: req.method, path: url.pathname, headers: req.headers, body, form };
      requests.push(recorded);
      return reply(recorded, requests.length - 1);
    },
  });
  return { url: `http://127.0.0.1:${server.port}`, requests, stop: () => server.stop(true) };
}

export function json(value: unknown, status = 200, headers: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(value), {
    status,
    headers: { "content-type": "application/json", ...headers },
  });
}

export const intentSchema = {
  name: "intent",
  schema: {
    type: "object",
    properties: {
      outcome: { type: "string" },
      specifics: { type: "array", items: { type: "string" } },
    },
    required: ["outcome", "specifics"],
    additionalProperties: false,
  },
};

export const validIntent = {
  outcome: "A sunlit room in three.js",
  specifics: ["light up a wall the sun never touches"],
};
