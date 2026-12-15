/**
 * A local OpenAI-compatible server standing in for a model, so the CLI, daemon and MCP server run
 * end to end (core → providers → HTTP) without credentials. It answers the intent call with a valid
 * intent, asks a question when the ramble says "or maybe", and stalls when it says "slowly".
 */
export interface FakeModel {
  url: string;
  calls: number;
  stop(): void;
}

export function fakeModel(): FakeModel {
  const state = { calls: 0 };
  const server = Bun.serve({
    port: 0,
    hostname: "127.0.0.1",
    async fetch(req) {
      const path = new URL(req.url).pathname;
      if (path === "/v1/models") return Response.json({ data: [{ id: "fake", owned_by: "test" }] });
      if (path === "/v1/audio/transcriptions") {
        const form = await req.formData();
        return Response.json({ text: `heard ${(form.get("file") as File | null)?.size ?? 0} bytes` });
      }
      if (path !== "/v1/chat/completions") return new Response("not found", { status: 404 });
      state.calls++;
      const body = (await req.json()) as {
        messages: { role: string; content: string }[];
        response_format?: unknown;
      };
      const said = body.messages.at(-1)?.content ?? "";
      if (said.includes("slowly")) await Bun.sleep(1500);
      const content = body.response_format === undefined ? "plain reply" : JSON.stringify(intentFor(said));
      return Response.json({
        choices: [{ message: { role: "assistant", content }, finish_reason: "stop" }],
        usage: { prompt_tokens: 100, completion_tokens: 50 },
      });
    },
  });
  return {
    url: `http://127.0.0.1:${server.port}`,
    get calls() {
      return state.calls;
    },
    stop: () => server.stop(true),
  };
}

function intentFor(said: string) {
  const ask = said.includes("or maybe");
  const check = said.includes('"ok"');
  if (check) return { ok: true };
  return {
    outcome: "Make the room feel sunlit, in the browser.",
    symptom: "",
    specifics: said.includes("a wall the sun never touches") ? ["a wall the sun never touches"] : [],
    constraints: [],
    avoid: [],
    doneWhen: ["The far wall is lit by bounced light."],
    keep: [],
    suggestions: [],
    scope: "normal",
    terms: [],
    question: ask ? "Should the light move with the time of day?" : "",
    options: ask ? ["Fixed afternoon light", "A full day cycle"] : [],
    why: ask ? "A day cycle needs realtime lighting; fixed light can be baked." : "",
  };
}
