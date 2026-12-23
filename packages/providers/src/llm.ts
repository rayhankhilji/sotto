import type { LLM, LLMRequest, LLMResponse, ProviderKind } from "@sotto/contracts";
import { needsKey, PROVIDERS, type Wire } from "./catalog.ts";
import { isProviderError, ProviderError } from "./errors.ts";
import { apiBase, type Fetch, hintFor } from "./http.ts";
import { extractJson, validate } from "./schema.ts";
import {
  anthropic,
  gemini,
  isUnroutable,
  ollama,
  openaiChat,
  openaiResponses,
  type WireCall,
  type WireResult,
} from "./wire.ts";

/** Everything needed to call one model on one provider. */
export interface ProviderTarget {
  kind: ProviderKind;
  model: string;
  /** Overrides the provider's default base URL. Required for openai-compatible. */
  baseUrl?: string;
  apiKey?: string;
}

export interface LLMOptions {
  fetch?: Fetch;
  /**
   * Per request. Default 30 s hosted: a compile on a fast hosted model takes 2–6 s, so past 30 s the provider
   * is in trouble and failing over beats a longer stare at the overlay. 120 s local (cold model loads are slow).
   */
  timeoutMs?: number;
}

const WIRES: Record<Wire, (call: WireCall) => Promise<WireResult>> = {
  "openai-chat": openaiChat,
  "openai-responses": openaiResponses,
  anthropic,
  gemini,
  ollama,
};

/** Version path appended when a user gives a bare host for a server that speaks this wire. */
const VERSION_PATH: Record<Wire, string> = {
  "openai-chat": "/v1",
  "openai-responses": "/v1",
  anthropic: "/v1",
  gemini: "/v1beta",
  ollama: "",
};

/** No address for a provider that has no default one (openai-compatible, an undeployed Sotto Cloud). */
export function missingBaseUrl(kind: ProviderKind): ProviderError {
  if (kind === "sotto-cloud") {
    return new ProviderError({
      kind: "config",
      provider: kind,
      message: "Sotto Cloud has no address set.",
      hint: "Set SOTTO_CLOUD_URL to your deployment (e.g. https://sotto-cloud.<account>.workers.dev), or: sotto config set endpoints.sotto-cloud <url>",
    });
  }
  return new ProviderError({
    kind: "config",
    provider: kind,
    message: `${PROVIDERS[kind].label} needs a base URL.`,
    hint: `Set it with: sotto config set endpoints.${kind} http://host:port/v1`,
  });
}

/** The API base a target's requests go to: its own base URL or the provider's, with the wire's version path. */
export function baseUrlFor(target: Pick<ProviderTarget, "kind" | "baseUrl">): string {
  const spec = PROVIDERS[target.kind];
  const rawBase = target.baseUrl ?? spec.baseUrl;
  if (!rawBase) throw missingBaseUrl(target.kind);
  return apiBase(rawBase, VERSION_PATH[spec.wire]);
}

