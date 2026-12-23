import type { D1Database } from "./d1.ts";
import type { Config, Plan } from "./env.ts";
import { ApiError } from "./errors.ts";
import {
  isApiKeyShaped,
  keyedHash,
  newApiKey,
  newId,
  newLicenceKey,
  normaliseLicenceKey,
  sha256,
} from "./keys.ts";
import { dayWindow } from "./metering.ts";

/**
 * Accounts have no email or password. A device mints a free trial account with its device id;
 * buying Pro upgrades that account; a licence key lets more devices join it.
 */

export interface AccountRow {
  id: string;
  created_at: number;
  stripe_customer_id: string | null;
  stripe_subscription_id: string | null;
  subscription_status: string | null;
  current_period_end: number | null;
}

export interface Caller {
  account: AccountRow;
  apiKeyId: string;
  plan: Plan;
}

/** Stripe statuses that keep Pro on. `past_due` is the grace period while Stripe retries the card. */
export const PRO_STATUSES: ReadonlySet<string> = new Set(["active", "trialing", "past_due"]);

export function planOf(account: Pick<AccountRow, "subscription_status">): Plan {
  return account.subscription_status !== null && PRO_STATUSES.has(account.subscription_status)
    ? "pro"
    : "free";
}

const unauthorised = (message: string) =>
  new ApiError(401, "authentication_error", "invalid_api_key", message);

export async function authenticate(
  db: D1Database,
  authorization: string | undefined,
  now: Date,
): Promise<Caller> {
  const match = /^Bearer\s+(\S+)$/i.exec(authorization?.trim() ?? "");
  if (!match?.[1]) {
    throw unauthorised("Missing API key. Send it as `Authorization: Bearer sk-sotto-…`.");
  }
  const key = match[1];
  if (!isApiKeyShaped(key)) {
    throw unauthorised("That isn't a Sotto Cloud API key. Keys start with sk-sotto-.");
  }
  const row = await db
    .prepare(
      `SELECT k.id AS api_key_id, k.last_used_at, a.id, a.created_at, a.stripe_customer_id, a.stripe_subscription_id,
              a.subscription_status, a.current_period_end
       FROM api_keys k JOIN accounts a ON a.id = k.account_id WHERE k.key_hash = ?1`,
    )
    .bind(await sha256(key))
    .first<AccountRow & { api_key_id: string; last_used_at: number }>();
  if (!row) {
    throw unauthorised(
      "This API key isn't valid any more. Sign in to Sotto Cloud again from Sotto's settings.",
    );
  }
  const nowSec = Math.floor(now.getTime() / 1000);
  // Hourly resolution is enough for "last used" and saves a write on most requests.
  if (nowSec - row.last_used_at > 3600) {
    await db
      .prepare("UPDATE api_keys SET last_used_at = ?1 WHERE id = ?2")
      .bind(nowSec, row.api_key_id)
      .run();
  }
  const { api_key_id, last_used_at: _lastUsed, ...account } = row;
  return { account, apiKeyId: api_key_id, plan: planOf(account) };
}

export function parseDeviceId(value: unknown): string {
  if (typeof value !== "string" || !/^[A-Za-z0-9_-]{16,128}$/.test(value)) {
    throw new ApiError(
      400,
      "invalid_request_error",
      "invalid_device_id",
      "deviceId must be 16–128 letters, digits, dashes or underscores (a UUID works).",
      { param: "deviceId" },
    );
  }
  return value;
}

/**
 * Inserts the key row produced by `select` (columns: id, key_hash, account_id, device_hash, created_at,
 * last_used_at), or replaces the key of that (account, device). Re-minting on a device revokes its old key.
 */
function upsertKeySql(select: string): string {
  return `INSERT INTO api_keys (id, key_hash, account_id, device_hash, created_at, last_used_at) ${select}
          ON CONFLICT (account_id, device_hash)
          DO UPDATE SET key_hash = excluded.key_hash, created_at = excluded.created_at, last_used_at = excluded.last_used_at`;
}

/**
 * One trial account per device id. Asking again from the same device returns a fresh key on the same
 * account (so reinstalling never resets the quota). New trial accounts are capped per IP per day,
 * so cycling device ids doesn't buy unlimited free quota.
 */
