/**
 * The only way core talks to a model. Implemented by @sotto/providers for every backend
 * (OpenRouter, Anthropic, OpenAI, Groq, Gemini, Sotto Cloud, Ollama, LM Studio, any OpenAI-compatible URL).
 * Core must never import a provider SDK.
 */
export interface LLM {
  /** "<provider>/<model>", e.g. "openrouter/anthropic/claude-sonnet-5-5", "ollama/qwen3:8b". */
  readonly id: string;
  complete(request: LLMRequest): Promise<LLMResponse>;
}

export interface LLMRequest {
  system: string;
  messages: LLMMessage[];
  /** When set, the response text must be JSON matching this schema. Providers use native structured output where available, else instruct + validate. */
  jsonSchema?: { name: string; schema: Record<string, unknown> };
  maxTokens?: number;
  temperature?: number;
  signal?: AbortSignal;
  /**
   * How many leading messages are, with the system prompt, byte-identical on every call (fixed examples).
   * Providers with explicit prompt caching (Anthropic, directly and via OpenRouter) mark the end of that
   * prefix so repeat calls read it from cache; 0 marks the system prompt alone. Others ignore it.
   */
  cachePrefix?: number;
}

export interface LLMMessage {
  role: "user" | "assistant";
  content: string;
}

export interface LLMResponse {
  text: string;
  usage?: { inputTokens: number; outputTokens: number };
  /** Wall time for the call, measured by the provider wrapper. */
  ms: number;
}

export type ProviderKind =
  | "sotto-cloud"
  | "openrouter"
  | "anthropic"
  | "openai"
  | "groq"
  | "gemini"
  | "ollama"
  | "lmstudio"
  | "openai-compatible";

export interface ProviderInfo {
  kind: ProviderKind;
  /** Human label: "Ollama (local)". */
  label: string;
  local: boolean;
  /** True when credentials / server are present and a test call succeeded or is expected to. */
  available: boolean;
  baseUrl?: string;
  models: ModelInfo[];
}

export interface ModelInfo {
  /** Provider-scoped id, e.g. "qwen3:8b". */
  id: string;
  label?: string;
  contextWindow?: number;
  /** Rough suitability for the compile step, set by the providers package from known model metadata. */
  tier?: "fast" | "balanced" | "best";
}

export interface TranscribeRequest {
  /** 16 kHz mono PCM or a container the provider accepts (wav, m4a, webm). */
  audio: Uint8Array;
  mimeType: string;
  /** Vocabulary hints: repo names, identifiers, lexicon terms. */
  prompt?: string;
  language?: string;
}
