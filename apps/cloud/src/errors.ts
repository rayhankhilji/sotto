/**
 * Every failure leaves the service in OpenAI's error shape, so any OpenAI-compatible client
 * (and Sotto's own provider mapping) can read it:
 *
 *   { "error": { "message", "type", "code", "param", "resets_at"? } }
 *
 * Status codes carry the meaning: 400 bad request, 401 bad key, 402 free quota used up (with
 * `resets_at` and Retry-After), 403 not on your plan, 404 unknown, 409 conflict, 413 too large,
 * 429 rate or fair-use limit (Retry-After), 502/503/504 upstream trouble.
 */
export type ErrorType =
  | "invalid_request_error"
  | "authentication_error"
  | "permission_error"
  | "not_found_error"
  | "insufficient_quota"
  | "rate_limit_error"
  | "api_error";

export class ApiError extends Error {
  constructor(
    readonly status: number,
    readonly type: ErrorType,
    readonly code: string,
    message: string,
    readonly extra: { param?: string; resetsAt?: Date; retryAfterSeconds?: number } = {},
  ) {
    super(message);
  }

  toResponse(now = new Date()): Response {
    const headers = new Headers({ "content-type": "application/json" });
    const { resetsAt, retryAfterSeconds } = this.extra;
    const retry =
      retryAfterSeconds ?? (resetsAt ? Math.ceil((resetsAt.getTime() - now.getTime()) / 1000) : undefined);
    if (retry !== undefined) headers.set("retry-after", String(Math.max(1, retry)));
    const body = {
      error: {
        message: this.message,
        type: this.type,
        code: this.code,
        param: this.extra.param ?? null,
        ...(resetsAt ? { resets_at: resetsAt.toISOString() } : {}),
      },
    };
    return new Response(JSON.stringify(body), { status: this.status, headers });
  }
}

export const badRequest = (message: string, param?: string, code = "invalid_request") =>
  new ApiError(400, "invalid_request_error", code, message, param === undefined ? {} : { param });
