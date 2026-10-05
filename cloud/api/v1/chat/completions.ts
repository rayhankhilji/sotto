// OpenAI-compatible chat proxy → Groq, streamed straight through.
import { assertLLMCallAllowed, clientIP, fail, HttpError, identify, rateLimit, TEXT_MODELS } from "../../../lib/core.ts";

export async function POST(req: Request) {
  try {
    const caller = await identify(req);
    await rateLimit(`ip:${clientIP(req)}`, 120);
    await rateLimit(`dev:${caller.device}`, 40);
    await assertLLMCallAllowed(caller);

    const body = (await req.json()) as Record<string, unknown>;
    const model = String(body.model ?? "");
    if (!TEXT_MODELS.has(model)) throw new HttpError(400, "Unsupported model.");
    const messages = body.messages;
    if (!Array.isArray(messages) || messages.length === 0 || messages.length > 40) throw new HttpError(400, "Invalid messages.");
    if (JSON.stringify(messages).length > 60_000) throw new HttpError(413, "Message too long.");

    const upstream: Record<string, unknown> = {
      model,
      messages,
      stream: body.stream !== false,
      temperature: Math.min(1.5, Math.max(0, Number(body.temperature ?? 0.2))),
      max_completion_tokens: Math.min(3000, Number(body.max_completion_tokens ?? 1024)),
    };
    // Reasoning knobs only exist on gpt-oss; other models reject them.
    if (model.startsWith("openai/gpt-oss")) {
      upstream.reasoning_effort = "low";
      upstream.include_reasoning = false;
    }
    const res = await fetch("https://api.groq.com/openai/v1/chat/completions", {
      method: "POST",
      headers: { authorization: `Bearer ${process.env.GROQ_API_KEY}`, "content-type": "application/json" },
      body: JSON.stringify(upstream),
    });
    if (!res.ok || !res.body) {
      console.error("groq chat", res.status, await res.text());
      throw new HttpError(res.status === 429 ? 429 : 502, "Rewriting is busy, try again.");
    }
    return new Response(res.body, {
      status: 200,
      headers: {
        "content-type": res.headers.get("content-type") ?? "text/event-stream",
        "cache-control": "no-cache",
        "x-sotto-plan": caller.plan,
      },
    });
  } catch (err) {
    return fail(err);
  }
}
