// Stripe customer portal: cancel, change plan, update card, invoices.
import { fail, HttpError, identify, json, publicURL } from "../lib/core.ts";
import { stripe } from "../lib/stripe.ts";

export async function POST(req: Request) {
  try {
    const caller = await identify(req);
    if (!caller.license) throw new HttpError(404, "No subscription on this Mac.");
    const session = await stripe().billingPortal.sessions.create({
      customer: caller.license.customerId,
      return_url: `${publicURL(req)}/api/upgraded?portal=1`,
    });
    return json({ url: session.url });
  } catch (err) {
    return fail(err);
  }
}
