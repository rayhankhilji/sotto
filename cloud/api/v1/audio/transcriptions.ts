// OpenAI-compatible speech-to-text proxy → Groq Whisper, metered per device/license.
import { assertWordsLeft, clientIP, fail, HttpError, identify, json, rateLimit, recordWords, SPEECH_MODELS, wordCount } from "../../../lib/core.ts";

export async function POST(req: Request) {
  try {
    const caller = await identify(req);
    await rateLimit(`ip:${clientIP(req)}`, 120);
    await rateLimit(`dev:${caller.device}`, 40);
    await assertWordsLeft(caller);

    const form = await req.formData();
    const file = form.get("file");
    if (!(file instanceof Blob)) throw new HttpError(400, "Missing audio file.");
    if (file.size > 4_000_000) throw new HttpError(413, "Recording too long for one request.");
    const model = String(form.get("model") ?? "whisper-large-v3-turbo");
    if (!SPEECH_MODELS.has(model)) throw new HttpError(400, "Unsupported model.");

    const upstream = new FormData();
    upstream.set("file", file, (file as File).name || "speech.m4a");
    upstream.set("model", model);
    upstream.set("response_format", "json");
    upstream.set("temperature", "0");
    for (const field of ["language", "prompt"]) {
      const v = form.get(field);
      if (typeof v === "string" && v) upstream.set(field, v.slice(0, 1000));
    }

    const res = await fetch("https://api.groq.com/openai/v1/audio/transcriptions", {
      method: "POST",
      headers: { authorization: `Bearer ${process.env.GROQ_API_KEY}` },
      body: upstream,
    });
    if (!res.ok) {
      console.error("groq stt", res.status, await res.text());
      throw new HttpError(res.status === 429 ? 429 : 502, "Transcription is busy, try again.");
    }
    const { text = "" } = (await res.json()) as { text?: string };
    const words = wordCount(text);
    await recordWords(caller, words);
    return json({ text }, 200, { "x-sotto-words": String(words), "x-sotto-plan": caller.plan });
  } catch (err) {
    return fail(err);
  }
}
