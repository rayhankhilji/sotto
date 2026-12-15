import { ApiError } from "./errors.ts";
import type { Log } from "./log.ts";

/**
 * Calls an upstream provider and turns anything but success into an error the client can act on.
 * Upstream bodies are never logged: they carry the user's prompt or transcript.
 */
export async function callUpstream(
  url: string,
  init: RequestInit,
  timeoutMs: number,
  clientSignal: AbortSignal | undefined,
  log: Log,
): Promise<Response> {
  const timeout = AbortSignal.timeout(timeoutMs);
  const signal = clientSignal ? AbortSignal.any([timeout, clientSignal]) : timeout;
  let res: Response;
  try {
    res = await fetch(url, { ...init, signal });
  } catch {
    if (timeout.aborted) {
      throw new ApiError(
        504,
        "api_error",
        "upstream_timeout",
        "The model took too long to answer. Try again.",
      );
    }
    throw new ApiError(
      502,
      "api_error",
      "upstream_unreachable",
      "Couldn't reach the model provider. Try again.",
    );
  }
  if (res.ok && res.body) {
    return new Response(res.body, {
      status: 200,
      headers: {
        "content-type": res.headers.get("content-type") ?? "application/json",
        "cache-control": "no-store",
      },
    });
  }
  log({ event: "upstream_error", status: res.status });
  throw await upstreamError(res);
}

async function upstreamError(res: Response): Promise<ApiError> {
  const detail = await upstreamMessage(res);
  if (res.status === 400 || res.status === 413 || res.status === 422) {
    return new ApiError(
      400,
      "invalid_request_error",
      "upstream_rejected",
      detail
        ? `The model provider rejected the request: ${detail}`
        : "The model provider rejected the request.",
    );
  }
  if (res.status === 429) {
    const retry = Number(res.headers.get("retry-after"));
    return new ApiError(
      503,
      "api_error",
      "upstream_busy",
      "The model provider is busy. Try again in a few seconds.",
      {
        retryAfterSeconds: Number.isFinite(retry) && retry > 0 ? Math.ceil(retry) : 5,
      },
    );
  }
  if (res.status === 401 || res.status === 402 || res.status === 403) {
    // Our server key is wrong, out of credit or blocked: not the caller's problem to fix.
    return new ApiError(
      503,
      "api_error",
      "upstream_unavailable",
      "Sotto Cloud can't serve requests right now. Try again later.",
    );
  }
  return new ApiError(502, "api_error", "upstream_error", "The model provider had a problem. Try again.");
}

/** The provider's own error message (OpenAI shape), trimmed. Messages describe the request, not its content. */
async function upstreamMessage(res: Response): Promise<string | undefined> {
  try {
    const body = (await res.json()) as { error?: { message?: unknown } };
    const message = body.error?.message;
    return typeof message === "string" ? message.slice(0, 300) : undefined;
  } catch {
    return undefined;
  }
}
