import type { LLMRequest, ProviderKind } from "@sotto/contracts";
import { isProviderError, ProviderError } from "./errors.ts";
import { type HttpOptions, hintFor, requestJson } from "./http.ts";
import { isStrictCompatible } from "./schema.ts";

/** One model call in a vendor's wire format. The caller handles instruct-mode prompting and validation. */
export interface WireCall {
  kind: ProviderKind;
  baseUrl: string;
  model: string;
  apiKey: string | undefined;
  request: LLMRequest;
  /** Attach request.jsonSchema using the API's native structured output. */
  native: boolean;
  http: HttpOptions;
}

export interface WireResult {
  text: string;
  usage?: { inputTokens: number; outputTokens: number };
}

type Json = Record<string, unknown>;

/**
 * Sampling temperature is only sent where the API still honours it. Anthropic's 2026-10-21 version
 * rejects it, OpenAI reasoning models reject it, Gemini 4 ignores it, and OpenRouter with
 * require_parameters would refuse to route to providers that drop it.
 */
const TEMPERATURE_OK: ReadonlySet<ProviderKind> = new Set([
  "groq",
  "ollama",
  "lmstudio",
  "openai-compatible",
]);

/**
 * Chat Completions: OpenRouter, Groq, LM Studio, llama.cpp, Sotto Cloud, any OpenAI-compatible server.
 * OpenRouter structured outputs: https://openrouter.ai/docs/guides/features/structured-outputs
 * Groq structured outputs (strict only on some models): https://console.groq.com/docs/structured-outputs
 * LM Studio: https://lmstudio.ai/docs/developer/openai-compat/structured-output
 */
/**
 * OpenRouter's 404 when no upstream for the model takes every parameter sent (with
 * provider.require_parameters): the model doesn't reason, or doesn't do structured output.
 */
export function isUnroutable(error: unknown): boolean {
  return isProviderError(error) && error.status === 404 && /requested parameters/i.test(error.message);
}

export async function openaiChat(call: WireCall): Promise<WireResult> {
  const { request } = call;
  const body: Json = {
    model: call.model,
    messages: [{ role: "system", content: request.system }, ...request.messages],
    stream: false,
  };
  if (request.maxTokens !== undefined) body.max_tokens = request.maxTokens;
  if (request.temperature !== undefined && TEMPERATURE_OK.has(call.kind))
    body.temperature = request.temperature;
  if (call.native && request.jsonSchema) {
    body.response_format = {
      type: "json_schema",
      json_schema: {
        name: request.jsonSchema.name,
        strict: call.kind !== "groq" && isStrictCompatible(request.jsonSchema.schema),
        schema: request.jsonSchema.schema,
      },
    };
    // Route only to OpenRouter upstreams that honour response_format.
    if (call.kind === "openrouter") body.provider = { require_parameters: true };
  }
  // Thinking models (Gemini 3.8+, gpt-oss) otherwise spend the whole token budget reasoning about a short
  // extraction and stop with finish_reason "length". Low is accepted wherever reasoning is; models that
  // don't reason are retried without it below. https://openrouter.ai/docs/guides/best-practices/reasoning-tokens
  if (call.kind === "openrouter") body.reasoning = { effort: "low" };
  const headers: Record<string, string> = { ...call.http.headers };
  if (call.apiKey) headers.authorization = `Bearer ${call.apiKey}`;
  if (call.kind === "openrouter") headers["x-title"] = "Sotto";

  const send = () =>
    requestJson(
      `${call.baseUrl}/chat/completions`,
      { method: "POST", body: JSON.stringify(body) },
      { ...call.http, headers },
    );
  let json: unknown;
  try {
    json = await send();
  } catch (error) {
    if (!(body.reasoning && isUnroutable(error))) throw error;
    delete body.reasoning;
    json = await send();
  }
  const choice = first(field(json, "choices"));
  const message = field(choice, "message");
  const refusal = field(message, "refusal");
  if (typeof refusal === "string" && refusal) throw refused(call, refusal);
  const text = textOf(field(message, "content"));
  if (field(choice, "finish_reason") === "length" && !text.trim().endsWith("}")) throw truncated(call);
  return withUsage(text, field(json, "usage"), "prompt_tokens", "completion_tokens");
}

