import type { ProviderKind, TranscribeRequest } from "@sotto/contracts";
import { PROVIDERS } from "./catalog.ts";
import { ProviderError } from "./errors.ts";
import { apiBase, type Fetch, hintFor, requestJson } from "./http.ts";
import { missingBaseUrl } from "./llm.ts";

export type TranscribeKind = Extract<ProviderKind, "sotto-cloud" | "groq" | "openai">;

/** In the default order: Sotto Cloud first (SOTTO.md §3), then the user's own keys. */
export const TRANSCRIBE_KINDS: readonly TranscribeKind[] = ["sotto-cloud", "groq", "openai"];

/**
 * Groq: whisper-large-v3-turbo, `prompt` limited to 224 tokens. https://console.groq.com/docs/speech-to-text
 * OpenAI: gpt-transcribe; `languages` replaces the old singular `language`.
 * https://developers.openai.com/api/docs/guides/speech-to-text
 * Sotto Cloud: OpenAI's classic multipart shape, relayed to Groq (apps/cloud/README.md), so Groq's prompt cap.
 * Its `model` is optional and the deployment names its own, so none is sent.
 */
const MODELS: Record<TranscribeKind, string | undefined> = {
  "sotto-cloud": undefined,
  groq: "whisper-large-v3-turbo",
  openai: "gpt-transcribe",
};

const EXTENSIONS: Record<string, string> = {
  "audio/wav": "wav",
  "audio/x-wav": "wav",
  "audio/wave": "wav",
  "audio/mp4": "m4a",
  "audio/m4a": "m4a",
  "audio/x-m4a": "m4a",
  "audio/aac": "m4a",
  "audio/webm": "webm",
  "audio/ogg": "ogg",
  "audio/mpeg": "mp3",
  "audio/mp3": "mp3",
  "audio/flac": "flac",
};

export function isTranscribeKind(kind: string): kind is TranscribeKind {
  return (TRANSCRIBE_KINDS as readonly string[]).includes(kind);
}

export async function transcribe(
  target: { kind: TranscribeKind; apiKey: string | undefined; baseUrl?: string },
  request: TranscribeRequest,
  options: { fetch?: Fetch; signal?: AbortSignal; timeoutMs?: number } = {},
): Promise<{ text: string; ms: number }> {
  const spec = PROVIDERS[target.kind];
  if (!target.apiKey) {
    throw new ProviderError({
      kind: "auth",
      provider: target.kind,
      message: `No ${spec.label} key is set for transcription.`,
      hint: hintFor("auth", target.kind),
    });
  }
  const extension = EXTENSIONS[request.mimeType.split(";")[0]?.trim().toLowerCase() ?? ""];
  if (!extension) {
    throw new ProviderError({
      kind: "config",
      provider: target.kind,
      message: `${spec.label} can't transcribe ${request.mimeType} audio.`,
      hint: "Send wav, m4a, webm, ogg, mp3 or flac.",
    });
  }
  const started = performance.now();
  const form = new FormData();
  form.append("file", new Blob([request.audio], { type: request.mimeType }), `audio.${extension}`);
  const model = MODELS[target.kind];
  if (model) form.append("model", model);
  form.append("response_format", "json");
  if (request.prompt) {
    // Groq caps prompts at 224 tokens; ~4 chars a token leaves headroom. OpenAI rejects over-long prompts outright.
    form.append("prompt", request.prompt.slice(0, target.kind === "openai" ? 2000 : 800));
  }
  if (request.language) {
    form.append(target.kind === "openai" ? "languages[]" : "language", request.language);
  }
  const rawBase = target.baseUrl ?? spec.baseUrl;
  if (!rawBase) throw missingBaseUrl(target.kind);
  const base = apiBase(rawBase, "/v1");
  const http = {
    provider: target.kind,
    label: spec.label,
    headers: { authorization: `Bearer ${target.apiKey}` },
    timeoutMs: options.timeoutMs ?? 60_000,
    signal: options.signal,
    ...(options.fetch ? { fetch: options.fetch } : {}),
  };
  const json = await requestJson(`${base}/audio/transcriptions`, { method: "POST", body: form }, http);
  const text = json && typeof json === "object" ? (json as Record<string, unknown>).text : undefined;
  if (typeof text !== "string") {
    throw new ProviderError({
      kind: "bad_output",
      provider: target.kind,
      message: `${spec.label} returned no transcript.`,
      hint: "Try again.",
    });
  }
  return { text: text.trim(), ms: Math.round(performance.now() - started) };
}
