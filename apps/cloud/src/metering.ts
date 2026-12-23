import type { D1Database } from "./d1.ts";
import type { Config, Plan } from "./env.ts";
import { ApiError } from "./errors.ts";

/**
 * Metering counts requests, not tokens. Every check is a single conditional upsert, so two concurrent
 * requests can never both take the last unit of quota:
 *
 *   free: per-minute rate limit + weekly quota per kind (compiles, transcriptions); 402 when used up
 *   pro:  per-minute rate limit + daily fair-use cap; 429 when hit; weekly counts kept for display only
 *
 * Weeks reset Monday 00:00 UTC, days at 00:00 UTC.
 */

export type MeteredKind = "chat" | "transcribe";

interface Window {
  period: string;
  resetsAt: Date;
}

export interface Charge {
  bucket: string;
  period: string;
}

export function weekWindow(now: Date): Window {
  const day = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate()));
  const weekday = day.getUTCDay() || 7; // Monday = 1 … Sunday = 7
  const monday = new Date(day.getTime() - (weekday - 1) * 86_400_000);
  const resetsAt = new Date(monday.getTime() + 7 * 86_400_000);
  // ISO week number: the week containing this week's Thursday.
  const thursday = new Date(monday.getTime() + 3 * 86_400_000);
  const yearStart = Date.UTC(thursday.getUTCFullYear(), 0, 1);
  const week = Math.floor((thursday.getTime() - yearStart) / (7 * 86_400_000)) + 1;
  return { period: `${thursday.getUTCFullYear()}-W${String(week).padStart(2, "0")}`, resetsAt };
}

export function dayWindow(now: Date): Window {
  const start = Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate());
  return { period: new Date(start).toISOString().slice(0, 10), resetsAt: new Date(start + 86_400_000) };
}

export function minuteWindow(now: Date): Window {
  const minute = Math.floor(now.getTime() / 60_000);
  return { period: String(minute), resetsAt: new Date((minute + 1) * 60_000) };
}

/** Takes one unit if the count is below `limit`. Returns false when the limit is reached. */
export async function consume(
  db: D1Database,
  accountId: string,
  bucket: string,
  window: Window,
  limit: number,
): Promise<boolean> {
  if (limit <= 0) return false;
  // Rows outlive their window by a day so `GET /v1/account` can read a just-ended period if asked.
  const expiresAt = Math.floor(window.resetsAt.getTime() / 1000) + 86_400;
  const row = await db
    .prepare(
      `INSERT INTO usage (account_id, bucket, period, count, expires_at) VALUES (?1, ?2, ?3, 1, ?4)
       ON CONFLICT (account_id, bucket, period) DO UPDATE SET count = count + 1 WHERE count < ?5
       RETURNING count`,
    )
    .bind(accountId, bucket, window.period, expiresAt, limit)
    .first<{ count: number }>();
  return row !== null;
}

export async function refund(db: D1Database, accountId: string, charges: Charge[]): Promise<void> {
  if (charges.length === 0) return;
  await db.batch(
    charges.map((c) =>
      db
        .prepare(
          "UPDATE usage SET count = count - 1 WHERE account_id = ?1 AND bucket = ?2 AND period = ?3 AND count > 0",
        )
        .bind(accountId, c.bucket, c.period),
    ),
  );
}

const UNLIMITED = Number.MAX_SAFE_INTEGER;

/**
 * Charges one request of `kind` to the account or throws the error the client should see.
 * On a later upstream failure, pass the returned charges to `refund`: people don't pay for our outages.
 */
export async function charge(
  db: D1Database,
  config: Config,
  accountId: string,
  plan: Plan,
  kind: MeteredKind,
  now: Date,
): Promise<Charge[]> {
  const taken: Charge[] = [];
  const take = async (bucket: string, window: Window, limit: number) => {
    const ok = await consume(db, accountId, bucket, window, limit);
    if (ok) taken.push({ bucket, period: window.period });
    else await refund(db, accountId, taken);
    return ok;
  };

  const minute = minuteWindow(now);
  if (!(await take("all:minute", minute, config.requestsPerMinute))) {
    throw new ApiError(
      429,
      "rate_limit_error",
      "rate_limited",
      "Too many requests this minute. Try again shortly.",
      {
        resetsAt: minute.resetsAt,
      },
    );
  }

  if (plan === "pro") {
    const day = dayWindow(now);
    if (!(await take("all:day", day, config.proRequestsPerDay))) {
      throw new ApiError(
        429,
        "rate_limit_error",
        "fair_use_limit",
        `You've reached the fair-use limit of ${config.proRequestsPerDay} requests today. It resets at midnight UTC.`,
        { resetsAt: day.resetsAt },
      );
    }
  }

  const week = weekWindow(now);
  const weeklyLimit =
    plan === "pro"
      ? UNLIMITED
      : kind === "chat"
        ? config.freeCompilesPerWeek
        : config.freeTranscriptionsPerWeek;
  if (!(await take(`${kind}:week`, week, weeklyLimit))) {
    const what = kind === "chat" ? "compiles" : "transcriptions";
    throw new ApiError(
      402,
      "insufficient_quota",
      "quota_exceeded",
      `You've used this week's ${weeklyLimit} free ${what}. They reset on Monday, or upgrade to Pro for unlimited use.`,
      { resetsAt: week.resetsAt },
    );
  }
  return taken;
}

export async function weeklyUsage(
  db: D1Database,
  accountId: string,
  now: Date,
): Promise<{ chat: number; transcribe: number; resetsAt: Date }> {
  const week = weekWindow(now);
  const { results } = await db
    .prepare(
      "SELECT bucket, count FROM usage WHERE account_id = ?1 AND period = ?2 AND bucket IN ('chat:week', 'transcribe:week')",
    )
    .bind(accountId, week.period)
    .all<{ bucket: string; count: number }>();
  const get = (bucket: string) => results.find((r) => r.bucket === bucket)?.count ?? 0;
  return { chat: get("chat:week"), transcribe: get("transcribe:week"), resetsAt: week.resetsAt };
}
