import type { D1Database } from "./d1.ts";

/** Stripe retries a webhook for up to three days; a month of event ids is plenty for idempotency. */
const STRIPE_EVENT_RETENTION_SECONDS = 30 * 86_400;

/** Deletes counters and records past their retention. Runs daily from the cron trigger. */
export async function cleanup(db: D1Database, now: Date): Promise<void> {
  const nowSec = Math.floor(now.getTime() / 1000);
  await db.batch([
    db.prepare("DELETE FROM usage WHERE expires_at < ?1").bind(nowSec),
    db.prepare("DELETE FROM trial_mints WHERE expires_at < ?1").bind(nowSec),
    db
      .prepare("DELETE FROM stripe_events WHERE received_at < ?1")
      .bind(nowSec - STRIPE_EVENT_RETENTION_SECONDS),
  ]);
}
