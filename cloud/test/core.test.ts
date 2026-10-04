import { test } from "node:test";
import assert from "node:assert/strict";
import {
  assertWordsLeft, bindDevice, FREE_WORDS_PER_WEEK, HttpError, identify, MAX_DEVICES_PER_LICENSE,
  newLicenseKey, recordWords, setStore, usage, weekWindow, wordCount, type KV, type License,
} from "../lib/core.ts";

class MemKV implements KV {
  m = new Map<string, unknown>();
  async get<T>(k: string) { return (this.m.has(k) ? structuredClone(this.m.get(k)) : null) as T | null; }
  async set(k: string, v: unknown) { this.m.set(k, structuredClone(v)); return "OK"; }
  async incrby(k: string, by: number) { const n = Number(this.m.get(k) ?? 0) + by; this.m.set(k, n); return n; }
  async expire() { return 1; }
}

const dev = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const req = (device: string, license?: string) =>
  new Request("https://x/api", { headers: { "x-sotto-device": device, ...(license ? { authorization: `Bearer ${license}` } : {}) } });

test("week window resets next Monday UTC", () => {
  const w = weekWindow(new Date("2026-10-07T15:00:00Z")); // Wednesday
  assert.equal(w.resetsAt.toISOString(), "2026-10-12T00:00:00.000Z");
  assert.match(w.key, /^2026-W\d\d$/);
});

test("word count handles punctuation and apostrophes", () => {
  assert.equal(wordCount("Hey, I'm running 5 minutes late!"), 6);
  assert.equal(wordCount(""), 0);
});

test("license keys are well-formed and unique", () => {
  const a = newLicenseKey(), b = newLicenseKey();
  assert.match(a, /^SOTTO(-[A-Z2-9]{4}){4}$/);
  assert.notEqual(a, b);
});

test("invalid device id is rejected", async () => {
  setStore(new MemKV());
  await assert.rejects(identify(req("nope")), (e: HttpError) => e.status === 401);
});

test("free plan meters words and returns 402 when exhausted", async () => {
  const db = new MemKV(); setStore(db);
  const caller = await identify(req(dev(1)), db);
  assert.equal(caller.plan, "free");
  await recordWords(caller, FREE_WORDS_PER_WEEK - 1, db);
  await assertWordsLeft(caller, db);
  await recordWords(caller, 5, db);
  await assert.rejects(assertWordsLeft(caller, db), (e: HttpError) => e.status === 402 && e.extra.upgrade === true);
  const u = await usage(caller, db);
  assert.equal(u.wordsUsed, FREE_WORDS_PER_WEEK + 4);
});

test("pro license binds up to the device limit", async () => {
  const db = new MemKV(); setStore(db);
  const lic: License = { key: newLicenseKey(), customerId: "cus_1", status: "active", devices: [] };
  await db.set(`lic:${lic.key}`, lic);
  for (let i = 0; i < MAX_DEVICES_PER_LICENSE; i++) {
    const c = await identify(req(dev(10 + i), lic.key), db);
    assert.equal(c.plan, "pro");
  }
  const extra = await identify(req(dev(99), lic.key), db);
  assert.equal(extra.plan, "free");
  const stored = (await db.get<License>(`lic:${lic.key}`))!;
  await assert.rejects(bindDevice(stored, dev(99), db), (e: HttpError) => e.status === 409);
});

test("bound device stays pro without sending the key; canceled drops to free", async () => {
  const db = new MemKV(); setStore(db);
  const lic: License = { key: newLicenseKey(), customerId: "cus_2", status: "active", devices: [] };
  await bindDevice(lic, dev(5), db);
  assert.equal((await identify(req(dev(5)), db)).plan, "pro");
  await db.set(`lic:${lic.key}`, { ...lic, status: "canceled" });
  assert.equal((await identify(req(dev(5)), db)).plan, "free");
});

test("pro usage is unlimited (no 402)", async () => {
  const db = new MemKV(); setStore(db);
  const lic: License = { key: newLicenseKey(), customerId: "cus_3", status: "trialing", devices: [] };
  await bindDevice(lic, dev(7), db);
  const c = await identify(req(dev(7)), db);
  await recordWords(c, 50_000, db);
  await assertWordsLeft(c, db);
  assert.equal((await usage(c, db)).wordsLimit, null);
});
