-- Sotto Cloud schema. No prompt or audio content is ever stored; see README "Data we keep".

-- One per trial device or Pro purchase. Plan is derived from subscription_status.
CREATE TABLE accounts (
  id TEXT PRIMARY KEY,
  created_at INTEGER NOT NULL,
  -- HMAC of the device id that minted this trial account; one trial account per device.
  trial_device_hash TEXT UNIQUE,
  stripe_customer_id TEXT UNIQUE,
  stripe_subscription_id TEXT,
  -- Stripe subscription status (active, trialing, past_due, canceled, ...). NULL: never subscribed.
  subscription_status TEXT,
  current_period_end INTEGER,
  -- `created` of the newest Stripe event applied, so out-of-order deliveries never roll state back.
  stripe_event_at INTEGER,
  -- SHA-256 of the current licence key (Pro activation code). NULL until one is issued.
  licence_hash TEXT UNIQUE
);

-- The bearer keys. One per (account, device).
CREATE TABLE api_keys (
  id TEXT PRIMARY KEY,
  key_hash TEXT NOT NULL UNIQUE,
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  device_hash TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  last_used_at INTEGER NOT NULL,
  UNIQUE (account_id, device_hash)
);

-- Request counters. One row per (account, bucket, period); deleted after expires_at.
CREATE TABLE usage (
  account_id TEXT NOT NULL,
  bucket TEXT NOT NULL,
  period TEXT NOT NULL,
  count INTEGER NOT NULL,
  expires_at INTEGER NOT NULL,
  PRIMARY KEY (account_id, bucket, period)
) WITHOUT ROWID;

-- Trial mints per (HMAC of) IP per UTC day, for abuse resistance.
CREATE TABLE trial_mints (
  ip_hash TEXT NOT NULL,
  day TEXT NOT NULL,
  count INTEGER NOT NULL,
  expires_at INTEGER NOT NULL,
  PRIMARY KEY (ip_hash, day)
) WITHOUT ROWID;

-- Stripe webhook events already applied (idempotency). Kept 30 days; Stripe retries for 3.
CREATE TABLE stripe_events (
  id TEXT PRIMARY KEY,
  type TEXT NOT NULL,
  received_at INTEGER NOT NULL
);

CREATE INDEX usage_expires ON usage (expires_at);
CREATE INDEX trial_mints_expires ON trial_mints (expires_at);
CREATE INDEX stripe_events_received ON stripe_events (received_at);
