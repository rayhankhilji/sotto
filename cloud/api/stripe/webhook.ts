// Stripe webhook: mints a license on checkout, keeps its status in sync with the subscription.
import type Stripe from "stripe";
import { bindDevice, json, newLicenseKey, store, type License } from "../../lib/core.ts";
import { stripe } from "../../lib/stripe.ts";

export async function POST(req: Request) {
  const raw = await req.text();
  let event: Stripe.Event;
  try {
    event = await stripe().webhooks.constructEventAsync(raw, req.headers.get("stripe-signature") ?? "", process.env.STRIPE_WEBHOOK_SECRET!);
  } catch {
    return json({ error: "bad signature" }, 400);
  }
  const db = store();

  switch (event.type) {
    case "checkout.session.completed": {
      const s = event.data.object as Stripe.Checkout.Session;
      const customerId = String(s.customer);
      const device = s.client_reference_id ?? s.metadata?.device;
      const existingKey = await db.get<string>(`cust:${customerId}`);
      let license = existingKey ? await db.get<License>(`lic:${existingKey}`) : null;
      if (!license) {
        license = {
          key: newLicenseKey(),
          customerId,
          subscriptionId: s.subscription ? String(s.subscription) : undefined,
          status: "active",
          devices: [],
          email: s.customer_details?.email ?? undefined,
        };
        await db.set(`cust:${customerId}`, license.key);
      } else {
        license.status = "active";
        license.subscriptionId = s.subscription ? String(s.subscription) : license.subscriptionId;
      }
      await db.set(`session:${s.id}`, license.key, { ex: 60 * 60 * 24 * 7 });
      if (device) await bindDevice(license, device, db).catch(() => db.set(`lic:${license!.key}`, license));
      else await db.set(`lic:${license.key}`, license);
      break;
    }
    case "customer.subscription.created":
    case "customer.subscription.updated":
    case "customer.subscription.deleted": {
      const sub = event.data.object as Stripe.Subscription;
      const key = await db.get<string>(`cust:${String(sub.customer)}`);
      const license = key ? await db.get<License>(`lic:${key}`) : null;
      if (license) {
        license.status = event.type === "customer.subscription.deleted" ? "canceled" : sub.status;
        license.subscriptionId = sub.id;
        await db.set(`lic:${license.key}`, license);
      }
      break;
    }
  }
  return json({ received: true });
}
