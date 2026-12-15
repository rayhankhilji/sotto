import type { ModelInfo, ProviderInfo, ProviderKind } from "@sotto/contracts";
import { isChatModel, PROVIDERS, parameterBillions, tierFor } from "./catalog.ts";
import type { Fetch } from "./http.ts";

export interface DetectOptions {
  /** Base URL overrides for ollama / lmstudio (e.g. Ollama on another port). */
  endpoints?: Partial<Record<ProviderKind, string>>;
  fetch?: Fetch;
  /** Per probe; all probes run in parallel. Default 250 ms so the whole scan stays under 300 ms. */
  timeoutMs?: number;
}

interface Probe {
  kind: ProviderKind;
  /** Root URL without the /v1 suffix. */
  root: string;
  format: "ollama" | "openai";
}

/**
 * Ports for OpenAI-compatible servers people run locally. A port nobody listens on fails instantly
 * (connection refused), so probing them all costs only the slowest live server.
 * llama.cpp server and llamafile: 8080 (https://github.com/ggml-org/llama.cpp/tree/master/tools/server)
 * vLLM: 8000 (https://docs.vllm.ai/en/latest/serving/openai_compatible_server.html)
 * Jan: 1337, text-generation-webui: 5000, KoboldCpp: 5001, GPT4All: 4891
 */
const OPENAI_COMPATIBLE_PORTS = [8080, 8000, 1337, 5000, 5001, 4891];

export async function detectLocal(options: DetectOptions = {}): Promise<ProviderInfo[]> {
  const probes: Probe[] = [
    { kind: "ollama", root: rootOf(options.endpoints?.ollama ?? PROVIDERS.ollama.baseUrl), format: "ollama" },
    {
      kind: "lmstudio",
      root: rootOf(options.endpoints?.lmstudio ?? PROVIDERS.lmstudio.baseUrl),
      format: "openai",
    },
    ...OPENAI_COMPATIBLE_PORTS.map(
      (port): Probe => ({ kind: "openai-compatible", root: `http://127.0.0.1:${port}`, format: "openai" }),
    ),
  ];
  const results = await Promise.all(probes.map((probe) => runProbe(probe, options)));
  const found = results.filter((info): info is ProviderInfo => info !== undefined);
  // The same server can answer on two probes (e.g. LM Studio moved to 8080); keep the first.
  const seen = new Set<string>();
  return found.filter((info) => {
    const key = info.baseUrl ?? info.kind;
    if (seen.has(key)) return false;
    seen.add(key);
    return true;
  });
}

async function runProbe(probe: Probe, options: DetectOptions): Promise<ProviderInfo | undefined> {
  const doFetch = options.fetch ?? fetch;
  const url = probe.format === "ollama" ? `${probe.root}/api/tags` : `${probe.root}/v1/models`;
  try {
    const response = await doFetch(url, { signal: AbortSignal.timeout(options.timeoutMs ?? 250) });
    if (!response.ok) return undefined;
    const json = (await response.json()) as unknown;
    return probe.format === "ollama" ? ollamaInfo(probe, json) : openaiInfo(probe, json);
  } catch {
    // Nothing listening, not this kind of server, or too slow: not a local provider we can use.
    return undefined;
  }
}

function ollamaInfo(probe: Probe, json: unknown): ProviderInfo | undefined {
  const models = list(json, "models");
  if (!models) return undefined;
  const infos: ModelInfo[] = [];
  for (const entry of models) {
    const id = str(entry, "name") ?? str(entry, "model");
    if (!id || !isChatModel(id)) continue;
    const details = (entry as Record<string, unknown>).details;
    const size = str(details, "parameter_size");
    const tier = tierFor(id) ?? (size ? tierFor(`${id}-${size.toLowerCase()}`) : undefined);
    infos.push(withTier({ id, label: size ? `${id} (${size})` : id }, tier));
  }
  return {
    kind: "ollama",
    label: "Ollama (local)",
    local: true,
    available: infos.length > 0,
    baseUrl: probe.root,
    models: infos,
  };
}

function openaiInfo(probe: Probe, json: unknown): ProviderInfo | undefined {
  const data = list(json, "data");
  if (!data) return undefined;
  const ids = data.map((m) => str(m, "id")).filter((id): id is string => !!id && isChatModel(id));
  const owner = data.map((m) => str(m, "owned_by")).find(Boolean) ?? "";
  const port = new URL(probe.root).port;
  const label =
    probe.kind === "lmstudio"
      ? "LM Studio (local)"
      : /llama\.?cpp/i.test(owner)
        ? "llama.cpp server (local)"
        : /vllm/i.test(owner)
          ? "vLLM (local)"
          : `Local server on :${port}`;
  return {
    kind: probe.kind,
    label,
    local: true,
    available: ids.length > 0,
    baseUrl: `${probe.root}/v1`,
    models: ids.map((id) => withTier({ id }, tierFor(id))),
  };
}

function withTier(model: ModelInfo, tier: ModelInfo["tier"]): ModelInfo {
  return tier ? { ...model, tier } : model;
}

/**
 * The local model to compile with: a mid-size chat model beats a tiny one (drifts from the schema)
 * and a huge one (slow on a laptop). Families known to follow JSON schemas well get a nudge.
 */
export function bestLocalModel(models: ModelInfo[]): ModelInfo | undefined {
  let best: { model: ModelInfo; score: number } | undefined;
  for (const model of models) {
    if (!isChatModel(model.id)) continue;
    const size = parameterBillions(model.label ?? model.id) ?? parameterBillions(model.id);
    let score = size === undefined ? 1 : size < 3 ? 0.3 : size < 7 ? 1.5 : size <= 35 ? 3 + size / 100 : 2;
    if (/(qwen|llama|gemma|mistral|gpt-oss|phi|granite|deepseek)/i.test(model.id)) score += 0.5;
    if (!best || score > best.score) best = { model, score };
  }
  return best?.model;
}

function rootOf(url: string | undefined): string {
  return (url ?? "").replace(/\/+$/, "").replace(/\/v1$/, "");
}

function list(value: unknown, key: string): unknown[] | undefined {
  const field = value && typeof value === "object" ? (value as Record<string, unknown>)[key] : undefined;
  return Array.isArray(field) ? field : undefined;
}

function str(value: unknown, key: string): string | undefined {
  const field = value && typeof value === "object" ? (value as Record<string, unknown>)[key] : undefined;
  return typeof field === "string" ? field : undefined;
}