export async function mintTrial(
  db: D1Database,
  config: Config,
  hashSecret: string,
  deviceId: string,
  ip: string,
  now: Date,
): Promise<{ apiKey: string; accountId: string }> {
  const deviceHash = await keyedHash(hashSecret, `device:${deviceId}`);
  const existing = await db
    .prepare("SELECT id FROM accounts WHERE trial_device_hash = ?1")
    .bind(deviceHash)
    .first<{ id: string }>();

  if (!existing) {
    const day = dayWindow(now);
    const limited = new ApiError(
      429,
      "rate_limit_error",
      "trial_limit",
      "Too many new trials from this network today. Try again tomorrow, or add your own provider key or a local model in Sotto.",
      { resetsAt: day.resetsAt },
    );
    if (config.trialsPerIpPerDay === 0) throw limited;
    const ipHash = await keyedHash(hashSecret, `ip:${ip}`);
    const row = await db
      .prepare(
        `INSERT INTO trial_mints (ip_hash, day, count, expires_at) VALUES (?1, ?2, 1, ?3)
         ON CONFLICT (ip_hash, day) DO UPDATE SET count = count + 1 WHERE count < ?4
         RETURNING count`,
      )
      .bind(ipHash, day.period, Math.floor(day.resetsAt.getTime() / 1000) + 86_400, config.trialsPerIpPerDay)
      .first<{ count: number }>();
    if (!row) throw limited;
  }

  const apiKey = newApiKey();
  const nowSec = Math.floor(now.getTime() / 1000);
  // Insert-or-keep the account, then attach the key to whichever account owns this device. Both in one
  // transaction, so two simultaneous first requests from one device still end up with one account.
  const [, , account] = await db.batch([
    db
      .prepare(
        "INSERT INTO accounts (id, created_at, trial_device_hash) VALUES (?1, ?2, ?3) ON CONFLICT (trial_device_hash) DO NOTHING",
      )
      .bind(newId(), nowSec, deviceHash),
    db
      .prepare(upsertKeySql("SELECT ?1, ?2, id, ?3, ?4, ?4 FROM accounts WHERE trial_device_hash = ?3"))
      .bind(newId(), await sha256(apiKey), deviceHash, nowSec),
    db.prepare("SELECT id FROM accounts WHERE trial_device_hash = ?1").bind(deviceHash),
  ]);
  const accountId = (account?.results[0] as { id?: string } | undefined)?.id;
  if (!accountId) throw new Error("trial account missing after insert");
  return { apiKey, accountId };
}

/** Joins a device to the Pro account a licence key belongs to, up to the device limit. */
export async function activateLicence(
  db: D1Database,
  config: Config,
  hashSecret: string,
  licenceInput: unknown,
  deviceId: string,
  now: Date,
): Promise<{ apiKey: string; account: AccountRow }> {
  const licence = typeof licenceInput === "string" ? normaliseLicenceKey(licenceInput) : null;
  if (!licence) {
    throw new ApiError(
      400,
      "invalid_request_error",
      "invalid_licence_key",
      "That doesn't look like a licence key. It reads SOTTO- followed by five groups of five letters and digits.",
      { param: "licenceKey" },
    );
  }
  const account = await db
    .prepare(
      `SELECT id, created_at, stripe_customer_id, stripe_subscription_id, subscription_status, current_period_end
       FROM accounts WHERE licence_hash = ?1`,
    )
    .bind(await sha256(licence))
    .first<AccountRow>();
  if (!account) {
    throw new ApiError(
      404,
      "not_found_error",
      "licence_not_found",
      "That licence key isn't valid. Get the current one from Settings → Account on the Mac where you bought Pro.",
    );
  }
  if (planOf(account) !== "pro") {
    throw new ApiError(
      403,
      "permission_error",
      "subscription_inactive",
      "The Pro subscription for this licence isn't active. Renew it from Manage billing in Sotto.",
    );
  }

  const apiKey = newApiKey();
  const deviceHash = await keyedHash(hashSecret, `device:${deviceId}`);
  // A device already on this account gets a fresh key; a new one joins only below the limit. One statement,
  // so concurrent activations can't overshoot.
  const result = await db
    .prepare(
      upsertKeySql(
        `SELECT ?1, ?2, ?3, ?4, ?5, ?5
         WHERE EXISTS (SELECT 1 FROM api_keys WHERE account_id = ?3 AND device_hash = ?4)
            OR (SELECT COUNT(*) FROM api_keys WHERE account_id = ?3) < ?6`,
      ),
    )
    .bind(
      newId(),
      await sha256(apiKey),
      account.id,
      deviceHash,
      Math.floor(now.getTime() / 1000),
      config.maxDevicesPerLicense,
    )
    .run();
  if (result.meta.changes === 0) {
    throw new ApiError(
      409,
      "invalid_request_error",
      "device_limit",
      `This licence is already active on ${config.maxDevicesPerLicense} devices. Remove one in Settings → Account on another device, then try again.`,
    );
  }
  return { apiKey, account };
}

/** Issues a new licence key for a Pro account. The previous one stops working; activated devices stay. */
export async function issueLicence(db: D1Database, caller: Caller): Promise<string> {
  if (caller.plan !== "pro") {
    throw new ApiError(
      403,
      "permission_error",
      "pro_required",
      "Licence keys come with Pro. Upgrade in Sotto first.",
    );
  }
  const licence = newLicenceKey();
  await db
    .prepare("UPDATE accounts SET licence_hash = ?1 WHERE id = ?2")
    .bind(await sha256(licence), caller.account.id)
    .run();
  return licence;
}

export interface Device {
  id: string;
  createdAt: string;
  lastUsedAt: string;
  current: boolean;
}

export async function listDevices(db: D1Database, caller: Caller): Promise<Device[]> {
  const { results } = await db
    .prepare("SELECT id, created_at, last_used_at FROM api_keys WHERE account_id = ?1 ORDER BY created_at")
    .bind(caller.account.id)
    .all<{ id: string; created_at: number; last_used_at: number }>();
  return results.map((r) => ({
    id: r.id,
    createdAt: new Date(r.created_at * 1000).toISOString(),
    lastUsedAt: new Date(r.last_used_at * 1000).toISOString(),
    current: r.id === caller.apiKeyId,
  }));
}

export async function removeDevice(db: D1Database, caller: Caller, deviceId: string): Promise<void> {
  const result = await db
    .prepare("DELETE FROM api_keys WHERE id = ?1 AND account_id = ?2")
    .bind(deviceId, caller.account.id)
    .run();
  if (result.meta.changes === 0) {
    throw new ApiError(404, "not_found_error", "device_not_found", "No device with that id on this account.");
  }
}
