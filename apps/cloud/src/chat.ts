import type { ChatModel, Plan } from "./env.ts";
import { ApiError, badRequest } from "./errors.ts";

/**
 * Parses an OpenAI chat completions body into exactly what we forward. Only known fields pass;
 * features we don't offer (tools, n > 1, logprobs) are refused with a clear message instead of ignored.
 */

export const MAX_BODY_BYTES = 1_000_000;
const MAX_MESSAGES = 200;
const MAX_OUTPUT_TOKENS = 16_384;
const DEFAULT_OUTPUT_TOKENS = 4_096;

type Role = "system" | "developer" | "user" | "assistant";
type Content = string | { type: "text"; text: string }[];

export interface ChatRequest {
  model: ChatModel;
  messages: { role: Role; content: Content }[];
  responseFormat?: Record<string, unknown>;
  maxTokens: number;
  temperature?: number;
  topP?: number;
  stop?: string | string[];
  seed?: number;
  stream: boolean;
}

const UNSUPPORTED = [
  "tools",
  "tool_choice",
  "functions",
  "function_call",
  "logprobs",
  "top_logprobs",
  "audio",
];

export function parseChatRequest(body: unknown, models: ChatModel[], plan: Plan): ChatRequest {
  if (typeof body !== "object" || body === null || Array.isArray(body)) {
    throw badRequest("The request body must be a JSON object.");
  }
  const o = body as Record<string, unknown>;

  for (const field of UNSUPPORTED) {
    if (o[field] !== undefined && o[field] !== null) {
      throw badRequest(`Sotto Cloud doesn't support \`${field}\`.`, field, "unsupported_parameter");
    }
  }
  if (o.n !== undefined && o.n !== 1) throw badRequest("Sotto Cloud returns one choice; set n to 1.", "n");

  // "auto": the first model in CHAT_MODELS this plan can use, so clients needn't track the catalogue.
  const model =
    o.model === "auto" ? models.find((m) => m.plans.includes(plan)) : models.find((m) => m.id === o.model);
  if (!model) {
    throw new ApiError(
      404,
      "not_found_error",
      "model_not_found",
      `Unknown model ${JSON.stringify(o.model ?? null)}. Available: ${models.map((m) => m.id).join(", ")}.`,
      { param: "model" },
    );
  }
  if (!model.plans.includes(plan)) {
    throw new ApiError(
      403,
      "permission_error",
      "model_requires_pro",
      `${model.label} is part of Pro. Free accounts can use ${models
        .filter((m) => m.plans.includes(plan))
        .map((m) => m.id)
        .join(", ")}.`,
      { param: "model" },
    );
  }

  const request: ChatRequest = {
    model,
    messages: parseMessages(o.messages),
    maxTokens: parseMaxTokens(o.max_completion_tokens ?? o.max_tokens),
    stream: parseOptional<boolean>(o, "stream", (v) => typeof v === "boolean", "a boolean") ?? false,
  };
  const responseFormat = parseResponseFormat(o.response_format);
  if (responseFormat) request.responseFormat = responseFormat;
  const temperature = parseOptional<number>(
    o,
    "temperature",
    (v) => isNumberIn(v, 0, 2),
    "a number from 0 to 2",
  );
  if (temperature !== undefined) request.temperature = temperature;
  const topP = parseOptional<number>(o, "top_p", (v) => isNumberIn(v, 0, 1), "a number from 0 to 1");
  if (topP !== undefined) request.topP = topP;
  const seed = parseOptional<number>(o, "seed", (v) => Number.isInteger(v), "an integer");
  if (seed !== undefined) request.seed = seed;
  const stop = parseOptional<string | string[]>(
    o,
    "stop",
    (v) =>
      typeof v === "string" || (Array.isArray(v) && v.length <= 4 && v.every((s) => typeof s === "string")),
    "a string or up to four strings",
  );
  if (stop !== undefined) request.stop = stop;
  return request;
}

