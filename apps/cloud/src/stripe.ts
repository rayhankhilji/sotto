import { PRO_STATUSES } from "./accounts.ts";
import type { D1Database, D1PreparedStatement } from "./d1.ts";
import { ApiError } from "./errors.ts";
import type { Log } from "./log.ts";

/**
 * Stripe over plain fetch: three REST calls and webhook verification. The official SDK works on
 * Workers too, but it's a large bundle for this; tests check our verifier against the SDK's signer.
 */

const SIGNATURE_TOLERANCE_SECONDS = 300;

/** The statuses that keep Pro on, as a SQL list of literals (fixed strings, never input). */
const PRO_STATUS_LIST = [...PRO_STATUSES].map((s) => `'${s}'`).join(", ");

/** Verifies a `Stripe-Signature` header (t=…,v1=…) and returns the parsed event, or null when invalid. */
export async function verifyWebhook(
  payload: string,
  header: string | undefined,
  secret: string,
  now: Date,
): Promise<StripeEvent | null> {
  if (!header) return null;
  let timestamp: number | undefined;
  const signatures: string[] = [];
  for (const part of header.split(",")) {
    const [k, v] = part.split("=", 2);
    if (k?.trim() === "t" && v) timestamp = Number(v);
    if (k?.trim() === "v1" && v && /^[0-9a-f]{64}$/.test(v)) signatures.push(v);
  }
  if (timestamp === undefined || !Number.isInteger(timestamp) || signatures.length === 0) return null;
  if (Math.abs(now.getTime() / 1000 - timestamp) > SIGNATURE_TOLERANCE_SECONDS) return null;

  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["verify"],
  );
  const signed = new TextEncoder().encode(`${timestamp}.${payload}`);
  let valid = false;
  for (const signature of signatures) {
    // subtle.verify compares in constant time.
    if (await crypto.subtle.verify("HMAC", key, fromHex(signature), signed)) valid = true;
  }
  if (!valid) return null;
  return parseEvent(payload);
}

export interface StripeEvent {
  id: string;
  type: string;
  created: number;
  object: Record<string, unknown>;
}

function parseEvent(payload: string): StripeEvent | null {
  try {
    const e = JSON.parse(payload) as Record<string, unknown>;
    const data = e.data as Record<string, unknown> | undefined;
    const object = data?.object;
    if (typeof e.id !== "string" || typeof e.type !== "string" || typeof e.created !== "number") return null;
    if (typeof object !== "object" || object === null) return null;
    return { id: e.id, type: e.type, created: e.created, object: object as Record<string, unknown> };
  } catch {
    return null;
  }
}

function fromHex(hex: string): Uint8Array<ArrayBuffer> {
  const bytes = new Uint8Array(hex.length / 2);
  for (let i = 0; i < bytes.length; i++) bytes[i] = Number.parseInt(hex.slice(i * 2, i * 2 + 2), 16);
  return bytes;
}

/**
 * Applies one verified event. Idempotent twice over: a seen event id is skipped, and each update is safe
 * to repeat, with subscription changes ordered by the event's `created` time so out-of-order deliveries
 * never roll state back.
 * Returns "duplicate" for an event already applied, otherwise "applied" or "ignored".
 */
export async function applyEvent(
  db: D1Database,
  event: StripeEvent,
  now: Date,
): Promise<"applied" | "ignored" | "duplicate"> {
  const seen = await db.prepare("SELECT 1 AS seen FROM stripe_events WHERE id = ?1").bind(event.id).first();
  if (seen) return "duplicate";

  const updates = eventUpdates(db, event);
  await db.batch([
    ...updates,
    db
      .prepare(
        "INSERT INTO stripe_events (id, type, received_at) VALUES (?1, ?2, ?3) ON CONFLICT (id) DO NOTHING",
      )
      .bind(event.id, event.type, Math.floor(now.getTime() / 1000)),
  ]);
  return updates.length > 0 ? "applied" : "ignored";
}

