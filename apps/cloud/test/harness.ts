import { Database, type SQLQueryBindings } from "bun:sqlite";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { createApp } from "../src/app.ts";
import type { D1Database, D1PreparedStatement, D1Result, D1Value } from "../src/d1.ts";
import type { Env } from "../src/env.ts";

/** D1 over an in-memory bun:sqlite database with the real migrations applied. */
export function fakeD1(): D1Database & { sqlite: Database } {
  const sqlite = new Database(":memory:", { strict: false });
  const dir = join(import.meta.dir, "..", "migrations");
  for (const file of readdirSync(dir).sort()) sqlite.exec(readFileSync(join(dir, file), "utf8"));

  const execute = (sql: string, values: D1Value[]): D1Result => {
    const stmt = sqlite.prepare(sql);
    const params = values as SQLQueryBindings[];
    if (stmt.columnNames.length > 0) {
      const results = stmt.all(...params) as Record<string, unknown>[];
      return { results, meta: { changes: results.length } };
    }
    const { changes } = stmt.run(...params);
    return { results: [], meta: { changes } };
  };

  const statement = (sql: string, values: D1Value[] = []): D1PreparedStatement & { exec(): D1Result } => ({
    bind: (...next: D1Value[]) => statement(sql, next),
    first: async <T>() => (execute(sql, values).results[0] as T | undefined) ?? null,
    all: async <T>() => execute(sql, values) as D1Result<T>,
    run: async () => execute(sql, values),
    exec: () => execute(sql, values),
  });

  return {
    sqlite,
    prepare: (sql) => statement(sql),
    batch: async (statements) =>
      sqlite.transaction(() => statements.map((s) => (s as ReturnType<typeof statement>).exec()))(),
  };
}

export interface Recorded {
  method: string;
  path: string;
  headers: Headers;
  body: string;
  form: Awaited<ReturnType<Request["formData"]>> | null;
}

type Responder = (req: Recorded) => Response | Promise<Response>;

/** One local HTTP server standing in for OpenRouter (/openrouter), Groq (/groq) and Stripe (/stripe). */
export interface FakeUpstream {
  url: string;
  requests: Recorded[];
  on(path: string, responder: Responder): void;
  stop(): void;
}

export function startFakeUpstream(): FakeUpstream {
  const routes = new Map<string, Responder>();
  const requests: Recorded[] = [];
  const server = Bun.serve({
    port: 0,
    async fetch(req) {
      const path = new URL(req.url).pathname;
      const isForm = req.headers.get("content-type")?.startsWith("multipart/form-data");
      const recorded: Recorded = isForm
        ? { method: req.method, path, headers: req.headers, body: "", form: await req.formData() }
        : { method: req.method, path, headers: req.headers, body: await req.text(), form: null };
      requests.push(recorded);
      const responder = routes.get(path);
      if (!responder) return new Response(`no fake for ${path}`, { status: 599 });
      return responder(recorded);
    },
  });
  return {
    url: `http://localhost:${server.port}`,
    requests,
    on: (path, responder) => routes.set(path, responder),
    stop: () => server.stop(true),
  };
}

export const CHAT_MODELS = [
  {
    id: "sotto-fast",
    upstream: "vendor/fast-1",
    label: "Fast",
    tier: "fast",
    contextWindow: 200000,
    plans: ["free", "pro"],
  },
  {
    id: "sotto-balanced",
    upstream: "vendor/balanced-2",
    label: "Balanced",
    tier: "balanced",
    contextWindow: 1000000,
    plans: ["pro"],
  },
];

export function testEnv(db: D1Database, upstream: string, overrides: Partial<Env> = {}): Env {
  return {
    DB: db,
    PUBLIC_URL: "https://cloud.example.test",
    OPENROUTER_BASE_URL: `${upstream}/openrouter`,
    GROQ_BASE_URL: `${upstream}/groq`,
    STRIPE_API_BASE: `${upstream}/stripe`,
    CHAT_MODELS: JSON.stringify(CHAT_MODELS),
    TRANSCRIPTION_MODEL: JSON.stringify({ id: "sotto-transcribe", upstream: "whisper-x", label: "Whisper" }),
    FREE_COMPILES_PER_WEEK: "3",
    FREE_TRANSCRIPTIONS_PER_WEEK: "2",
    PRO_REQUESTS_PER_DAY: "5",
    REQUESTS_PER_MINUTE: "100",
    TRIALS_PER_IP_PER_DAY: "3",
    MAX_DEVICES_PER_LICENSE: "2",
    OPENROUTER_API_KEY: "or-server-key",
    GROQ_API_KEY: "groq-server-key",
    HASH_SECRET: "test-hash-secret",
    STRIPE_SECRET_KEY: "sk_test_server",
    STRIPE_WEBHOOK_SECRET: "whsec_test",
    STRIPE_PRICE_MONTHLY: "price_month",
    STRIPE_PRICE_YEARLY: "price_year",
    ...overrides,
  };
}