/** The body OpenRouter receives. `data_collection: deny` keeps prompts away from providers that train on them. */
export function upstreamChatBody(request: ChatRequest): Record<string, unknown> {
  const structured = request.responseFormat?.type === "json_schema";
  return {
    model: request.model.upstream,
    messages: request.messages,
    max_tokens: request.maxTokens,
    stream: request.stream,
    ...(request.responseFormat ? { response_format: request.responseFormat } : {}),
    ...(request.temperature !== undefined ? { temperature: request.temperature } : {}),
    ...(request.topP !== undefined ? { top_p: request.topP } : {}),
    ...(request.stop !== undefined ? { stop: request.stop } : {}),
    ...(request.seed !== undefined ? { seed: request.seed } : {}),
    // With a schema, only route to providers that actually enforce it.
    provider: { data_collection: "deny", ...(structured ? { require_parameters: true } : {}) },
  };
}

function parseMessages(value: unknown): ChatRequest["messages"] {
  if (!Array.isArray(value) || value.length === 0) {
    throw badRequest("messages must be a non-empty array.", "messages");
  }
  if (value.length > MAX_MESSAGES)
    throw badRequest(`At most ${MAX_MESSAGES} messages per request.`, "messages");
  return value.map((m: unknown, i) => {
    const param = `messages[${i}]`;
    if (typeof m !== "object" || m === null) throw badRequest(`${param} must be an object.`, param);
    const { role, content } = m as Record<string, unknown>;
    if (role !== "system" && role !== "developer" && role !== "user" && role !== "assistant") {
      throw badRequest(`${param}.role must be system, developer, user or assistant.`, `${param}.role`);
    }
    if (typeof content === "string") return { role, content };
    if (
      Array.isArray(content) &&
      content.every(
        (p: unknown) =>
          typeof p === "object" &&
          p !== null &&
          (p as Record<string, unknown>).type === "text" &&
          typeof (p as Record<string, unknown>).text === "string",
      )
    ) {
      return {
        role,
        content: content.map((p: { text: string }) => ({ type: "text" as const, text: p.text })),
      };
    }
    throw badRequest(`${param}.content must be a string or a list of text parts.`, `${param}.content`);
  });
}

function parseResponseFormat(value: unknown): Record<string, unknown> | undefined {
  if (value === undefined || value === null) return undefined;
  const param = "response_format";
  if (typeof value !== "object" || Array.isArray(value))
    throw badRequest(`${param} must be an object.`, param);
  const o = value as Record<string, unknown>;
  if (o.type === "text" || o.type === "json_object") return { type: o.type };
  if (o.type !== "json_schema")
    throw badRequest(`${param}.type must be text, json_object or json_schema.`, param);
  const spec = o.json_schema;
  if (typeof spec !== "object" || spec === null || Array.isArray(spec)) {
    throw badRequest(`${param}.json_schema must be an object with name and schema.`, `${param}.json_schema`);
  }
  const { name, schema, strict, description } = spec as Record<string, unknown>;
  if (typeof name !== "string" || !/^[A-Za-z0-9_-]{1,64}$/.test(name)) {
    throw badRequest(
      `${param}.json_schema.name must be 1–64 letters, digits, _ or -.`,
      `${param}.json_schema.name`,
    );
  }
  if (typeof schema !== "object" || schema === null || Array.isArray(schema)) {
    throw badRequest(
      `${param}.json_schema.schema must be a JSON Schema object.`,
      `${param}.json_schema.schema`,
    );
  }
  return {
    type: "json_schema",
    json_schema: {
      name,
      schema,
      ...(typeof strict === "boolean" ? { strict } : {}),
      ...(typeof description === "string" ? { description } : {}),
    },
  };
}

function parseMaxTokens(value: unknown): number {
  if (value === undefined || value === null) return DEFAULT_OUTPUT_TOKENS;
  if (typeof value !== "number" || !Number.isInteger(value) || value < 1) {
    throw badRequest("max_tokens must be a positive integer.", "max_tokens");
  }
  return Math.min(value, MAX_OUTPUT_TOKENS);
}

function parseOptional<T>(
  o: Record<string, unknown>,
  field: string,
  valid: (v: unknown) => boolean,
  expected: string,
): T | undefined {
  const value = o[field];
  if (value === undefined || value === null) return undefined;
  if (!valid(value)) throw badRequest(`${field} must be ${expected}.`, field);
  return value as T;
}

function isNumberIn(v: unknown, min: number, max: number): boolean {
  return typeof v === "number" && Number.isFinite(v) && v >= min && v <= max;
}
