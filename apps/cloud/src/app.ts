import { Hono } from "hono";
import { routePath } from "hono/route";
import {
  activateLicence,
  authenticate,
  type Caller,
  issueLicence,
  listDevices,
  mintTrial,
  parseDeviceId,
  removeDevice,
} from "./accounts.ts";
import { MAX_BODY_BYTES, parseChatRequest, upstreamChatBody } from "./chat.ts";
import type { D1Database } from "./d1.ts";
import { type Config, ConfigError, type Env, parseConfig } from "./env.ts";
import { ApiError, badRequest } from "./errors.ts";
import { consoleLog, type Log } from "./log.ts";
import { charge, refund, weeklyUsage } from "./metering.ts";
import { page } from "./pages.ts";
import { applyEvent, stripePost, verifyWebhook } from "./stripe.ts";
import { callUpstream } from "./upstream.ts";

const MAX_AUDIO_BYTES = 25 * 1024 * 1024;
const CHAT_TIMEOUT_MS = 90_000;
const TRANSCRIBE_TIMEOUT_MS = 60_000;

type AppEnv = { Bindings: Env; Variables: { config: Config } };

export interface AppOptions {
  /** Injectable clock for tests. */
  now?: () => Date;
  log?: Log;
}

export function createApp(options: AppOptions = {}) {
  const now = options.now ?? (() => new Date());
  const log = options.log ?? consoleLog;
  const app = new Hono<AppEnv>();

  // One metadata line per request. Never the body, never a key.
  app.use(async (c, next) => {
    const started = Date.now();
    await next();
    log({ method: c.req.method, route: routePath(c, -1), status: c.res.status, ms: Date.now() - started });
  });

  app.use(async (c, next) => {
    c.set("config", parseConfig(c.env));
    await next();
  });

  app.onError((err) => {
    if (err instanceof ApiError) return err.toResponse(now());
    log({
      event: "error",
      kind: err instanceof ConfigError ? "config" : err.name,
      message: err.message.slice(0, 200),
    });
    return new ApiError(
      500,
      "api_error",
      "internal_error",
      "Something went wrong on our side. Try again.",
    ).toResponse();
  });

  app.notFound((c) =>
    new ApiError(
      404,
      "not_found_error",
      "not_found",
      `No route for ${c.req.method} ${new URL(c.req.url).pathname}.`,
    ).toResponse(),
  );

  app.get("/", (c) => c.json({ service: "Sotto Cloud", status: "ok" }));

  app.get("/v1/models", (c) => {
    const { chatModels, transcriptionModel } = c.var.config;
    return c.json({
      object: "list",
      data: [
        ...chatModels.map((m) => ({
          id: m.id,
          object: "model",
          owned_by: "sotto",
          type: "chat",
          label: m.label,
          tier: m.tier,
          context_window: m.contextWindow,
          plans: m.plans,
        })),
        {
          id: transcriptionModel.id,
          object: "model",
          owned_by: "sotto",
          type: "transcription",
          label: transcriptionModel.label,
          plans: ["free", "pro"],
        },
      ],
    });
  });

  app.post("/v1/chat/completions", async (c) => {
    const at = now();
    const caller = await authenticate(c.env.DB, c.req.header("authorization"), at);
    const request = parseChatRequest(await readJson(c.req.raw), c.var.config.chatModels, caller.plan);
    const apiKey = requireSecret(c.env.OPENROUTER_API_KEY, "OPENROUTER_API_KEY", log);
    const charges = await charge(c.env.DB, c.var.config, caller.account.id, caller.plan, "chat", at);
    try {
      return await callUpstream(
        `${c.var.config.openRouterBaseUrl}/chat/completions`,
        {
          method: "POST",
          headers: {
            authorization: `Bearer ${apiKey}`,
            "content-type": "application/json",
            "x-title": "Sotto",
          },
          body: JSON.stringify(upstreamChatBody(request)),
        },
        CHAT_TIMEOUT_MS,
        c.req.raw.signal,
        log,
      );
    } catch (err) {
      await refund(c.env.DB, caller.account.id, charges);
      throw err;
    }
  });

  app.post("/v1/audio/transcriptions", async (c) => {
    const at = now();
    const caller = await authenticate(c.env.DB, c.req.header("authorization"), at);
    const { transcriptionModel } = c.var.config;
    const body = await readBounded(c.req.raw, MAX_AUDIO_BYTES + 64 * 1024, "Audio files can be up to 25 MB.");
    const contentType = c.req.header("content-type") ?? "";
    const form = await new Response(body, { headers: { "content-type": contentType } })
      .formData()
      .catch(() => {
        throw badRequest("Send the audio as multipart/form-data with a `file` field.");
      });
    const file = form.get("file");
    if (!(file instanceof Blob) || file.size === 0) throw badRequest("Missing audio `file`.", "file");
    if (file.size > MAX_AUDIO_BYTES) throw tooLarge("Audio files can be up to 25 MB.");
    const model = form.get("model");
    if (model !== null && model !== transcriptionModel.id) {
      throw new ApiError(
        404,
        "not_found_error",
        "model_not_found",
        `Use model ${transcriptionModel.id} for transcription.`,
        {
          param: "model",
        },
      );
    }
    const upstream = new FormData();
    upstream.set("file", file, file instanceof File && file.name ? file.name : "audio.wav");
    upstream.set("model", transcriptionModel.upstream);
    const responseFormat = optionalField(form, "response_format", (v) =>
      ["json", "text", "verbose_json"].includes(v),
    );
    upstream.set("response_format", responseFormat ?? "json");
    const language = optionalField(form, "language", (v) => /^[a-z]{2,3}$/.test(v));
    if (language) upstream.set("language", language);
    const prompt = optionalField(form, "prompt", (v) => v.length <= 2000);
    if (prompt) upstream.set("prompt", prompt);
    const temperature = optionalField(form, "temperature", (v) => Number(v) >= 0 && Number(v) <= 1);
    if (temperature) upstream.set("temperature", temperature);

    const apiKey = requireSecret(c.env.GROQ_API_KEY, "GROQ_API_KEY", log);
    const charges = await charge(c.env.DB, c.var.config, caller.account.id, caller.plan, "transcribe", at);
    try {
      return await callUpstream(
        `${c.var.config.groqBaseUrl}/audio/transcriptions`,
        { method: "POST", headers: { authorization: `Bearer ${apiKey}` }, body: upstream },
        TRANSCRIBE_TIMEOUT_MS,
        c.req.raw.signal,
        log,
      );
    } catch (err) {
      await refund(c.env.DB, caller.account.id, charges);
      throw err;
    }
  });

  app.post("/v1/license/trial", async (c) => {
    const body = await readJsonObject(c.req.raw);
    const deviceId = parseDeviceId(body.deviceId);
    const hashSecret = requireSecret(c.env.HASH_SECRET, "HASH_SECRET", log);
    const ip = c.req.header("cf-connecting-ip") ?? "unknown";
    const at = now();
    const { apiKey } = await mintTrial(c.env.DB, c.var.config, hashSecret, deviceId, ip, at);
    const caller = await authenticate(c.env.DB, `Bearer ${apiKey}`, at);
    return c.json({ apiKey, account: await accountView(c.env.DB, c.var.config, caller, at) });
  });

  app.post("/v1/license/activate", async (c) => {
    const body = await readJsonObject(c.req.raw);
    const deviceId = parseDeviceId(body.deviceId);
    const hashSecret = requireSecret(c.env.HASH_SECRET, "HASH_SECRET", log);
    const at = now();
    const { apiKey } = await activateLicence(
      c.env.DB,
      c.var.config,
      hashSecret,
      body.licenceKey,
      deviceId,
      at,
    );
    const caller = await authenticate(c.env.DB, `Bearer ${apiKey}`, at);
    return c.json({ apiKey, account: await accountView(c.env.DB, c.var.config, caller, at) });
  });

  app.post("/v1/license/issue", async (c) => {
    const caller = await authenticate(c.env.DB, c.req.header("authorization"), now());
    return c.json({ licenceKey: await issueLicence(c.env.DB, caller) });
  });

  app.get("/v1/account", async (c) => {
    const at = now();
    const caller = await authenticate(c.env.DB, c.req.header("authorization"), at);
    return c.json(await accountView(c.env.DB, c.var.config, caller, at));
  });

  app.delete("/v1/account/devices/:id", async (c) => {
    const caller = await authenticate(c.env.DB, c.req.header("authorization"), now());
    await removeDevice(c.env.DB, caller, c.req.param("id"));
    return c.json({ removed: true });
  });

  app.post("/v1/billing/checkout", async (c) => {
    const caller = await authenticate(c.env.DB, c.req.header("authorization"), now());
    const body = await readJsonObject(c.req.raw, true);
    const interval = body.interval ?? "month";
    if (interval !== "month" && interval !== "year")
      throw badRequest("interval must be month or year.", "interval");
    if (caller.plan === "pro") {
      throw new ApiError(
        409,
        "invalid_request_error",
        "already_pro",
        "This account is already on Pro. Manage it from billing.",
      );
    }
    const price = interval === "year" ? c.env.STRIPE_PRICE_YEARLY : c.env.STRIPE_PRICE_MONTHLY;
    const { stripeApiBase } = c.var.config;
    const publicUrl = c.var.config.publicUrl ?? new URL(c.req.url).origin;
    const session = await stripePost(
      { apiBase: stripeApiBase, secretKey: requireBilling(c.env.STRIPE_SECRET_KEY) },
      "/v1/checkout/sessions",
      log,
      {
        mode: "subscription",
        "line_items[0][price]": requireBilling(price),
        "line_items[0][quantity]": "1",
        client_reference_id: caller.account.id,
        "subscription_data[metadata][account_id]": caller.account.id,
        allow_promotion_codes: "true",
        success_url: `${publicUrl}/billing/done`,
        cancel_url: `${publicUrl}/billing/cancelled`,
        ...(caller.account.stripe_customer_id ? { customer: caller.account.stripe_customer_id } : {}),
      },
    );
    if (typeof session.url !== "string") throw new Error("Stripe checkout session without url");
    return c.json({ url: session.url });
  });

  app.post("/v1/billing/portal", async (c) => {
    const caller = await authenticate(c.env.DB, c.req.header("authorization"), now());
    const customer = caller.account.stripe_customer_id;
    if (!customer) {
      throw new ApiError(
        404,
        "not_found_error",
        "no_billing_account",
        "There's no billing account yet. Upgrade to Pro first.",
      );
    }
    const session = await stripePost(
      { apiBase: c.var.config.stripeApiBase, secretKey: requireBilling(c.env.STRIPE_SECRET_KEY) },
      "/v1/billing_portal/sessions",
      log,
      { customer, return_url: `${c.var.config.publicUrl ?? new URL(c.req.url).origin}/billing/return` },
    );
    if (typeof session.url !== "string") throw new Error("Stripe portal session without url");
    return c.json({ url: session.url });
  });

  app.post("/v1/stripe/webhook", async (c) => {
    const secret = requireSecret(c.env.STRIPE_WEBHOOK_SECRET, "STRIPE_WEBHOOK_SECRET", log);
    const payload = await c.req.text();
    const at = now();
    const event = await verifyWebhook(payload, c.req.header("stripe-signature"), secret, at);
    if (!event) throw badRequest("Invalid Stripe signature.", undefined, "invalid_signature");
    const result = await applyEvent(c.env.DB, event, at);
    log({ event: "stripe_webhook", type: event.type, result });
    return c.json({ received: true, result });
  });

  app.get("/billing/done", (c) =>
    c.html(
      page(
        "You're on Pro",
        "Head back to Sotto. It picks up Pro within a few seconds; you can close this tab.",
      ),
    ),
  );
  app.get("/billing/cancelled", (c) =>
    c.html(page("Checkout cancelled", "Nothing was charged. Sotto keeps working on the free plan.")),
  );
  app.get("/billing/return", (c) =>
    c.html(page("Billing updated", "Your changes are saved. You can close this tab.")),
  );

  return app;
}