/** A clock tests can move. */
export function clock(start = "2026-12-15T12:00:00Z") {
  let current = new Date(start);
  return {
    now: () => current,
    set: (iso: string) => {
      current = new Date(iso);
    },
    advance: (ms: number) => {
      current = new Date(current.getTime() + ms);
    },
  };
}

export interface Harness {
  db: ReturnType<typeof fakeD1>;
  upstream: FakeUpstream;
  time: ReturnType<typeof clock>;
  env: Env;
  /** Every line the service logged, serialised as it would be in production. */
  logs: string[];
  call(
    method: string,
    path: string,
    init?: { json?: unknown; key?: string; headers?: Record<string, string>; body?: RequestInit["body"] },
  ): Promise<Response>;
  trial(deviceId?: string, ip?: string): Promise<{ apiKey: string; account: AccountView }>;
  account(apiKey: string): Promise<AccountView>;
  /** Marks the account behind `apiKey` as an active Pro subscriber, as the Stripe webhook would. */
  makePro(apiKey: string): void;
}

let deviceCounter = 0;
export const newDeviceId = () => `device-${String(++deviceCounter).padStart(12, "0")}-${crypto.randomUUID()}`;

export function harness(overrides: Partial<Env> = {}): Harness {
  const db = fakeD1();
  const upstream = startFakeUpstream();
  const time = clock();
  const env = testEnv(db, upstream.url, overrides);
  const logs: string[] = [];
  const app = createApp({ now: time.now, log: (fields) => logs.push(JSON.stringify(fields)) });
  const call: Harness["call"] = async (method, path, init = {}) => {
    const headers = new Headers(init.headers);
    if (init.key) headers.set("authorization", `Bearer ${init.key}`);
    let body = init.body;
    if (init.json !== undefined) {
      headers.set("content-type", "application/json");
      body = JSON.stringify(init.json);
    }
    return app.fetch(
      new Request(`https://cloud.example.test${path}`, { method, headers, body: body ?? null }),
      env,
    );
  };
  return {
    db,
    upstream,
    time,
    env,
    logs,
    call,
    async trial(deviceId = newDeviceId(), ip = "203.0.113.7") {
      const res = await call("POST", "/v1/license/trial", {
        json: { deviceId },
        headers: { "cf-connecting-ip": ip },
      });
      if (res.status !== 200) throw new Error(`trial failed: ${res.status} ${await res.text()}`);
      return (await res.json()) as { apiKey: string; account: AccountView };
    },
    async account(apiKey) {
      const res = await call("GET", "/v1/account", { key: apiKey });
      if (res.status !== 200) throw new Error(`account failed: ${res.status} ${await res.text()}`);
      return (await res.json()) as AccountView;
    },
    makePro(apiKey) {
      const hash = new Bun.CryptoHasher("sha256").update(apiKey).digest("hex");
      db.sqlite
        .prepare(
          `UPDATE accounts SET subscription_status = 'active', stripe_customer_id = 'cus_' || id, stripe_subscription_id = 'sub_' || id
           WHERE id = (SELECT account_id FROM api_keys WHERE key_hash = ?1)`,
        )
        .run(hash);
    },
  };
}

/** JSON response for fakes. (`Response.json` resolves to a different Response type under Bun + DOM typings.) */
export function json(body: unknown, init: ResponseInit = {}): Response {
  return new Response(JSON.stringify(body), { ...init, headers: { "content-type": "application/json" } });
}

export interface AccountView {
  plan: "free" | "pro";
  usage: {
    compiles: { used: number; limit: number | null };
    transcriptions: { used: number; limit: number | null };
    resetsAt: string;
    fairUsePerDay?: number;
  };
  subscription: { status: string; currentPeriodEnd: string | null } | null;
  devices: { id: string; createdAt: string; lastUsedAt: string; current: boolean }[];
  deviceLimit: number;
}

export async function errorOf(
  res: Response,
): Promise<{ message: string; type: string; code: string; resets_at?: string }> {
  const body = (await res.json()) as {
    error: { message: string; type: string; code: string; resets_at?: string };
  };
  return body.error;
}
