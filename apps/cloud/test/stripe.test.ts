import { afterEach, describe, expect, test } from "bun:test";
import Stripe from "stripe";
import { errorOf, type Harness, harness, json } from "./harness.ts";

// The official SDK signs test payloads exactly as Stripe does; our verifier must accept them.
const stripeSdk = new Stripe("sk_test_unused");

let h: Harness;
afterEach(() => h.upstream.stop());

const nowSec = () => Math.floor(h.time.now().getTime() / 1000);

async function deliver(
  event: Record<string, unknown>,
  opts: { secret?: string; timestamp?: number; tamper?: boolean } = {},
) {
  const payload = JSON.stringify(event);
  const signature = await stripeSdk.webhooks.generateTestHeaderStringAsync({
    payload,
    secret: opts.secret ?? "whsec_test",
    timestamp: opts.timestamp ?? nowSec(),
  });
  return h.call("POST", "/v1/stripe/webhook", {
    body: opts.tamper ? payload.replace("cus_", "cus_evil") : payload,
    headers: { "stripe-signature": signature, "content-type": "application/json" },
  });
}

async function accountIdOf(apiKey: string): Promise<string> {
  const hash = new Bun.CryptoHasher("sha256").update(apiKey).digest("hex");
  const row = h.db.sqlite.prepare("SELECT account_id FROM api_keys WHERE key_hash = ?1").get(hash) as {
    account_id: string;
  };
  return row.account_id;
}

let eventCounter = 0;
const event = (type: string, object: Record<string, unknown>, created = nowSec()) => ({
  id: `evt_${++eventCounter}`,
  object: "event",
  type,
  created,
  data: { object },
});

const checkoutCompleted = (accountId: string) =>
  event("checkout.session.completed", {
    id: "cs_test_1",
    object: "checkout.session",
    mode: "subscription",
    client_reference_id: accountId,
    customer: "cus_123",
    subscription: "sub_123",
    payment_status: "paid",
  });

const subscriptionEvent = (
  type: string,
  status: string,
  created: number,
  metadata: Record<string, string>,
  periodEnd = 1_800_000_000,
) =>
  event(
    type,
    {
      id: "sub_123",
      object: "subscription",
      customer: "cus_123",
      status,
      metadata,
      items: { data: [{ id: "si_1", current_period_end: periodEnd }] },
    },
    created,
  );

describe("POST /v1/stripe/webhook", () => {
  test("rejects bad, tampered, stale and missing signatures", async () => {
    h = harness();
    const e = checkoutCompleted("acct");
    expect((await deliver(e, { secret: "whsec_other" })).status).toBe(400);
    expect((await deliver(e, { tamper: true })).status).toBe(400);
    expect((await deliver(e, { timestamp: nowSec() - 301 })).status).toBe(400);
    const unsigned = await h.call("POST", "/v1/stripe/webhook", { body: JSON.stringify(e) });
    expect(unsigned.status).toBe(400);
    expect((await errorOf(unsigned)).code).toBe("invalid_signature");
    expect((await deliver(e, { timestamp: nowSec() - 299 })).status).toBe(200);
  });

  test("a completed checkout upgrades the account that started it, once", async () => {
    h = harness();
    const { apiKey } = await h.trial();
    const e = checkoutCompleted(await accountIdOf(apiKey));
    const res = await deliver(e);
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ received: true, result: "applied" });
    const account = await h.account(apiKey);
    expect(account.plan).toBe("pro");
    expect(account.subscription?.status).toBe("active");

    const replay = await deliver(e);
    expect(await replay.json()).toEqual({ received: true, result: "duplicate" });
  });

  test("subscription updates set status and period end; out-of-order deliveries never roll back", async () => {
    h = harness();
    const { apiKey } = await h.trial();
    const accountId = await accountIdOf(apiKey);
    const t = nowSec();
    // Stripe can deliver subscription.created before checkout.session.completed.
    await deliver(subscriptionEvent("customer.subscription.created", "active", t, { account_id: accountId }));
    await deliver(checkoutCompleted(accountId));
    let account = await h.account(apiKey);
    expect(account.plan).toBe("pro");
    expect(account.subscription?.currentPeriodEnd).toBe(new Date(1_800_000_000 * 1000).toISOString());

    await deliver(
      subscriptionEvent("customer.subscription.deleted", "canceled", t + 20, { account_id: accountId }),
    );
    // An older update arriving late is ignored.
    const late = await deliver(
      subscriptionEvent("customer.subscription.updated", "active", t + 10, { account_id: accountId }),
    );
    expect(late.status).toBe(200);
    account = await h.account(apiKey);
    expect(account.plan).toBe("free");
    expect(account.subscription?.status).toBe("canceled");
  });

  test("past_due keeps Pro during Stripe's retries; unpaid ends it", async () => {
    h = harness();
    const { apiKey } = await h.trial();
    const accountId = await accountIdOf(apiKey);
    await deliver(checkoutCompleted(accountId));
    await deliver(
      subscriptionEvent("customer.subscription.updated", "past_due", nowSec() + 1, { account_id: accountId }),
    );
    expect((await h.account(apiKey)).plan).toBe("pro");
    await deliver(
      subscriptionEvent("customer.subscription.updated", "unpaid", nowSec() + 2, { account_id: accountId }),
    );
    expect((await h.account(apiKey)).plan).toBe("free");
  });

  test("an old subscription ending never cancels the newer one that replaced it", async () => {
    h = harness();
    const { apiKey } = await h.trial();
    const accountId = await accountIdOf(apiKey);
    const t = nowSec();
    await deliver(checkoutCompleted(accountId));
    await deliver(
      subscriptionEvent("customer.subscription.updated", "unpaid", t + 1, { account_id: accountId }),
    );
    expect((await h.account(apiKey)).plan).toBe("free");
    // Unpaid isn't Pro, so they can check out again: a second subscription on the same customer.
    const second = {
      id: "sub_456",
      object: "subscription",
      customer: "cus_123",
      metadata: { account_id: accountId },
    };
    await deliver(
      event("checkout.session.completed", {
        id: "cs_test_2",
        object: "checkout.session",
        mode: "subscription",
        client_reference_id: accountId,
        customer: "cus_123",
        subscription: "sub_456",
      }),
    );
    await deliver(event("customer.subscription.created", { ...second, status: "active" }, t + 2));
    expect((await h.account(apiKey)).plan).toBe("pro");
    // Later, Stripe finally cancels the first one.
    await deliver(
      subscriptionEvent("customer.subscription.deleted", "canceled", t + 30, { account_id: accountId }),
    );
    const account = await h.account(apiKey);
    expect(account.plan).toBe("pro");
    expect(account.subscription?.status).toBe("active");
  });

  test("subscriptions without our metadata are matched by customer", async () => {
    h = harness();
    const { apiKey } = await h.trial();
    await deliver(checkoutCompleted(await accountIdOf(apiKey)));
    await deliver(subscriptionEvent("customer.subscription.updated", "canceled", nowSec() + 5, {}));
    expect((await h.account(apiKey)).plan).toBe("free");
  });

  test("other event types are acknowledged and ignored", async () => {
    h = harness();
    const res = await deliver(event("invoice.paid", { id: "in_1" }));
    expect(await res.json()).toEqual({ received: true, result: "ignored" });
  });

  test("without a webhook secret configured it refuses rather than trusting the payload", async () => {
    h = harness({ STRIPE_WEBHOOK_SECRET: "" });
    expect((await deliver(checkoutCompleted("acct"))).status).toBe(503);
  });
});