async function accountView(db: D1Database, config: Config, caller: Caller, at: Date) {
  const usage = await weeklyUsage(db, caller.account.id, at);
  const pro = caller.plan === "pro";
  const { subscription_status: status, current_period_end: periodEnd } = caller.account;
  return {
    plan: caller.plan,
    usage: {
      compiles: { used: usage.chat, limit: pro ? null : config.freeCompilesPerWeek },
      transcriptions: { used: usage.transcribe, limit: pro ? null : config.freeTranscriptionsPerWeek },
      resetsAt: usage.resetsAt.toISOString(),
      ...(pro ? { fairUsePerDay: config.proRequestsPerDay } : {}),
    },
    subscription: status
      ? { status, currentPeriodEnd: periodEnd === null ? null : new Date(periodEnd * 1000).toISOString() }
      : null,
    devices: await listDevices(db, caller),
    deviceLimit: config.maxDevicesPerLicense,
  };
}

/**
 * The body, refusing more than `max` bytes. Stops reading at the limit rather than buffering whatever a
 * client sends (a chunked body has no Content-Length to check, and the trial route needs no key).
 */
async function readBounded(req: Request, max: number, message: string): Promise<Uint8Array> {
  if (Number(req.headers.get("content-length") ?? 0) > max) throw tooLarge(message);
  if (!req.body) return new Uint8Array();
  const reader = req.body.getReader();
  const chunks: Uint8Array[] = [];
  let size = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.byteLength;
    if (size > max) {
      await reader.cancel();
      throw tooLarge(message);
    }
    chunks.push(value);
  }
  const body = new Uint8Array(size);
  let offset = 0;
  for (const chunk of chunks) {
    body.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return body;
}

