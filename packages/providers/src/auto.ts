import type { ProviderInfo, ProviderKind, SottoConfig } from "@sotto/contracts";
import { isProviderKind, needsKey, PROVIDER_KINDS, PROVIDERS } from "./catalog.ts";
import { bestLocalModel } from "./discover.ts";
import { ProviderError } from "./errors.ts";
import type { ProviderTarget } from "./llm.ts";

export type Secrets = Partial<Record<ProviderKind, string>>;
export type Endpoints = Partial<Record<ProviderKind, string>>;

/**
 * SOTTO.md §3: local first if present, then Sotto Cloud, then whichever key the user has.
 * Applied after the user's own providerOrder.
 */
export const DEFAULT_ORDER: ProviderKind[] = [
  "ollama",
  "lmstudio",
  "openai-compatible",
  "sotto-cloud",
  "openrouter",
  "anthropic",
  "openai",
  "gemini",
  "groq",
];

/** Keys from the environment, overridden by any the app handed over (config.setSecrets). */
export function resolveSecrets(env: Record<string, string | undefined>, overrides: Secrets = {}): Secrets {
  const secrets: Secrets = {};
  for (const kind of PROVIDER_KINDS) {
    const name = PROVIDERS[kind].envKey;
    const value = overrides[kind] ?? (name ? env[name] : undefined);
    if (value?.trim()) secrets[kind] = value.trim();
  }
  return secrets;
}

/** Base URL overrides from config, then env (OLLAMA_HOST is Ollama's own convention). */
export function resolveEndpoints(
  env: Record<string, string | undefined>,
  configured: Endpoints = {},
): Endpoints {
  const endpoints: Endpoints = { ...configured };
  const fromEnv: Partial<Record<ProviderKind, string | undefined>> = {
    ollama: env.OLLAMA_HOST && normaliseHost(env.OLLAMA_HOST),
    "sotto-cloud": env.SOTTO_CLOUD_URL,
    "openai-compatible": env.OPENAI_COMPATIBLE_BASE_URL,
  };
  for (const [kind, url] of Object.entries(fromEnv) as [ProviderKind, string | undefined][]) {
    if (url && !endpoints[kind]) endpoints[kind] = url;
  }
  return endpoints;
}

/** OLLAMA_HOST may be "0.0.0.0:11434" or "localhost"; make it a URL we can call. */
function normaliseHost(host: string): string {
  const withScheme = /^https?:\/\//.test(host) ? host : `http://${host}`;
  const url = new URL(withScheme.replace("0.0.0.0", "127.0.0.1"));
  if (!url.port && !/^https?:\/\/[^/]+:\d+/.test(withScheme)) url.port = "11434";
  return url.origin;
}

/**
 * Every provider Sotto knows, with availability from keys (hosted) and probes (local).
 * No network calls for hosted providers: listing must be instant. `providers test` checks for real.
 */
export function listProviders(input: {
  secrets: Secrets;
  endpoints: Endpoints;
  local: ProviderInfo[];
}): ProviderInfo[] {
  const out: ProviderInfo[] = [...input.local];
  for (const kind of PROVIDER_KINDS) {
    const spec = PROVIDERS[kind];
    if (spec.local) {
      if (!input.local.some((p) => p.kind === kind)) {
        const baseUrl = input.endpoints[kind] ?? spec.baseUrl;
        out.push({
          kind,
          label: `${spec.label} (local)`,
          local: true,
          available: false,
          ...(baseUrl ? { baseUrl } : {}),
          models: [],
        });
      }
      continue;
    }
    if (kind === "openai-compatible") {
      const baseUrl = input.endpoints[kind];
      if (baseUrl) out.push({ kind, label: spec.label, local: false, available: true, baseUrl, models: [] });
      continue;
    }
    const baseUrl = input.endpoints[kind] ?? spec.baseUrl;
    out.push({
      kind,
      label: spec.label,
      local: false,
      // Sotto Cloud has no default address until it is deployed (SOTTO_CLOUD_DEFAULT_URL).
      available: Boolean(baseUrl) && (!needsKey(kind) || Boolean(input.secrets[kind])),
      ...(baseUrl ? { baseUrl } : {}),
      models: spec.models,
    });
  }
  return out;
}

