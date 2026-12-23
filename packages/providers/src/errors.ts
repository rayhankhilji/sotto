import type { ProviderKind } from "@sotto/contracts";

/**
 * What went wrong, in the terms a user can act on:
 * - auth: missing, wrong or expired credentials
 * - rate_limit: too many requests, or out of credits / quota
 * - unreachable: the server didn't answer, timed out, or is failing
 * - bad_output: the model answered, but not with what we asked for
 * - config: the request can't work as configured (unknown model, bad URL, unsupported option)
 */
export type ProviderErrorKind = "auth" | "rate_limit" | "unreachable" | "bad_output" | "config";

export class ProviderError extends Error {
  override readonly name = "ProviderError";
  readonly kind: ProviderErrorKind;
  /** The provider that failed; absent when no provider was involved (nothing configured). */
  readonly provider: ProviderKind | undefined;
  /** The next step, in one short sentence. */
  readonly hint: string;
  /** HTTP status when the failure came from a response. */
  readonly status: number | undefined;

  constructor(init: {
    kind: ProviderErrorKind;
    provider?: ProviderKind;
    message: string;
    hint: string;
    status?: number;
    cause?: unknown;
  }) {
    super(init.message, init.cause === undefined ? undefined : { cause: init.cause });
    this.kind = init.kind;
    this.provider = init.provider;
    this.hint = init.hint;
    this.status = init.status;
  }
}

export function isProviderError(value: unknown): value is ProviderError {
  return value instanceof ProviderError;
}

/** True when the caller's own signal cancelled the work (not a timeout we imposed). */
export function isAbort(error: unknown): boolean {
  return error instanceof DOMException && error.name === "AbortError";
}