/**
 * OpenAI Responses API (recommended for new projects; Chat Completions stays supported).
 * https://developers.openai.com/api/docs/guides/migrate-to-responses
 * Structured outputs via text.format: https://developers.openai.com/api/docs/guides/structured-outputs
 * From GPT-6.2 the reusable instructions go in a developer message as the first input item:
 * https://developers.openai.com/api/docs/guides/latest-model/gpt-6.2-astra#whats-new
 */
export async function openaiResponses(call: WireCall): Promise<WireResult> {
  const { request } = call;
  const body: Json = {
    model: call.model,
    input: [{ role: "developer", content: request.system }, ...request.messages],
    // Compiling is a short extraction; low effort keeps it fast. Every GPT-6.x model accepts "low".
    reasoning: { effort: "low" },
    store: false,
  };
  if (request.maxTokens !== undefined) body.max_output_tokens = request.maxTokens;
  if (call.native && request.jsonSchema) {
    body.text = {
      format: {
        type: "json_schema",
        name: request.jsonSchema.name,
        schema: request.jsonSchema.schema,
        strict: isStrictCompatible(request.jsonSchema.schema),
      },
    };
  }
  const json = await requestJson(
    `${call.baseUrl}/responses`,
    { method: "POST", body: JSON.stringify(body) },
    { ...call.http, headers: { ...call.http.headers, authorization: `Bearer ${call.apiKey ?? ""}` } },
  );
  const parts: string[] = [];
  for (const item of arrayOf(field(json, "output"))) {
    if (field(item, "type") !== "message") continue;
    for (const content of arrayOf(field(item, "content"))) {
      const type = field(content, "type");
      if (type === "refusal") throw refused(call, String(field(content, "refusal") ?? ""));
      if (type === "output_text") parts.push(String(field(content, "text") ?? ""));
    }
  }
  if (field(json, "status") === "incomplete" && parts.join("").trim() === "") throw truncated(call);
  return withUsage(parts.join(""), field(json, "usage"), "input_tokens", "output_tokens");
}

/**
 * Anthropic Messages API, version 2026-10-21 (temperature/top_p/top_k removed in this version).
 * https://platform.claude.com/docs/en/api/versioning
 * Structured outputs via output_config.format: https://platform.claude.com/docs/en/build-with-claude/structured-outputs
 */
export async function anthropic(call: WireCall): Promise<WireResult> {
  const { request } = call;
  const body: Json = {
    model: call.model,
    max_tokens: request.maxTokens ?? 4096,
    system: request.system,
    messages: request.messages,
  };
  if (call.native && request.jsonSchema) {
    body.output_config = { format: { type: "json_schema", schema: request.jsonSchema.schema } };
  }
  const json = await requestJson(
    `${call.baseUrl}/messages`,
    { method: "POST", body: JSON.stringify(body) },
    {
      ...call.http,
      headers: { ...call.http.headers, "x-api-key": call.apiKey ?? "", "anthropic-version": "2026-10-21" },
    },
  );
  const text = arrayOf(field(json, "content"))
    .filter((block) => field(block, "type") === "text")
    .map((block) => String(field(block, "text") ?? ""))
    .join("");
  const stop = field(json, "stop_reason");
  if (stop === "refusal") throw refused(call, text);
  if (stop === "max_tokens" && call.native && request.jsonSchema) throw truncated(call);
  return withUsage(text, field(json, "usage"), "input_tokens", "output_tokens");
}

/**
 * Gemini Interactions API (generateContent is legacy). Stateless: we send the whole history and store: false.
 * https://aistudio.google.com/docs/interactions-overview
 * https://aistudio.google.com/docs/text-generation#stateless-conversations
 * Structured output via response_format: https://aistudio.google.com/docs/structured-output
 */
