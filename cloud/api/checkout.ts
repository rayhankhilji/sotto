// Starts a Stripe Checkout subscription for this device. The webhook mints the license.
import { fail, HttpError, identify, json, publicURL } from "../lib/core.ts";
import { stripe } from "../lib/stripe.ts";

export async function POST(req: Request) {
  try {
    const caller = await identify(req);
    if (caller.plan === "pro") throw new HttpError(409, "You're already on Pro.");
    const { interval } = (await req.json().catch(() => ({}))) as { interval?: string };
    const price = interval === "year" ? process.env.STRIPE_PRICE_YEARLY : process.env.STRIPE_PRICE_MONTHLY;
    if (!price) throw new HttpError(500, "Billing isn't configured yet.");
    const base = publicURL(req);
    const session = await stripe().checkout.sessions.create({
      mode: "subscription",
      line_items: [{ price, quantity: 1 }],
      client_reference_id: caller.device,
      metadata: { device: caller.device },
      subscription_data: { metadata: { device: caller.device } },
      allow_promotion_codes: true,
      success_url: `${base}/api/upgraded?session_id={CHECKOUT_SESSION_ID}`,
      cancel_url: `${base}/api/upgraded?canceled=1`,
    });
    return json({ url: session.url });
  } catch (err) {
    return fail(err);
  }
}
