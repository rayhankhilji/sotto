import type { ProviderKind } from "@sotto/contracts";
import { PROVIDERS } from "./catalog.ts";
import { ProviderError, type ProviderErrorKind } from "./errors.ts";

export type Fetch = (input: string | URL | Request, init?: RequestInit) => Promise<Response>;

export interface HttpOptions {
  provider: ProviderKind;
  /** Shown in messages: "OpenRouter", "Ollama at 127.0.0.1:11434". */
  label: string;
  headers?: Record<string, string>;
  timeoutMs?: number;
  signal?: AbortSignal | undefined;
  /** Retries on 429 and 5xx. Default 1. */
  retries?: number;
  fetch?: Fetch;
}

const DEFAULT_TIMEOUT_MS = 60_000;
const MAX_RETRY_WAIT_MS = 4_000;

/**
 * One HTTP exchange with a provider: timeout, caller abort, one retry with backoff on 429/5xx,
 * and every failure mapped to a ProviderError a person can act on. Never logs bodies or keys.
 */
export async function requestJson(
  url: string,
  init: { method: "GET" | "POST"; body?: string | FormData },
  options: HttpOptions,
): Promise<unknown> {
  const doFetch = options.fetch ?? fetch;
  const timeoutMs = options.timeoutMs ?? DEFAULT_TIMEOUT_MS;
  const retries = options.retries ?? 1;
  const headers: Record<string, string> = { ...options.headers };
  if (typeof init.body === "string") headers["content-type"] = "application/json";

  for (let attempt = 0; ; attempt++) {
    const timeout = AbortSignal.timeout(timeoutMs);
    const signal = options.signal ? AbortSignal.any([options.signal, timeout]) : timeout;
    let response: Response;
    try {
      const requestInit: RequestInit = { method: init.method, headers, signal };
      if (init.body !== undefined) requestInit.body = init.body;
      response = await doFetch(url, requestInit);
    } catch (error) {
      throw networkError(error, options, timeout, timeoutMs);
    }

    if (response.ok) {
      const text = await readBody(response, options, timeout, timeoutMs);
      try {
        return JSON.parse(text) as unknown;
      } catch {
        throw new ProviderError({
          kind: "bad_output",
          provider: options.provider,
          message: `${options.label} sent a response that isn't JSON.`,
          hint: hintFor("bad_output", options.provider),
          status: response.status,
        });
      }
    }

    const body = await response.text().catch(() => "");
    const wait = retryDelay(response, attempt);
    // A long Retry-After (a daily cap, a quota) won't clear in one retry: fail now and say when.
    const retryable = (response.status === 429 || response.status >= 500) && wait !== undefined;
    if (retryable && attempt < retries) {
      await sleep(wait, options.signal);
      continue;
    }
    throw statusError(response.status, body, options);
  }
}

async function readBody(
  response: Response,
  options: HttpOptions,
  timeout: AbortSignal,
  timeoutMs: number,
): Promise<string> {
  try {
    return await response.text();
  } catch (error) {
    throw networkError(error, options, timeout, timeoutMs);
  }
}

function networkError(error: unknown, options: HttpOptions, timeout: AbortSignal, timeoutMs: number): Error {
  if (options.signal?.aborted) {
    return options.signal.reason instanceof Error
      ? options.signal.reason
      : new DOMException("The operation was aborted.", "AbortError");
  }
  if (timeout.aborted) {
    return new ProviderError({
      kind: "unreachable",
      provider: options.provider,
      message: `${options.label} didn't answer within ${Math.round(timeoutMs / 1000)} s.`,
      hint: PROVIDERS[options.provider].local
        ? "The model may still be loading. Try again, or pick a smaller model."
        : "Try again in a moment, or switch to another provider.",
      cause: error,
    });
  }
  return new ProviderError({
    kind: "unreachable",
    provider: options.provider,
    message: `Couldn't reach ${options.label}.`,
    hint: hintFor("unreachable", options.provider),
    cause: error,
  });
}

export function statusError(status: number, body: string, options: HttpOptions): ProviderError {
  const { message: detail, code, resetsAt } = vendorError(body);
  const kind = kindForStatus(status, detail, code);
  const suffix = detail ? `: ${detail}` : ".";
  const when = resetsAt ? ` It resets ${resetsAt}.` : "";
  const lead =
    status === 402
      ? `${options.label} says the account is out of credits`
      : status === 401 || (kind === "auth" && status === 400)
        ? `${options.label} rejected the key`
        : status === 403
          ? `${options.label} refused access`
          : kind === "rate_limit"
            ? `${options.label} is rate limiting requests`
            : kind === "unreachable"
              ? `${options.label} is having trouble (${status})`
              : `${options.label} couldn't handle the request (${status})`;
  const hint =
    status === 402
      ? creditsHint(options.provider)
      : PLAN_CODES.has(code)
        ? "Use a model on your plan (sotto-cloud/auto), or upgrade."
        : hintFor(kind, options.provider);
  return new ProviderError({
    kind,
    provider: options.provider,
    message: `${lead}${suffix}${when}`,
    hint,
    status,
  });
}

/** Sotto Cloud's "not on your plan" codes (apps/cloud/README.md#errors): a settings problem, not a bad key. */
const PLAN_CODES = new Set(["model_requires_pro", "pro_required", "subscription_inactive"]);