describe("billing sessions", () => {
  test("checkout creates a subscription session tied to the account, with the price from env", async () => {
    h = harness();
    h.upstream.on("/stripe/v1/checkout/sessions", () =>
      json({ id: "cs_1", url: "https://checkout.stripe.test/cs_1" }),
    );
    const { apiKey } = await h.trial();
    const res = await h.call("POST", "/v1/billing/checkout", { key: apiKey, json: { interval: "year" } });
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ url: "https://checkout.stripe.test/cs_1" });

    const sent = h.upstream.requests[0];
    expect(sent?.headers.get("authorization")).toBe("Bearer sk_test_server");
    const params = new URLSearchParams(sent?.body);
    const accountId = await accountIdOf(apiKey);
    expect(params.get("mode")).toBe("subscription");
    expect(params.get("line_items[0][price]")).toBe("price_year");
    expect(params.get("client_reference_id")).toBe(accountId);
    expect(params.get("subscription_data[metadata][account_id]")).toBe(accountId);
    expect(params.get("success_url")).toBe("https://cloud.example.test/billing/done");
    expect(params.get("cancel_url")).toBe("https://cloud.example.test/billing/cancelled");
  });

  test("checkout without prices configured says so; Pro accounts can't check out twice", async () => {
    h = harness({ STRIPE_PRICE_MONTHLY: "" });
    const { apiKey } = await h.trial();
    const unconfigured = await h.call("POST", "/v1/billing/checkout", { key: apiKey });
    expect(unconfigured.status).toBe(503);
    expect((await errorOf(unconfigured)).code).toBe("billing_not_configured");
    expect(
      (await h.call("POST", "/v1/billing/checkout", { key: apiKey, json: { interval: "week" } })).status,
    ).toBe(400);

    h.makePro(apiKey);
    const twice = await h.call("POST", "/v1/billing/checkout", { key: apiKey, json: { interval: "year" } });
    expect(twice.status).toBe(409);
  });

  test("Stripe errors surface as a 502 without leaking Stripe's response", async () => {
    h = harness();
    h.upstream.on("/stripe/v1/checkout/sessions", () =>
      json(
        { error: { type: "invalid_request_error", message: "No such price: 'price_month'" } },
        { status: 400 },
      ),
    );
    const { apiKey } = await h.trial();
    const res = await h.call("POST", "/v1/billing/checkout", { key: apiKey });
    expect(res.status).toBe(502);
    expect((await errorOf(res)).message).not.toContain("price_month");
  });

  test("the portal needs a billing account and opens for the account's customer", async () => {
    h = harness();
    h.upstream.on("/stripe/v1/billing_portal/sessions", () =>
      json({ url: "https://billing.stripe.test/p_1" }),
    );
    const { apiKey } = await h.trial();
    const none = await h.call("POST", "/v1/billing/portal", { key: apiKey });
    expect(none.status).toBe(404);
    expect((await errorOf(none)).code).toBe("no_billing_account");

    h.makePro(apiKey);
    const res = await h.call("POST", "/v1/billing/portal", { key: apiKey });
    expect(await res.json()).toEqual({ url: "https://billing.stripe.test/p_1" });
    const params = new URLSearchParams(h.upstream.requests[0]?.body);
    expect(params.get("customer")).toBe(`cus_${await accountIdOf(apiKey)}`);
    expect(params.get("return_url")).toBe("https://cloud.example.test/billing/return");
  });

  test("return pages render", async () => {
    h = harness();
    for (const path of ["/billing/done", "/billing/cancelled", "/billing/return"]) {
      const res = await h.call("GET", path);
      expect(res.status).toBe(200);
      expect(res.headers.get("content-type")).toContain("text/html");
      expect(await res.text()).toContain("<h1>");
    }
  });
});
