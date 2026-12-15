import { describe, expect, test } from "bun:test";
import type { ProviderKind } from "@sotto/contracts";
import { checkModel, createLLM, PROVIDERS, resolveSecrets } from "../src/index.ts";

/**
 * Live smoke test: one real structured call per provider whose key is in the environment.
 * Skipped when no key is set (CI and most local runs). With the agent proxy, a dummy
 * OPENROUTER_API_KEY works when the proxy injects the real credential.
 */
const secrets = resolveSecrets(process.env);
const hosted: ProviderKind[] = ["openrouter", "anthropic", "openai", "gemini", "groq", "sotto-cloud"];

describe("live providers", () => {
  for (const kind of hosted) {
    const key = secrets[kind];
    test.skipIf(!key)(
      `${PROVIDERS[kind].label}: structured round trip with ${PROVIDERS[kind].defaultModel}`,
      async () => {
        const model = PROVIDERS[kind].defaultModel ?? "";
        const llm = createLLM({ kind, model, ...(key ? { apiKey: key } : {}) });
        const result = await checkModel(llm);
        expect(result).toMatchObject({ ok: true });
      },
      60_000,
    );
  }
});