/** The provider + model "auto" resolves to, or undefined when nothing is usable (ask the user). */
export function pickAuto(
  config: Pick<SottoConfig, "providerOrder">,
  available: ProviderInfo[],
): { kind: ProviderKind; model: string; baseUrl?: string } | undefined {
  const order = [...config.providerOrder, ...DEFAULT_ORDER.filter((k) => !config.providerOrder.includes(k))];
  for (const kind of order) {
    for (const info of available) {
      if (info.kind !== kind || !info.available) continue;
      const model = PROVIDERS[kind].defaultModel ?? bestLocalModel(info.models)?.id ?? info.models[0]?.id;
      if (!model) continue;
      return info.baseUrl ? { kind, model, baseUrl: info.baseUrl } : { kind, model };
    }
  }
  return undefined;
}

/**
 * "openrouter/anthropic/claude-haiku-5.5" → { kind: "openrouter", model: "anthropic/claude-haiku-5.5" }.
 * A bare provider ("ollama") means its default or best installed model.
 */
export function parseModelSpec(spec: string): { kind: ProviderKind; model: string | undefined } {
  const slash = spec.indexOf("/");
  const kind = slash === -1 ? spec : spec.slice(0, slash);
  const model = slash === -1 ? undefined : spec.slice(slash + 1);
  if (!isProviderKind(kind)) {
    throw new ProviderError({
      kind: "config",
      provider: "openai-compatible",
      message: `"${kind}" isn't a provider Sotto knows.`,
      hint: `Use one of: ${PROVIDER_KINDS.join(", ")}, e.g. openrouter/anthropic/claude-haiku-5.5`,
    });
  }
  return { kind, model: model || undefined };
}

/**
 * Turn the configured compile model into a callable target.
 * "auto" follows pickAuto; "<provider>" alone picks that provider's default or best local model.
 */
export function resolveTarget(input: {
  compileModel: string;
  providerOrder: ProviderKind[];
  secrets: Secrets;
  endpoints: Endpoints;
  /** Providers listed with local probes already merged in (see listProviders). */
  providers: ProviderInfo[];
}): ProviderTarget {
  let kind: ProviderKind;
  let model: string | undefined;
  let baseUrl: string | undefined;
  if (input.compileModel === "auto") {
    const picked = pickAuto({ providerOrder: input.providerOrder }, input.providers);
    if (!picked) {
      throw new ProviderError({
        kind: "config",
        message: "No model is available to compile with.",
        hint: "Start Ollama or LM Studio, set SOTTO_CLOUD_URL and SOTTO_CLOUD_KEY for Sotto Cloud, or add a key such as OPENROUTER_API_KEY.",
      });
    }
    ({ kind, model, baseUrl } = picked);
  } else {
    ({ kind, model } = parseModelSpec(input.compileModel));
    const info = input.providers.find((p) => p.kind === kind && p.available);
    baseUrl = input.endpoints[kind] ?? info?.baseUrl;
    model ??= PROVIDERS[kind].defaultModel ?? (info ? bestLocalModel(info.models)?.id : undefined);
    if (!model) {
      throw new ProviderError({
        kind: "config",
        provider: kind,
        message: `${PROVIDERS[kind].label} has no model to use${PROVIDERS[kind].local ? " (none installed, or the server isn't running)" : ""}.`,
        hint: `Name one, e.g. sotto config set compileModel ${kind}/<model>`,
      });
    }
  }
  const target: ProviderTarget = { kind, model };
  if (baseUrl) target.baseUrl = baseUrl;
  // A key belongs to the address it was set up for. A server found by probing a local port (detectLocal)
  // is someone else's process as far as that key is concerned, so it never receives it.
  const key = input.secrets[kind];
  const keyedUrl = input.endpoints[kind] ?? PROVIDERS[kind].baseUrl;
  if (key && (baseUrl === undefined || baseUrl === keyedUrl)) target.apiKey = key;
  return target;
}
