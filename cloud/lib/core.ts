// Shared logic for Sotto Cloud: identity, plans, metering and rate limits.
// No accounts: a device is an anonymous install ID; Pro is a Stripe subscription bound to a license key.
import { Redis } from "@upstash/redis";

export const FREE_WORDS_PER_WEEK = 2000;
export const FREE_LLM_CALLS_PER_WEEK = 400;
export const PRO_WORDS_PER_MONTH = 1_000_000; // fair use, generous
export const MAX_DEVICES_PER_LICENSE = 3;

export const SPEECH_MODELS = new Set(["whisper-large-v3-turbo", "whisper-large-v3"]);
export const TEXT_MODELS = new Set(["openai/gpt-oss-20b", "openai/gpt-oss-120b", "llama-3.3-70b-versatile", "llama-3.1-8b-instant"]);

/** Minimal KV interface so the logic is testable without Redis. */
export interface KV {
  get<T = unknown>(key: string): Promise<T | null>;
  set(key: string, value: unknown, opts?: { ex?: number }): Promise<unknown>;
  incrby(key: string, by: number): Promise<number>;
  expire(key: string, seconds: number): Promise<unknown>;
}

let kv: KV | null = null;
export function store(): KV {
  if (!kv) {
    kv = new Redis({
      url: process.env.KV_REST_API_URL ?? process.env.UPSTASH_REDIS_REST_URL!,
      token: process.env.KV_REST_API_TOKEN ?? process.env.UPSTASH_REDIS_REST_TOKEN!,
    }) as unknown as KV;
  }
  return kv;
}
export function setStore(s: KV) { kv = s; }

// MARK: - Time windows

/** ISO week key like "2026-W40" and the Monday 00:00 UTC it resets at. */
export function weekWindow(now = new Date()): { key: string; resetsAt: Date } {
  const d = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate()));
  const day = d.getUTCDay() || 7;
  const monday = new Date(d); monday.setUTCDate(d.getUTCDate() - day + 1);
  const resetsAt = new Date(monday); resetsAt.setUTCDate(monday.getUTCDate() + 7);
  d.setUTCDate(d.getUTCDate() + 4 - day);
  const yearStart = new Date(Date.UTC(d.getUTCFullYear(), 0, 1));
  const week = Math.ceil(((d.getTime() - yearStart.getTime()) / 86400000 + 1) / 7);
  return { key: `${d.getUTCFullYear()}-W${String(week).padStart(2, "0")}`, resetsAt };
}

export function monthKey(now = new Date()) {
  return `${now.getUTCFullYear()}-${String(now.getUTCMonth() + 1).padStart(2, "0")}`;
}

// MARK: - Identity

const DEVICE_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const LICENSE_RE = /^SOTTO(-[A-Z2-9]{4}){4}$/;

export interface License {
  key: string;
  customerId: string;
  subscriptionId?: string;
  status: string; // stripe subscription status
  devices: string[];
  email?: string;
}

export interface Caller {
  device: string;
  license: License | null;
  plan: "free" | "pro";
}

export class HttpError extends Error {
  status: number;
  extra: Record<string, unknown>;
  constructor(status: number, message: string, extra: Record<string, unknown> = {}) {
    super(message);
    this.status = status;
    this.extra = extra;
  }
}

const ACTIVE = new Set(["active", "trialing", "past_due"]);

export async function identify(req: Request, db = store()): Promise<Caller> {
  const device = (req.headers.get("x-sotto-device") ?? "").toLowerCase();
  if (!DEVICE_RE.test(device)) throw new HttpError(401, "Missing or invalid device id.");
  const bearer = req.headers.get("authorization")?.replace(/^Bearer\s+/i, "").trim();
  const key = bearer && LICENSE_RE.test(bearer) ? bearer : await db.get<string>(`dev:${device}:lic`);
  let license: License | null = null;
  if (key) {
    license = await db.get<License>(`lic:${key}`);
    if (license && !license.devices.includes(device)) {
      if (license.devices.length >= MAX_DEVICES_PER_LICENSE) license = null; // not one of its Macs
      else await bindDevice(license, device, db);
    }
  }
  const plan = license && ACTIVE.has(license.status) ? "pro" : "free";
  return { device, license, plan };
}

