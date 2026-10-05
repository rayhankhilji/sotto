# Sotto Cloud

Tiny backend for hosted dictation: a metered Groq proxy plus Stripe-powered Pro licenses. No user accounts. A Mac is
identified by an anonymous install ID, and buying Pro mints a license key that works on up to 3 Macs.

## Endpoints

| Route | Purpose |
|---|---|
| `POST /api/v1/audio/transcriptions` | OpenAI-compatible STT → Groq `whisper-large-v3-turbo`; counts words |
| `POST /api/v1/chat/completions` | OpenAI-compatible chat → Groq `openai/gpt-oss-20b` / `-120b`, streamed |
| `GET /api/account` | plan, words used/limit, reset time, license key |
| `POST /api/checkout` | Stripe Checkout (monthly/yearly subscription) |
| `POST /api/portal` | Stripe billing portal |
| `POST /api/license/activate` | bind an existing license to this Mac |
| `POST /api/stripe/webhook` | mints/updates licenses from Stripe events |
| `GET /api/upgraded` | post-checkout page that hands the key back via `sotto://activate?key=…` |

Free plan: 2,000 words/week + 400 rewrites/week per Mac. Pro: unlimited (1M words/month fair use).
Requests carry `X-Sotto-Device: <uuid>` and, for Pro, `Authorization: Bearer SOTTO-XXXX-…`.

## Deploy

1. **Vercel project** from this folder (`cloud/` as root directory). Region `iad1` (close to Groq).
2. **Upstash Redis** from the Vercel Marketplace. It injects `KV_REST_API_URL` / `KV_REST_API_TOKEN`.
3. **Groq**: create an API key at console.groq.com and set `GROQ_API_KEY`.
4. **Stripe**:
   - Create a product "Sotto Pro" with two recurring prices (e.g. $8/month, $72/year). Set `STRIPE_PRICE_MONTHLY` and `STRIPE_PRICE_YEARLY`.
   - Set `STRIPE_SECRET_KEY` (`sk_test_…` first).
   - Add a webhook to `https://<deployment>/api/stripe/webhook` for `checkout.session.completed` and
     `customer.subscription.created|updated|deleted`. Set `STRIPE_WEBHOOK_SECRET`.
   - Enable the customer portal (Settings → Billing → Customer portal).
5. Set `PUBLIC_URL` to the deployment URL, and point the app at it with the `SOTTO_CLOUD_URL` build setting in `project.yml`.

Local: `npm install && npm test && npx tsc --noEmit`. Keep the app's display prices (`Pricing` in
`Sotto/Features/Settings/PaywallView.swift`) in sync with Stripe.
