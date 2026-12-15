import type { D1Database } from "./d1.ts";

/** Worker bindings: `[vars]` from wrangler.toml plus secrets set with `wrangler secret put`. All strings. */
export interface Env {
  DB: D1Database;

  PUBLIC_URL?: string;
  OPENROUTER_BASE_URL: string;
  GROQ_BASE_URL: string;
  STRIPE_API_BASE: string;
  CHAT_MODELS: string;
  TRANSCRIPTION_MODEL: string;
  FREE_COMPILES_PER_WEEK: string;
  FREE_TRANSCRIPTIONS_PER_WEEK: string;
  PRO_REQUESTS_PER_DAY: string;
  REQUESTS_PER_MINUTE: string;
  TRIALS_PER_IP_PER_DAY: string;
  MAX_DEVICES_PER_LICENSE: string;

  OPENROUTER_API_KEY?: string;
  GROQ_API_KEY?: string;
  HASH_SECRET?: string;
  STRIPE_SECRET_KEY?: string;
  STRIPE_WEBHOOK_SECRET?: string;
  STRIPE_PRICE_MONTHLY?: string;
  STRIPE_PRICE_YEARLY?: string;
}

export type Plan = "free" | "pro";

export interface ChatModel {
  /** What clients send as `model`, e.g. "sotto-fast". */
  id: string;
  /** OpenRouter model slug it maps to. */
  upstream: string;
  label: string;
  tier: "fast" | "balanced" | "best";
  contextWindow: number;
  plans: Plan[];
}

export interface TranscriptionModel {
  id: string;
  upstream: string;
  label: string;
}

export interface Config {
  /** Origin for Stripe return links; null means "the origin the request came in on". */
  publicUrl: string | null;
  openRouterBaseUrl: string;
  groqBaseUrl: string;
  stripeApiBase: string;
  chatModels: ChatModel[];
  transcriptionModel: TranscriptionModel;
  freeCompilesPerWeek: number;
  freeTranscriptionsPerWeek: number;
  proRequestsPerDay: number;
  requestsPerMinute: number;
  trialsPerIpPerDay: number;
  maxDevicesPerLicense: number;
}

/**
 * Parses the vars once per request. A misconfigured deploy fails loudly on the first request
 * with the variable's name, rather than serving with a silent default.
 */
export function parseConfig(env: Env): Config {
  return {
    publicUrl: env.PUBLIC_URL ? url(env.PUBLIC_URL, "PUBLIC_URL") : null,
    openRouterBaseUrl: url(env.OPENROUTER_BASE_URL, "OPENROUTER_BASE_URL"),
    groqBaseUrl: url(env.GROQ_BASE_URL, "GROQ_BASE_URL"),
    stripeApiBase: url(env.STRIPE_API_BASE, "STRIPE_API_BASE"),
    chatModels: chatModels(env.CHAT_MODELS),
    transcriptionModel: transcriptionModel(env.TRANSCRIPTION_MODEL),
    freeCompilesPerWeek: count(env, "FREE_COMPILES_PER_WEEK"),
    freeTranscriptionsPerWeek: count(env, "FREE_TRANSCRIPTIONS_PER_WEEK"),
    proRequestsPerDay: count(env, "PRO_REQUESTS_PER_DAY"),
    requestsPerMinute: count(env, "REQUESTS_PER_MINUTE"),
    trialsPerIpPerDay: count(env, "TRIALS_PER_IP_PER_DAY"),
    maxDevicesPerLicense: count(env, "MAX_DEVICES_PER_LICENSE"),
  };
}

export class ConfigError extends Error {}

type VarName = {
  [K in keyof Env]-?: Env[K] extends string ? K : never;
}[keyof Env];

function url(value: string | undefined, name: string): string {
  if (value === undefined || !/^https?:\/\/[^\s]+$/.test(value))
    throw new ConfigError(`${name} must be an http(s) URL`);
  return value.replace(/\/+$/, "");
}

function count(env: Env, name: VarName): number {
  const n = Number(env[name]);
  if (!Number.isInteger(n) || n < 0) throw new ConfigError(`${name} must be a whole number`);
  return n;
}

function chatModels(raw: string | undefined): ChatModel[] {
  const list: unknown = safeJson(raw ?? "");
  if (!Array.isArray(list) || list.length === 0)
    throw new ConfigError("CHAT_MODELS must be a non-empty JSON array");
  return list.map((m: unknown, i) => {
    const o = record(m, `CHAT_MODELS[${i}]`);
    const tier = o.tier;
    if (tier !== "fast" && tier !== "balanced" && tier !== "best") {
      throw new ConfigError(`CHAT_MODELS[${i}].tier must be fast, balanced or best`);
    }
    const plans = o.plans;
    if (!Array.isArray(plans) || plans.length === 0 || !plans.every((p) => p === "free" || p === "pro")) {
      throw new ConfigError(`CHAT_MODELS[${i}].plans must list "free" and/or "pro"`);
    }
    const contextWindow = o.contextWindow;
    if (typeof contextWindow !== "number" || !Number.isInteger(contextWindow) || contextWindow <= 0) {
      throw new ConfigError(`CHAT_MODELS[${i}].contextWindow must be a positive integer`);
    }
    return {
      id: str(o.id, `CHAT_MODELS[${i}].id`),
      upstream: str(o.upstream, `CHAT_MODELS[${i}].upstream`),
      label: str(o.label, `CHAT_MODELS[${i}].label`),
      tier,
      contextWindow,
      plans: plans as Plan[],
    };
  });
}

function transcriptionModel(raw: string | undefined): TranscriptionModel {
  const o = record(safeJson(raw ?? ""), "TRANSCRIPTION_MODEL");
  return {
    id: str(o.id, "TRANSCRIPTION_MODEL.id"),
    upstream: str(o.upstream, "TRANSCRIPTION_MODEL.upstream"),
    label: str(o.label, "TRANSCRIPTION_MODEL.label"),
  };
}

function safeJson(raw: string): unknown {
  try {
    return JSON.parse(raw);
  } catch {
    return undefined;
  }
}

function record(value: unknown, name: string): Record<string, unknown> {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    throw new ConfigError(`${name} must be a JSON object`);
  }
  return value as Record<string, unknown>;
}

function str(value: unknown, name: string): string {
  if (typeof value !== "string" || value.length === 0)
    throw new ConfigError(`${name} must be a non-empty string`);
  return value;
}
