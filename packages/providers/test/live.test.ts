import { describe, expect, test } from "bun:test";
import type { ProviderKind } from "@sotto/contracts";
import { checkModel, createLLM, PROVIDERS, resolveEndpoints, resolveSecrets } from "../src/index.ts";

/**
 * Live smoke test: real structured calls for every provider whose key is in the environment
 * (every suggested model for OpenRouter, the default model elsewhere). Skipped when no key is set
 * (CI and most local runs). With the agent proxy, a dummy OPENROUTER_API_KEY works when the proxy
 * injects the real credential. Sotto Cloud also needs SOTTO_CLOUD_URL.
 */
const secrets = resolveSecrets(process.env);
const endpoints = resolveEndpoints(process.env);
const hosted: ProviderKind[] = ["openrouter", "anthropic", "openai", "gemini", "groq", "sotto-cloud"];

describe("live providers", () => {
  for (const kind of hosted) {
    const key = secrets[kind];
    const baseUrl = endpoints[kind] ?? PROVIDERS[kind].baseUrl;
    const models =
      kind === "openrouter" ? PROVIDERS[kind].models.map((m) => m.id) : [PROVIDERS[kind].defaultModel ?? ""];
    for (const model of models) {
      test.skipIf(!key || !baseUrl)(
        `${PROVIDERS[kind].label}: structured round trip with ${model}`,
        async () => {
          const llm = createLLM({
            kind,
            model,
            ...(key ? { apiKey: key } : {}),
            ...(baseUrl ? { baseUrl } : {}),
          });
          const result = await checkModel(llm);
          if (!result.ok) console.error(`${llm.id}: ${result.error}`);
          expect(result).toMatchObject({ ok: true });
        },
        90_000,
      );
    }
  }
});