export async function gemini(call: WireCall): Promise<WireResult> {
  const { request } = call;
  const body: Json = {
    model: call.model,
    system_instruction: request.system,
    input: request.messages.map((m) =>
      m.role === "user"
        ? { type: "user_input", content: [{ type: "text", text: m.content }] }
        : { type: "model_output", content: [{ type: "text", text: m.content }] },
    ),
    store: false,
  };
  if (request.maxTokens !== undefined) body.generation_config = { max_output_tokens: request.maxTokens };
  if (call.native && request.jsonSchema) {
    body.response_format = { type: "text", mime_type: "application/json", schema: request.jsonSchema.schema };
  }
  const json = await requestJson(
    `${call.baseUrl}/interactions`,
    { method: "POST", body: JSON.stringify(body) },
    {
      ...call.http,
      headers: { ...call.http.headers, "x-goog-api-key": call.apiKey ?? "", "api-revision": "2026-05-20" },
    },
  );
  // Like the SDK's output_text: the text blocks of the last model output step.
  const outputs = arrayOf(field(json, "steps")).filter((step) => field(step, "type") === "model_output");
  const last = outputs[outputs.length - 1];
  const text = arrayOf(field(last, "content"))
    .filter((c) => field(c, "type") === "text")
    .map((c) => String(field(c, "text") ?? ""))
    .join("");
  return withUsage(text, field(json, "usage"), "total_input_tokens", "total_output_tokens");
}

/**
 * Ollama native chat with a JSON schema in `format`.
 * https://docs.ollama.com/api/chat
 * https://docs.ollama.com/capabilities/structured-outputs
 */
export async function ollama(call: WireCall): Promise<WireResult> {
  const { request } = call;
  const options: Json = {};
  if (request.temperature !== undefined) options.temperature = request.temperature;
  if (request.maxTokens !== undefined) options.num_predict = request.maxTokens;
  const body: Json = {
    model: call.model,
    messages: [{ role: "system", content: request.system }, ...request.messages],
    stream: false,
    options,
  };
  // `think` is left unset: accepted values differ per model (gpt-oss takes only levels), and
  // thinking text arrives in its own field, so `content` stays clean either way.
  if (call.native && request.jsonSchema) body.format = request.jsonSchema.schema;
  const json = await requestJson(
    `${call.baseUrl}/api/chat`,
    { method: "POST", body: JSON.stringify(body) },
    call.http,
  );
  const text = textOf(field(field(json, "message"), "content"));
  return withUsage(text, json, "prompt_eval_count", "eval_count");
}

function refused(call: WireCall, detail: string): ProviderError {
  return new ProviderError({
    kind: "bad_output",
    provider: call.kind,
    message: `${call.http.label} declined to answer${detail ? `: ${detail.slice(0, 200)}` : "."}`,
    hint: "Rephrase and try again, or pick another model.",
  });
}

function truncated(call: WireCall): ProviderError {
  return new ProviderError({
    kind: "bad_output",
    provider: call.kind,
    message: `${call.http.label} ran out of room before finishing its answer.`,
    hint: hintFor("bad_output", call.kind),
  });
}

function withUsage(text: string, usage: unknown, inKey: string, outKey: string): WireResult {
  const input = field(usage, inKey);
  const output = field(usage, outKey);
  if (typeof input === "number" && typeof output === "number") {
    return { text, usage: { inputTokens: input, outputTokens: output } };
  }
  return { text };
}

function field(value: unknown, key: string): unknown {
  return value && typeof value === "object" && !Array.isArray(value)
    ? (value as Record<string, unknown>)[key]
    : undefined;
}

function arrayOf(value: unknown): unknown[] {
  return Array.isArray(value) ? value : [];
}

function first(value: unknown): unknown {
  return Array.isArray(value) ? value[0] : undefined;
}

/** Content may be a string or an array of parts depending on the server. */
function textOf(content: unknown): string {
  if (typeof content === "string") return content;
  return arrayOf(content)
    .map((part) => (typeof part === "string" ? part : String(field(part, "text") ?? "")))
    .join("");
}