export async function bindDevice(license: License, device: string, db = store()) {
  if (!license.devices.includes(device)) {
    if (license.devices.length >= MAX_DEVICES_PER_LICENSE) {
      throw new HttpError(409, `This license is already active on ${MAX_DEVICES_PER_LICENSE} Macs. Deactivate one first.`);
    }
    license.devices.push(device);
  }
  await db.set(`lic:${license.key}`, license);
  await db.set(`dev:${device}:lic`, license.key);
}

export function newLicenseKey(): string {
  const alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
  const bytes = crypto.getRandomValues(new Uint8Array(16));
  const chars = Array.from(bytes, b => alphabet[b % alphabet.length]);
  return "SOTTO-" + [0, 4, 8, 12].map(i => chars.slice(i, i + 4).join("")).join("-");
}

// MARK: - Metering

export interface Usage { wordsUsed: number; wordsLimit: number | null; resetsAt: Date; }

export async function usage(caller: Caller, db = store(), now = new Date()): Promise<Usage> {
  if (caller.plan === "pro") {
    const used = (await db.get<number>(`use:lic:${caller.license!.key}:${monthKey(now)}`)) ?? 0;
    const next = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth() + 1, 1));
    return { wordsUsed: Number(used), wordsLimit: null, resetsAt: next };
  }
  const w = weekWindow(now);
  const used = (await db.get<number>(`use:${caller.device}:${w.key}`)) ?? 0;
  return { wordsUsed: Number(used), wordsLimit: FREE_WORDS_PER_WEEK, resetsAt: w.resetsAt };
}

/** Throws 402 when the caller has no words left. */
export async function assertWordsLeft(caller: Caller, db = store(), now = new Date()) {
  const u = await usage(caller, db, now);
  if (caller.plan === "pro") {
    if (u.wordsUsed >= PRO_WORDS_PER_MONTH) throw new HttpError(429, "Fair-use limit reached for this month.");
    return;
  }
  if (u.wordsUsed >= FREE_WORDS_PER_WEEK) {
    throw new HttpError(402, "Free cloud words used up for this week.", { resets_at: u.resetsAt.toISOString(), upgrade: true });
  }
}

export async function recordWords(caller: Caller, words: number, db = store(), now = new Date()) {
  if (words <= 0) return;
  const key = caller.plan === "pro"
    ? `use:lic:${caller.license!.key}:${monthKey(now)}`
    : `use:${caller.device}:${weekWindow(now).key}`;
  await db.incrby(key, words);
  await db.expire(key, 60 * 60 * 24 * 40);
}

export async function assertLLMCallAllowed(caller: Caller, db = store(), now = new Date()) {
  if (caller.plan === "pro") return;
  await assertWordsLeft(caller, db, now);
  const key = `llm:${caller.device}:${weekWindow(now).key}`;
  const n = await db.incrby(key, 1);
  if (n === 1) await db.expire(key, 60 * 60 * 24 * 10);
  if (n > FREE_LLM_CALLS_PER_WEEK) {
    throw new HttpError(402, "Free cloud rewrites used up for this week.", { resets_at: weekWindow(now).resetsAt.toISOString(), upgrade: true });
  }
}

/** Fixed-window limiter: `limit` requests per minute per bucket. */
export async function rateLimit(bucket: string, limit: number, db = store(), now = new Date()) {
  const key = `rl:${bucket}:${Math.floor(now.getTime() / 60000)}`;
  const n = await db.incrby(key, 1);
  if (n === 1) await db.expire(key, 120);
  if (n > limit) throw new HttpError(429, "Too many requests. Slow down a little.");
}

export function wordCount(text: string): number {
  return (text.match(/[\p{L}\p{N}][\p{L}\p{N}'’-]*/gu) ?? []).length;
}

// MARK: - HTTP helpers

export function json(body: unknown, status = 200, headers: Record<string, string> = {}) {
  return new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json", ...headers } });
}

export function fail(err: unknown) {
  if (err instanceof HttpError) {
    return json({ error: { message: err.message, ...err.extra } }, err.status);
  }
  console.error(err);
  return json({ error: { message: "Something went wrong on our side." } }, 500);
}

export function clientIP(req: Request) {
  return req.headers.get("x-forwarded-for")?.split(",")[0]?.trim() ?? "unknown";
}

export function publicURL(req: Request) {
  return process.env.PUBLIC_URL ?? new URL(req.url).origin;
}
