# Sotto Cloud

Hosted inference for people who don't have a model of their own. To Sotto it's just another
OpenAI-compatible provider: base URL `https://<cloud>/v1`, `Authorization: Bearer sk-sotto-…`.

Cloudflare Workers + D1, written with `hono`. Chat goes to OpenRouter and speech to Groq, using server-side keys.
There are no user accounts in the email-and-password sense: a device mints a free trial key, buying Pro upgrades
that key's account, and a licence key adds more devices to it.

## API

OpenAI-compatible:

| Route                           |                                                                                                                                          |
| ------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------- |
| `GET /v1/models`                | Models Cloud offers (public). Extra fields: `type` (`chat`/`transcription`), `tier`, `context_window`, `plans`.                          |
| `POST /v1/chat/completions`     | Chat. `response_format` (`json_object`, `json_schema`) and `stream` pass through. `tools`, `n > 1` and `logprobs` are refused.           |
| `POST /v1/audio/transcriptions` | Multipart `file` (up to 25 MB), optional `model`, `prompt`, `language`, `response_format` (`json`/`text`/`verbose_json`), `temperature`. |

Sotto's own (JSON bodies, camelCase):

| Route                                                     | Auth             |                                                                                                                                   |
| --------------------------------------------------------- | ---------------- | --------------------------------------------------------------------------------------------------------------------------------- |
| `POST /v1/license/trial` `{deviceId}`                     | none             | Free key for this device → `{apiKey, account}`. Same device again: a fresh key on the same account (old key revoked, quota kept). |
| `POST /v1/license/activate` `{licenceKey, deviceId}`      | none             | Joins a Pro account from another device → `{apiKey, account}`. Up to `MAX_DEVICES_PER_LICENSE` devices.                           |
| `POST /v1/license/issue`                                  | Pro              | New licence key to type on another device → `{licenceKey}`. Replaces the previous one; activated devices stay.                    |
| `GET /v1/account`                                         | key              | `{plan, usage: {compiles, transcriptions, resetsAt, fairUsePerDay?}, subscription, devices, deviceLimit}`.                        |
| `DELETE /v1/account/devices/:id`                          | key              | Removes a device and revokes its key.                                                                                             |
| `POST /v1/billing/checkout` `{interval: "month"\|"year"}` | key              | Stripe Checkout URL → `{url}`.                                                                                                    |
| `POST /v1/billing/portal`                                 | key              | Stripe customer portal URL → `{url}`.                                                                                             |
| `POST /v1/stripe/webhook`                                 | Stripe signature | Applies subscription changes.                                                                                                     |

`deviceId` is any stable random id of 16–128 characters from `[A-Za-z0-9_-]` (a UUID works); keep it in the
Keychain so a reinstall keeps the same trial.

### Errors

Always OpenAI's shape, `{"error": {"message", "type", "code", "param", "resets_at"?}}`, with the status carrying the meaning:

| Status      | `code`                                                                                                       | When                                                                                                                        |
| ----------- | ------------------------------------------------------------------------------------------------------------ | --------------------------------------------------------------------------------------------------------------------------- |
| 400         | `invalid_request`, `unsupported_parameter`, `upstream_rejected`, …                                           | Bad body. `upstream_rejected` means the provider refused it (e.g. an invalid schema) and includes its reason.               |
| 401         | `invalid_api_key`                                                                                            | Missing, malformed or revoked key.                                                                                          |
| 402         | `quota_exceeded`                                                                                             | Free weekly quota used up. `resets_at` and `Retry-After` say when it comes back.                                            |
| 403         | `model_requires_pro`, `pro_required`, `subscription_inactive`                                                | Not on your plan.                                                                                                           |
| 404         | `model_not_found`, `licence_not_found`, …                                                                    |                                                                                                                             |
| 409         | `device_limit`, `already_pro`                                                                                |                                                                                                                             |
| 413         | `request_too_large`                                                                                          | Body over 1 MB, audio over 25 MB.                                                                                           |
| 429         | `rate_limited`, `fair_use_limit`, `trial_limit`                                                              | Per-minute limit, Pro daily cap, or too many new trials from one network. `Retry-After`, plus `resets_at` for daily limits. |
| 502/503/504 | `upstream_error`, `upstream_busy`, `upstream_unavailable`, `upstream_timeout`, `not_configured`, `billing_*` | Our side or the provider's. Retry later; `upstream_busy` carries `Retry-After`.                                             |

Requests that fail with 4xx before reaching the provider, or with any upstream failure, don't count against quota.

## Plans and limits

All set in `wrangler.toml` `[vars]`, so they change without a code change. Requests are counted, not tokens.

|                                   | Free                                 | Pro                                                                 |
| --------------------------------- | ------------------------------------ | ------------------------------------------------------------------- |
| Compiles (`/v1/chat/completions`) | `FREE_COMPILES_PER_WEEK` (100)       | unlimited, fair use `PRO_REQUESTS_PER_DAY` (2000/day, all requests) |
| Transcriptions                    | `FREE_TRANSCRIPTIONS_PER_WEEK` (300) | as above                                                            |
| Models                            | those with `"free"` in `plans`       | all                                                                 |
| Rate                              | `REQUESTS_PER_MINUTE` (30)           | same                                                                |
| Devices                           | 1 (its own)                          | `MAX_DEVICES_PER_LICENSE` (3)                                       |