export function createLLM(target: ProviderTarget, options: LLMOptions = {}): LLM {
  const spec = PROVIDERS[target.kind];
  const baseUrl = baseUrlFor(target);
  if (needsKey(target.kind) && !target.apiKey) {
    throw new ProviderError({
      kind: "auth",
      provider: target.kind,
      message: `No ${spec.label} key is set.`,
      hint: hintFor("auth", target.kind),
    });
  }
  if (!target.model) {
    throw new ProviderError({
      kind: "config",
      provider: target.kind,
      message: `No ${spec.label} model was chosen.`,
      hint: "Name one, e.g. sotto config set compileModel ollama/qwen3:8b",
    });
  }
  const label =
    spec.local || target.kind === "openai-compatible" ? `${spec.label} at ${hostOf(baseUrl)}` : spec.label;
  const timeoutMs = options.timeoutMs ?? (spec.local ? 120_000 : 30_000);
  const wire = WIRES[spec.wire];

  const call = (request: LLMRequest, native: boolean): Promise<WireResult> => {
    const http = { provider: target.kind, label, timeoutMs, signal: request.signal };
    return wire({
      kind: target.kind,
      baseUrl,
      model: target.model,
      apiKey: target.apiKey,
      request,
      native,
      http: options.fetch ? { ...http, fetch: options.fetch } : http,
    });
  };

  return {
    id: `${target.kind}/${target.model}`,
    async complete(request: LLMRequest): Promise<LLMResponse> {
      const started = performance.now();
      if (!request.jsonSchema) {
        const result = await call(request, false);
        return response(result.text, result, started);
      }
      const schema = request.jsonSchema.schema;

      let result: WireResult;
      let native = true;
      try {
        result = await call(request, true);
      } catch (error) {
        // Servers that speak a wire format but not its structured-output option answer 400 (OpenRouter: 404,
        // no upstream takes response_format). Fall back once to instructing the model and validating ourselves.
        const unsupported = isProviderError(error) && error.status === 400 && error.kind === "config";
        if (!unsupported && !isUnroutable(error)) throw error;
        native = false;
        result = await call(instructed(request), false);
      }
      let parsed = extractJson(result.text);
      let problems = parsed === undefined ? ["the answer isn't JSON"] : validate(schema, parsed);
      if (problems.length > 0) {
        // One repair turn with the exact problems. Best-effort modes (Groq, small local models) drift.
        const repair: LLMRequest = {
          ...instructed(request),
          messages: [
            ...request.messages,
            { role: "assistant", content: result.text },
            {
              role: "user",
              content: `That reply doesn't match the schema (${problems.slice(0, 5).join("; ")}). Reply with only the corrected JSON.`,
            },
          ],
        };
        result = await call(repair, native);
        parsed = extractJson(result.text);
        problems = parsed === undefined ? ["the answer isn't JSON"] : validate(schema, parsed);
      }
      if (problems.length > 0) {
        throw new ProviderError({
          kind: "bad_output",
          provider: target.kind,
          message: `${label} (${target.model}) answered, but not in the expected shape: ${problems.slice(0, 3).join("; ")}.`,
          hint: hintFor("bad_output", target.kind),
        });
      }
      return response(JSON.stringify(parsed), result, started);
    },
  };
}

function instructed(request: LLMRequest): LLMRequest {
  const schema = request.jsonSchema;
  if (!schema) return request;
  return {
    ...request,
    system: `${request.system}\n\nReply with only a JSON object that matches this JSON Schema. No prose, no code fences.\n${JSON.stringify(schema.schema)}`,
  };
}

function response(text: string, result: WireResult, started: number): LLMResponse {
  const ms = Math.round(performance.now() - started);
  return result.usage ? { text, usage: result.usage, ms } : { text, ms };
}

function hostOf(url: string): string {
  try {
    return new URL(url).host;
  } catch {
    return url;
  }
}

/** A real round trip with structured output, the same path compiling uses. */
export async function checkModel(
  llm: LLM,
  signal?: AbortSignal,
): Promise<{ ok: boolean; ms: number; error?: string }> {
  const started = performance.now();
  try {
    const request: LLMRequest = {
      system: "You check that a model connection works.",
      messages: [{ role: "user", content: 'Reply with {"ok": true}.' }],
      jsonSchema: {
        name: "check",
        schema: {
          type: "object",
          properties: { ok: { type: "boolean" } },
          required: ["ok"],
          additionalProperties: false,
        },
      },
      // Room for thinking models' reasoning; a working model answers in a few tokens.
      maxTokens: 512,
    };
    if (signal) request.signal = signal;
    await llm.complete(request);
    return { ok: true, ms: Math.round(performance.now() - started) };
  } catch (error) {
    const message = isProviderError(error) ? `${error.message} ${error.hint}` : String(error);
    return { ok: false, ms: Math.round(performance.now() - started), error: message };
  }
}