function kindForStatus(status: number, detail: string, code: string): ProviderErrorKind {
  if (PLAN_CODES.has(code)) return "config";
  if (status === 401 || status === 403) return "auth";
  if (status === 429 || status === 402) return "rate_limit";
  if (status >= 500) return "unreachable";
  // Some vendors answer 400 for a bad key.
  if (status === 400 && /api[ _-]?key|unauthori[sz]ed|invalid.*(key|token)/i.test(detail)) return "auth";
  return "config";
}

export function hintFor(kind: ProviderErrorKind, provider: ProviderKind): string {
  const spec = PROVIDERS[provider];
  switch (kind) {
    case "auth":
      if (provider === "sotto-cloud")
        return "Check your Sotto Cloud key in Settings, or set SOTTO_CLOUD_KEY (get one with: sotto cloud trial).";
      return spec.envKey
        ? `Check the key in Settings, or set ${spec.envKey}${spec.keysUrl ? `. Keys: ${spec.keysUrl}` : ""}.`
        : "Check the server's API key setting.";
    case "rate_limit":
      return "Wait a few seconds and try again, or switch to another provider.";
    case "unreachable":
      if (provider === "ollama") return "Start Ollama (ollama serve) and try again.";
      if (provider === "lmstudio") return "Open LM Studio and start its local server, then try again.";
      if (spec.local || provider === "openai-compatible")
        return "Check the server is running and the base URL is right.";
      return "Check your connection and try again, or switch to another provider.";
    case "bad_output":
      return "Try again, or pick a stronger model for compiling.";
    case "config":
      return "Check the model name and provider settings.";
  }
}

function creditsHint(provider: ProviderKind): string {
  if (provider === "openrouter") return "Add credits at https://openrouter.ai/settings/credits.";
  if (provider === "sotto-cloud") return "Upgrade your Sotto Cloud plan, or add your own provider key.";
  return "Top up the account, or switch to another provider.";
}

/**
 * The human part of a vendor error body (never more than a line), plus the OpenAI-style `code` and
 * Sotto Cloud's `resets_at` when present.
 */
export function vendorError(body: string): { message: string; code: string; resetsAt: string | undefined } {
  let message = body;
  let code = "";
  let resetsAt: string | undefined;
  try {
    const parsed = JSON.parse(body) as unknown;
    message = findMessage(parsed) ?? "";
    const error =
      parsed && typeof parsed === "object" ? (parsed as Record<string, unknown>).error : undefined;
    if (error && typeof error === "object") {
      const e = error as Record<string, unknown>;
      if (typeof e.code === "string") code = e.code;
      if (typeof e.resets_at === "string") resetsAt = readableTime(e.resets_at);
    }
  } catch {
    // Not JSON: an HTML error page or plain text. Only keep short plain text.
    if (/<html|<!doctype/i.test(body)) message = "";
  }
  const line = message.replace(/\s+/g, " ").trim();
  return { message: line.length > 240 ? `${line.slice(0, 239)}…` : line, code, resetsAt };
}

function readableTime(iso: string): string | undefined {
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return undefined;
  return `on ${date.toLocaleString("en-GB", { weekday: "short", day: "numeric", month: "short", hour: "2-digit", minute: "2-digit", timeZoneName: "short" })}`;
}

function findMessage(value: unknown): string | undefined {
  if (typeof value === "string") return value;
  if (Array.isArray(value)) return findMessage(value[0]);
  if (value && typeof value === "object") {
    const record = value as Record<string, unknown>;
    if (typeof record.message === "string") return record.message;
    if (record.error !== undefined) return findMessage(record.error);
    if (typeof record.detail === "string") return record.detail;
  }
  return undefined;
}

/** Milliseconds to wait before the retry, or undefined when the server asks for longer than we'll wait. */
function retryDelay(response: Response, attempt: number): number | undefined {
  const header = response.headers.get("retry-after");
  const seconds = header === null ? Number.NaN : Number(header);
  if (Number.isFinite(seconds) && seconds >= 0) {
    return seconds * 1000 <= MAX_RETRY_WAIT_MS ? seconds * 1000 : undefined;
  }
  return Math.min(500 * 2 ** attempt + Math.random() * 250, MAX_RETRY_WAIT_MS);
}

function sleep(ms: number, signal: AbortSignal | undefined): Promise<void> {
  return new Promise((resolve, reject) => {
    if (signal?.aborted) {
      reject(signal.reason);
      return;
    }
    const timer = setTimeout(() => {
      signal?.removeEventListener("abort", onAbort);
      resolve();
    }, ms);
    const onAbort = () => {
      clearTimeout(timer);
      reject(signal?.reason);
    };
    signal?.addEventListener("abort", onAbort, { once: true });
  });
}

/** "http://localhost:8080" → "http://localhost:8080/v1"; URLs with a path are left alone. */
export function apiBase(url: string, versionPath: string): string {
  const trimmed = url.replace(/\/+$/, "");
  try {
    const parsed = new URL(trimmed);
    if (parsed.pathname === "/" || parsed.pathname === "") return trimmed + versionPath;
  } catch {
    return trimmed;
  }
  return trimmed;
}
