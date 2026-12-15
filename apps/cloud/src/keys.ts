/**
 * Credentials. Two kinds, never stored in plain text:
 * - API keys (`sk-sotto-…`): the bearer a device sends on every request. One per device per account.
 * - Licence keys (`SOTTO-XXXX-XXXX-XXXX-XXXX-XXXX`): a Pro activation code a person types on another Mac.
 * Both carry 100+ bits of randomness, so a plain SHA-256 is enough to store them; guessing is not a threat.
 * Device ids and IP addresses are low-entropy, so they are keyed with HASH_SECRET before storage.
 */

const LICENCE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"; // no 0/O, 1/I
const API_KEY_PREFIX = "sk-sotto-";

export function newApiKey(): string {
  return API_KEY_PREFIX + hex(crypto.getRandomValues(new Uint8Array(24)));
}

export function isApiKeyShaped(value: string): boolean {
  return /^sk-sotto-[0-9a-f]{48}$/.test(value);
}

/** 25 characters from a 32-letter alphabet: 125 bits. */
export function newLicenceKey(): string {
  const bytes = crypto.getRandomValues(new Uint8Array(25));
  const chars = Array.from(bytes, (b) => LICENCE_ALPHABET[b & 31]);
  const groups = [0, 5, 10, 15, 20].map((i) => chars.slice(i, i + 5).join(""));
  return `SOTTO-${groups.join("-")}`;
}

/** Accepts what people paste: any case, spaces or missing dashes. Returns the canonical form or null. */
export function normaliseLicenceKey(input: string): string | null {
  const compact = input.toUpperCase().replace(/[\s-]/g, "");
  const body = compact.startsWith("SOTTO") ? compact.slice(5) : compact;
  if (body.length !== 25 || ![...body].every((c) => LICENCE_ALPHABET.includes(c))) return null;
  return `SOTTO-${[0, 5, 10, 15, 20].map((i) => body.slice(i, i + 5)).join("-")}`;
}

/** Short random id for rows that are referenced in URLs (accounts, devices). */
export function newId(): string {
  return hex(crypto.getRandomValues(new Uint8Array(12)));
}

export async function sha256(value: string): Promise<string> {
  return hex(new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value))));
}

export async function keyedHash(secret: string, value: string): Promise<string> {
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  return hex(new Uint8Array(await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(value))));
}

export function hex(bytes: Uint8Array): string {
  return Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("");
}
