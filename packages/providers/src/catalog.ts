import type { ModelInfo, ProviderKind } from "@sotto/contracts";

export type Wire = "openai-chat" | "openai-responses" | "anthropic" | "gemini" | "ollama";

export interface ProviderSpec {
  kind: ProviderKind;
  label: string;
  local: boolean;
  wire: Wire;
  /** Default base URL; users can override it (and must, for openai-compatible). */
  baseUrl?: string;
  /** Env var holding the key. Local providers take none. */
  envKey?: string;
  /** Where a user gets or manages a key. */
  keysUrl?: string;
  /** Model used when the user picks this provider without naming one. Local providers decide from what is installed. */
  defaultModel?: string;
  /** Models we suggest for this provider, best known first. */
  models: ModelInfo[];
}

/**
 * Hosted model ids and context windows were checked against each vendor's model list on 2026-12-15:
 * Anthropic https://platform.claude.com/docs/en/about-claude/models/overview
 * OpenAI https://developers.openai.com/api/docs/guides/latest-model/gpt-6.3-astra
 * Gemini https://aistudio.google.com/docs/models
 * Groq https://console.groq.com/docs/models
 * OpenRouter https://openrouter.ai/api/v1/models
 */
/**
 * Sotto Cloud's address once it is deployed under a chosen domain. Until then it is unset, and Sotto Cloud
 * needs SOTTO_CLOUD_URL or `endpoints["sotto-cloud"]` (apps/cloud deploys to sotto-cloud.<account>.workers.dev).
 */
export const SOTTO_CLOUD_DEFAULT_URL: string | undefined = undefined;

export const PROVIDERS: Record<ProviderKind, ProviderSpec> = {
  "sotto-cloud": {
    kind: "sotto-cloud",
    label: "Sotto Cloud",
    local: false,
    wire: "openai-chat",
    ...(SOTTO_CLOUD_DEFAULT_URL ? { baseUrl: SOTTO_CLOUD_DEFAULT_URL } : {}),
    // A per-device `sk-sotto-…` key from /v1/license/trial or /activate (`sotto cloud trial`), not the
    // typeable `SOTTO-…` licence code, which only activates a device.
    envKey: "SOTTO_CLOUD_KEY",
    // The server routes "auto" to its current compile model.
    defaultModel: "auto",
    models: [{ id: "auto", label: "Sotto Cloud", tier: "balanced" }],
  },
  openrouter: {
    kind: "openrouter",
    label: "OpenRouter",
    local: false,
    wire: "openai-chat",
    baseUrl: "https://openrouter.ai/api/v1",
    envKey: "OPENROUTER_API_KEY",
    keysUrl: "https://openrouter.ai/settings/keys",
    defaultModel: "anthropic/claude-haiku-5.5",
    models: [
      { id: "anthropic/claude-haiku-5.5", label: "Claude Haiku 5.5", contextWindow: 1_000_000, tier: "fast" },
      {
        id: "anthropic/claude-sonnet-5.5",
        label: "Claude Sonnet 5.5",
        contextWindow: 1_000_000,
        tier: "best",
      },
      { id: "openai/gpt-6.2-sol", label: "GPT-6.2 Sol", contextWindow: 1_050_000, tier: "balanced" },
      { id: "google/gemini-3.8-flash", label: "Gemini 3.8 Flash", contextWindow: 1_048_576, tier: "fast" },
      {
        id: "google/gemini-4-hydrogen",
        label: "Gemini 4 Hydrogen",
        contextWindow: 1_048_576,
        tier: "balanced",
      },
    ],
  },
  anthropic: {
    kind: "anthropic",
    label: "Anthropic",
    local: false,
    wire: "anthropic",
    baseUrl: "https://api.anthropic.com/v1",
    envKey: "ANTHROPIC_API_KEY",
    keysUrl: "https://platform.claude.com/keys/api-keys",
    defaultModel: "claude-haiku-5-5",
    models: [
      { id: "claude-haiku-5-5", label: "Claude Haiku 5.5", contextWindow: 1_000_000, tier: "fast" },
      { id: "claude-sonnet-5-5", label: "Claude Sonnet 5.5", contextWindow: 1_000_000, tier: "best" },
      { id: "claude-opus-5-5", label: "Claude Opus 5.5", contextWindow: 1_000_000, tier: "best" },
    ],
  },
  openai: {
    kind: "openai",
    label: "OpenAI",
    local: false,
    wire: "openai-responses",
    baseUrl: "https://api.openai.com/v1",
    envKey: "OPENAI_API_KEY",
    keysUrl: "https://platform.openai.com/api-keys",
    defaultModel: "gpt-6.2-sol",
    models: [
      { id: "gpt-6.2-sol", label: "GPT-6.2 Sol", contextWindow: 1_050_000, tier: "balanced" },
      { id: "gpt-6-luna", label: "GPT-6 Luna", contextWindow: 1_050_000, tier: "fast" },
      { id: "gpt-6.3-astra", label: "GPT-6.3 Astra", contextWindow: 1_050_000, tier: "best" },
    ],
  },
  groq: {
    kind: "groq",
    label: "Groq",
    local: false,
    wire: "openai-chat",
    baseUrl: "https://api.groq.com/openai/v1",
    envKey: "GROQ_API_KEY",
    keysUrl: "https://console.groq.com/keys",
    defaultModel: "openai/gpt-oss-120b",
    models: [
      { id: "openai/gpt-oss-120b", label: "GPT OSS 120B", contextWindow: 131_072, tier: "balanced" },
      { id: "openai/gpt-oss-20b", label: "GPT OSS 20B", contextWindow: 131_072, tier: "fast" },
    ],
  },
  gemini: {
    kind: "gemini",
    label: "Google Gemini",
    local: false,
    wire: "gemini",
    baseUrl: "https://generativelanguage.googleapis.com/v1beta",
    envKey: "GEMINI_API_KEY",
    keysUrl: "https://aistudio.google.com/apikey",
    defaultModel: "gemini-3.8-flash",
    models: [
      { id: "gemini-3.8-flash", label: "Gemini 3.8 Flash", contextWindow: 1_048_576, tier: "fast" },
      { id: "gemini-4-hydrogen", label: "Gemini 4 Hydrogen", contextWindow: 1_048_576, tier: "balanced" },
      { id: "gemini-4-carbon", label: "Gemini 4 Carbon", contextWindow: 1_048_576, tier: "best" },
    ],
  },
  ollama: {
    kind: "ollama",
    label: "Ollama",
    local: true,
    wire: "ollama",
    baseUrl: "http://127.0.0.1:11434",
    models: [],
  },
  lmstudio: {
    kind: "lmstudio",
    label: "LM Studio",
    local: true,
    wire: "openai-chat",
    baseUrl: "http://127.0.0.1:1234/v1",
    models: [],
  },
  "openai-compatible": {
    kind: "openai-compatible",
    label: "OpenAI-compatible server",
    local: false,
    wire: "openai-chat",
    envKey: "OPENAI_COMPATIBLE_API_KEY",
    models: [],
  },
};

