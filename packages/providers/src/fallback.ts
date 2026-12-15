import type { LLM, LLMRequest, LLMResponse } from "@sotto/contracts";
import { isProviderError } from "./errors.ts";

/**
 * One automatic retry on another configured provider when the first is down: a 5xx after its own retry,
 * a timeout, or no connection. Never on auth, rate limits, bad output or config problems: those need the
 * user, and answering from a second provider would hide them. If the fallback fails too, the primary's
 * error is the one reported (it is the provider the user chose). `id` names the model that answered.
 */
export function withFallback(primary: LLM, fallback: LLM): LLM {
  let answered = primary;
  return {
    get id() {
      return answered.id;
    },
    async complete(request: LLMRequest): Promise<LLMResponse> {
      answered = primary;
      try {
        return await primary.complete(request);
      } catch (error) {
        if (request.signal?.aborted || !isProviderError(error) || error.kind !== "unreachable") throw error;
        try {
          const response = await fallback.complete(request);
          answered = fallback;
          return response;
        } catch {
          throw error;
        }
      }
    },
  };
}
