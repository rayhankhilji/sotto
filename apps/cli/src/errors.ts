import { CompileError } from "@sotto/core";
import { ProviderError } from "@sotto/providers";
import { ConfigError } from "./config.ts";

/** A failure as the user sees it, whichever layer raised it. */
export interface Problem {
  /** ProviderError kinds, CompileError codes, or "config" / "internal". */
  kind: string;
  message: string;
  hint: string;
  /** Which provider failed, when one did. */
  provider?: string;
}

export function describe(error: unknown): Problem {
  if (error instanceof CompileError) {
    // The provider's own message says more than "the model didn't respond".
    if (error.cause instanceof ProviderError) return describe(error.cause);
    return { kind: error.code, message: error.message, hint: error.hint };
  }
  if (error instanceof ProviderError) {
    const problem: Problem = { kind: error.kind, message: error.message, hint: error.hint };
    return error.provider ? { ...problem, provider: error.provider } : problem;
  }
  if (error instanceof ConfigError) return { kind: "config", message: error.message, hint: error.hint };
  if (error instanceof DOMException && error.name === "AbortError") {
    return { kind: "cancelled", message: "Cancelled.", hint: "Speak again when ready." };
  }
  const message = error instanceof Error ? error.message : String(error);
  return {
    kind: "internal",
    message: `Something went wrong inside Sotto: ${message}`,
    hint: "Try again. If it keeps happening, run with SOTTO_DEBUG=1 and report the output.",
  };
}
