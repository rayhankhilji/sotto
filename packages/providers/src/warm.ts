import { PROVIDERS } from "./catalog.ts";
import type { Fetch } from "./http.ts";
import { baseUrlFor, type ProviderTarget } from "./llm.ts";

export interface WarmOptions {
  fetch?: Fetch;
  /** Hosted: the connection should open well inside this. Local model loads get longer (see below). */
  timeoutMs?: number;
}

/**
 * Get the next compile's connection ready while the user is still talking, without spending a token.
 * Hosted: one bodiless HEAD to the API base opens DNS + TCP + TLS, and fetch keeps the socket alive for
 * the compile that follows. No key is sent: any HTTP answer, even a 404, means the connection is up.
 * Ollama: an empty chat loads the model into memory, which is most of a cold local compile
 * (https://github.com/ollama/ollama/blob/main/docs/api.md#load-a-model-1).
 * Never throws: offline, misconfigured or slow all mean "not warmed".
 */
export async function warmTarget(target: ProviderTarget, options: WarmOptions = {}): Promise<boolean> {
  const doFetch = options.fetch ?? fetch;
  try {
    const base = baseUrlFor(target);
    if (PROVIDERS[target.kind].wire === "ollama") {
      const response = await doFetch(`${base}/api/chat`, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ model: target.model, messages: [] }),
        signal: AbortSignal.timeout(options.timeoutMs ?? 60_000),
      });
      await response.arrayBuffer();
      return response.ok;
    }
    const response = await doFetch(base, {
      method: "HEAD",
      signal: AbortSignal.timeout(options.timeoutMs ?? 3000),
    });
    await response.arrayBuffer();
    return true;
  } catch {
    return false;
  }
}