function eventUpdates(db: D1Database, event: StripeEvent): D1PreparedStatement[] {
  const o = event.object;

  if (event.type === "checkout.session.completed") {
    const accountId = str(o.client_reference_id);
    const customer = idOf(o.customer);
    const subscription = idOf(o.subscription);
    if (o.mode !== "subscription" || !accountId || !customer || !subscription) return [];
    // A completed subscription checkout means the first invoice is paid, so Pro starts now even if the
    // subscription events are late. If they already arrived for this subscription, their status stands.
    return [
      db
        .prepare(
          `UPDATE accounts SET stripe_customer_id = ?2, stripe_subscription_id = ?3,
                  subscription_status = CASE WHEN stripe_subscription_id IS ?3 THEN subscription_status ELSE 'active' END
           WHERE id = ?1`,
        )
        .bind(accountId, customer, subscription),
    ];
  }

  if (
    event.type === "customer.subscription.created" ||
    event.type === "customer.subscription.updated" ||
    event.type === "customer.subscription.deleted"
  ) {
    const subscription = str(o.id);
    const customer = idOf(o.customer);
    const status = event.type === "customer.subscription.deleted" ? "canceled" : str(o.status);
    if (!subscription || !customer || !status) return [];
    const metadata = (o.metadata ?? {}) as Record<string, unknown>;
    // Checkout puts our account id on the subscription; fall back to the customer for older ones.
    const accountId = str(metadata.account_id) ?? null;
    // Only subscription events move stripe_event_at, so a late event never overwrites a newer one. An event
    // for another subscription applies only when the account's current one no longer keeps Pro: an old
    // subscription that Stripe cancels later must not end the one that replaced it.
    return [
      db
        .prepare(
          `UPDATE accounts SET stripe_customer_id = ?2, stripe_subscription_id = ?3, subscription_status = ?4,
                  current_period_end = ?5, stripe_event_at = ?6
           WHERE (id = ?1 OR (?1 IS NULL AND stripe_customer_id = ?2))
             AND (stripe_event_at IS NULL OR stripe_event_at <= ?6)
             AND (stripe_subscription_id IS NULL OR stripe_subscription_id = ?3
                  OR subscription_status IS NULL OR subscription_status NOT IN (${PRO_STATUS_LIST}))`,
        )
        .bind(accountId, customer, subscription, status, periodEnd(o), event.created),
    ];
  }
  return [];
}

/** Newer API versions moved current_period_end from the subscription onto its items. */
function periodEnd(subscription: Record<string, unknown>): number | null {
  if (typeof subscription.current_period_end === "number") return subscription.current_period_end;
  const items = (subscription.items as { data?: unknown[] } | undefined)?.data;
  const first = items?.[0] as Record<string, unknown> | undefined;
  return typeof first?.current_period_end === "number" ? first.current_period_end : null;
}

function str(v: unknown): string | undefined {
  return typeof v === "string" && v.length > 0 ? v : undefined;
}

/** Stripe fields are an id string or, when expanded, an object with an id. */
function idOf(v: unknown): string | undefined {
  if (typeof v === "string") return str(v);
  if (typeof v === "object" && v !== null) return str((v as Record<string, unknown>).id);
  return undefined;
}

export interface StripeClient {
  apiBase: string;
  secretKey: string;
}

/** POSTs form-encoded params to the Stripe API and returns the JSON body. */
export async function stripePost(
  client: StripeClient,
  path: string,
  log: Log,
  params: Record<string, string>,
): Promise<Record<string, unknown>> {
  let res: Response;
  try {
    res = await fetch(`${client.apiBase}${path}`, {
      method: "POST",
      headers: {
        authorization: `Bearer ${client.secretKey}`,
        "content-type": "application/x-www-form-urlencoded",
      },
      body: new URLSearchParams(params),
      signal: AbortSignal.timeout(15_000),
    });
  } catch {
    throw new ApiError(
      502,
      "api_error",
      "billing_unreachable",
      "Couldn't reach Stripe. Try again in a moment.",
    );
  }
  const body = (await res.json().catch(() => ({}))) as Record<string, unknown>;
  if (!res.ok) {
    const type = ((body.error ?? {}) as Record<string, unknown>).type;
    log({ event: "stripe_error", status: res.status, type: typeof type === "string" ? type : null });
    throw new ApiError(
      502,
      "api_error",
      "billing_error",
      "Stripe couldn't start that billing session. Try again.",
    );
  }
  return body;
}
