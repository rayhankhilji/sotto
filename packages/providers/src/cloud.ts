import { ProviderError } from "./errors.ts";
import { apiBase, type Fetch, requestJson } from "./http.ts";
import { missingBaseUrl } from "./llm.ts";

/**
 * Sotto Cloud's own account routes (apps/cloud/README.md, "Sotto's own"): mint a free per-device key,
 * and read the account it belongs to. Chat and speech go through createLLM / transcribe like any provider.
 */

export interface CloudUsage {
  used: number;
  /** null on Pro (unlimited, fair use). */
  limit: number | null;
}

export interface CloudDevice {
  id: string;
  createdAt: string;
  lastUsedAt: string;
  /** The device whose key made this request. */
  current: boolean;
}

export interface CloudAccount {
  plan: "free" | "pro";
  usage: {
    compiles: CloudUsage;
    transcriptions: CloudUsage;
    /** When the weekly free quota resets (ISO 8601). */
    resetsAt: string;
    /** Pro only: requests a day before fair use applies. */
    fairUsePerDay?: number;
  };
  subscription: { status: string; currentPeriodEnd: string | null } | null;
  devices: CloudDevice[];
  deviceLimit: number;
}

export interface CloudOptions {
  /** Sotto Cloud's base URL (SOTTO_CLOUD_URL or endpoints["sotto-cloud"]). */
  baseUrl: string | undefined;
  fetch?: Fetch;
  signal?: AbortSignal;
  timeoutMs?: number;
}

/** The server's rule: 16–128 characters of [A-Za-z0-9_-]. */
export const DEVICE_ID = /^[A-Za-z0-9_-]{16,128}$/;

/**
 * POST /v1/license/trial {deviceId} → a free `sk-sotto-…` key. The same device again gets a fresh key on
 * the same account (the old one is revoked, the quota kept), so a lost key is recovered by asking again.
 */
export async function cloudTrial(
  deviceId: string,
  options: CloudOptions,
): Promise<{ apiKey: string; account: CloudAccount }> {
  if (!DEVICE_ID.test(deviceId)) {
    throw new ProviderError({
      kind: "config",
      provider: "sotto-cloud",
      message: "This device's id isn't one Sotto Cloud accepts.",
      hint: "Use 16–128 letters, digits, '-' or '_' (a UUID works).",
    });
  }
  // A retry after a lost reply is safe: minting again for the same device just replaces that key.
  const json = await requestJson(
    `${base(options)}/license/trial`,
    { method: "POST", body: JSON.stringify({ deviceId }) },
    http(options),
  );
  const body = record(json);
  const apiKey = body?.apiKey;
  const account = parseAccount(body?.account);
  if (typeof apiKey !== "string" || !apiKey || !account) throw malformed();
  return { apiKey, account };
}

/** GET /v1/account with the device's key: plan, usage this week, subscription and devices. */
export async function cloudAccount(apiKey: string | undefined, options: CloudOptions): Promise<CloudAccount> {
  const url = `${base(options)}/account`;
  if (!apiKey) {
    throw new ProviderError({
      kind: "auth",
      provider: "sotto-cloud",
      message: "No Sotto Cloud key is set.",
      hint: "Get a free one with: sotto cloud trial (then set SOTTO_CLOUD_KEY).",
    });
  }
  const json = await requestJson(
    url,
    { method: "GET" },
    { ...http(options), headers: { authorization: `Bearer ${apiKey}` } },
  );
  const account = parseAccount(json);
  if (!account) throw malformed();
  return account;
}

function base(options: CloudOptions): string {
  if (!options.baseUrl) throw missingBaseUrl("sotto-cloud");
  return apiBase(options.baseUrl, "/v1");
}

function http(options: CloudOptions) {
  return {
    provider: "sotto-cloud" as const,
    label: "Sotto Cloud",
    timeoutMs: options.timeoutMs ?? 15_000,
    signal: options.signal,
    ...(options.fetch ? { fetch: options.fetch } : {}),
  };
}

function malformed(): ProviderError {
  return new ProviderError({
    kind: "bad_output",
    provider: "sotto-cloud",
    message: "Sotto Cloud sent an account reply Sotto doesn't understand.",
    hint: "Check SOTTO_CLOUD_URL points at a Sotto Cloud deployment, and update Sotto.",
  });
}

function record(value: unknown): Record<string, unknown> | undefined {
  return value && typeof value === "object" && !Array.isArray(value)
    ? (value as Record<string, unknown>)
    : undefined;
}

function parseUsage(value: unknown): CloudUsage | undefined {
  const u = record(value);
  if (!u || typeof u.used !== "number") return undefined;
  if (u.limit !== null && typeof u.limit !== "number") return undefined;
  return { used: u.used, limit: u.limit };
}

export function parseAccount(value: unknown): CloudAccount | undefined {
  const a = record(value);
  const usage = record(a?.usage);
  if (!a || !usage || (a.plan !== "free" && a.plan !== "pro")) return undefined;
  const compiles = parseUsage(usage.compiles);
  const transcriptions = parseUsage(usage.transcriptions);
  if (!compiles || !transcriptions || typeof usage.resetsAt !== "string") return undefined;
  if (!Array.isArray(a.devices) || typeof a.deviceLimit !== "number") return undefined;
  const devices: CloudDevice[] = [];
  for (const raw of a.devices) {
    const d = record(raw);
    if (!d || typeof d.id !== "string") return undefined;
    devices.push({
      id: d.id,
      createdAt: typeof d.createdAt === "string" ? d.createdAt : "",
      lastUsedAt: typeof d.lastUsedAt === "string" ? d.lastUsedAt : "",
      current: d.current === true,
    });
  }
  const sub = record(a.subscription);
  const account: CloudAccount = {
    plan: a.plan,
    usage: { compiles, transcriptions, resetsAt: usage.resetsAt },
    subscription:
      sub && typeof sub.status === "string"
        ? {
            status: sub.status,
            currentPeriodEnd: typeof sub.currentPeriodEnd === "string" ? sub.currentPeriodEnd : null,
          }
        : null,
    devices,
    deviceLimit: a.deviceLimit,
  };
  if (typeof usage.fairUsePerDay === "number") account.usage.fairUsePerDay = usage.fairUsePerDay;
  return account;
}