export const PROVIDER_KINDS = Object.keys(PROVIDERS) as ProviderKind[];

export function isProviderKind(value: string): value is ProviderKind {
  return Object.hasOwn(PROVIDERS, value);
}

/** Hosted providers need a key; local ones and plain OpenAI-compatible servers may not. */
export function needsKey(kind: ProviderKind): boolean {
  return !PROVIDERS[kind].local && kind !== "openai-compatible";
}

/**
 * Rough compile suitability for models we only know by name (local servers, OpenRouter ids).
 * The compile step is one structured-output call over a few thousand tokens, so mid-size instruct
 * models are plenty; tiny models drift from the schema and huge ones are slow on a laptop.
 */
export function tierFor(modelId: string): ModelInfo["tier"] {
  const id = modelId.toLowerCase();
  const known = Object.values(PROVIDERS)
    .flatMap((p) => p.models)
    .find((m) => m.id.toLowerCase() === id);
  if (known?.tier) return known.tier;
  if (/(opus|sonnet|fable|mythos|astra|carbon|neon|-pro\b|max)/.test(id)) return "best";
  if (/(haiku|flash|luna|mini|nano|lite|instant)/.test(id)) return "fast";
  const size = parameterBillions(id);
  if (size === undefined) return undefined;
  if (size >= 25) return "best";
  if (size >= 7) return "balanced";
  return "fast";
}

/** "qwen3:8b" → 8, "llama-3.3-70b-versatile" → 70, "qwen4-35b-a3b" → 35. */
export function parameterBillions(modelId: string): number | undefined {
  const match = /(?:^|[^a-z0-9.])(\d+(?:\.\d+)?)b(?![a-z0-9])/i.exec(modelId.replace(/:/g, "-"));
  return match?.[1] === undefined ? undefined : Number(match[1]);
}

/** Models a local server lists that cannot chat: embeddings, rerankers, speech, image. */
export function isChatModel(modelId: string): boolean {
  return !/(embed|rerank|whisper|tts|bge-|nomic-|clip|vision-encoder|stable-diffusion|flux)/i.test(modelId);
}