async function readJson(req: Request): Promise<unknown> {
  const bytes = await readBounded(req, MAX_BODY_BYTES, "Request bodies can be up to 1 MB.");
  const text = new TextDecoder().decode(bytes);
  try {
    return JSON.parse(text);
  } catch {
    throw badRequest("The request body isn't valid JSON.");
  }
}

async function readJsonObject(req: Request, allowEmpty = false): Promise<Record<string, unknown>> {
  if (allowEmpty && (req.headers.get("content-length") === "0" || req.body === null)) return {};
  const body = await readJson(req);
  if (typeof body !== "object" || body === null || Array.isArray(body)) {
    throw badRequest("The request body must be a JSON object.");
  }
  return body as Record<string, unknown>;
}

function optionalField(
  form: { get(name: string): unknown },
  name: string,
  valid: (v: string) => boolean,
): string | undefined {
  const value = form.get(name);
  if (value === null || value === "") return undefined;
  if (typeof value !== "string" || !valid(value)) throw badRequest(`Invalid ${name}.`, name);
  return value;
}

const tooLarge = (message: string) =>
  new ApiError(413, "invalid_request_error", "request_too_large", message);

function requireSecret(value: string | undefined, name: string, log: Log): string {
  if (value) return value;
  log({ event: "missing_secret", name });
  throw new ApiError(
    503,
    "api_error",
    "not_configured",
    "Sotto Cloud isn't fully set up yet. Try again later.",
  );
}

function requireBilling(value: string | undefined): string {
  if (value) return value;
  throw new ApiError(503, "api_error", "billing_not_configured", "Upgrading isn't available yet.");
}