Weeks reset Monday 00:00 UTC; days at 00:00 UTC. New trials are capped at `TRIALS_PER_IP_PER_DAY` (5) per network.
Pro means a Stripe subscription in `active`, `trialing` or `past_due` (Stripe's retry window).

Models live in `CHAT_MODELS`: `id` is what clients send, `upstream` the OpenRouter slug. Swap an upstream model
without touching clients. `model: "auto"` means the first model in the list the caller's plan can use.

## Data we keep

Nothing a person says, types or records. Prompts, completions and audio pass through memory to the provider
and back; they are never logged or stored. Logs carry only method, route, status, duration and upstream status codes
(the `Log` type only accepts primitive fields). OpenRouter is asked to route only to providers that don't collect
data (`provider.data_collection: "deny"`).

D1 holds:

| Table           | What                                                                                                                                     | Kept                                                        |
| --------------- | ---------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------- |
| `accounts`      | Random id, created time, HMAC of the trial device id, Stripe customer/subscription id and status, period end, SHA-256 of the licence key | No expiry; a few ids per account. Delete by hand on request |
| `api_keys`      | SHA-256 of each key, its account, HMAC of the device id, created/last-used time (hourly)                                                 | Until removed or rotated                                    |
| `usage`         | Request counts per account per minute/day/week                                                                                           | A day past the window                                       |
| `trial_mints`   | New-trial counts per HMAC'd IP per day                                                                                                   | A day past the day                                          |
| `stripe_events` | Event id and type, for idempotency                                                                                                       | 30 days                                                     |

Keys are stored only as hashes; device ids and IPs only as HMACs with `HASH_SECRET`. A daily cron deletes
expired rows. Stripe holds the email and payment details, not us.

## Develop

```bash
bun test                          # from apps/cloud, or `bun run check` at the repo root
bunx wrangler d1 migrations apply sotto-cloud --local
printf 'HASH_SECRET=dev\nOPENROUTER_API_KEY=...\n' > .dev.vars   # gitignored
bunx wrangler dev                 # http://localhost:8787
bun run build                     # wrangler deploy --dry-run: bundles without deploying
```

Tests call `app.fetch` directly against a D1 fake on `bun:sqlite` (real migrations), a local fake upstream for
OpenRouter, Groq and Stripe, and Stripe signatures generated by the official SDK.

## Deploy

You need a Cloudflare account, an OpenRouter key, a Groq key and (for Pro) a Stripe account.

1. **Log in**: `bunx wrangler login` (or set `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID`).
2. **Deploy**: `bunx wrangler deploy`. The first deploy creates the `sotto-cloud` D1 database and writes its
   `database_id` into `wrangler.toml`; commit that change.
3. **Migrate**: `bunx wrangler d1 migrations apply sotto-cloud --remote`. Repeat after any new file in `migrations/`.
4. **Secrets** (from `apps/cloud`; each prompts for the value). Until they're set, requests answer 503 `not_configured`.

   ```bash
   bunx wrangler secret put OPENROUTER_API_KEY     # openrouter.ai/keys
   bunx wrangler secret put GROQ_API_KEY           # console.groq.com/keys
   openssl rand -hex 32 | bunx wrangler secret put HASH_SECRET   # never change it after launch
   ```
5. **Check**: `curl https://sotto-cloud.<your-subdomain>.workers.dev/v1/models`, then mint a trial key and send one
   chat request.
6. **Stripe** (when the price is decided):
   - Create a product "Sotto Pro" with a monthly and a yearly recurring price.
     `bunx wrangler secret put STRIPE_PRICE_MONTHLY` and `STRIPE_PRICE_YEARLY` with the `price_…` ids.
   - `bunx wrangler secret put STRIPE_SECRET_KEY` (`sk_test_…` first, `sk_live_…` at launch).
   - Developers → Webhooks → add endpoint `https://<cloud>/v1/stripe/webhook` with events
     `checkout.session.completed`, `customer.subscription.created`, `customer.subscription.updated`,
     `customer.subscription.deleted`. `bunx wrangler secret put STRIPE_WEBHOOK_SECRET` with its `whsec_…`.
   - Settings → Billing → Customer portal: turn it on (cancel, update card, switch monthly/yearly).
     Until the price secrets exist, checkout answers 503 `billing_not_configured`; everything else works.
7. **Custom domain** (optional): add a route or custom domain in the dashboard and set `PUBLIC_URL` in `[vars]`
   to it, so Stripe return links use it. Without it they use the origin the request came in on.

Limits and the model list are `[vars]`: edit `wrangler.toml` and deploy again.

## Device ids are credentials

A device id can mint a fresh key on its account through `/v1/license/trial`. Clients store it like a secret (0600 file or Keychain) and never log it.
