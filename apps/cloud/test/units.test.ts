import { describe, expect, test } from "bun:test";
import { cleanup } from "../src/cleanup.ts";
import { parseConfig } from "../src/env.ts";
import { isApiKeyShaped, newApiKey, newLicenceKey, normaliseLicenceKey } from "../src/keys.ts";
import { consume, dayWindow, refund, weekWindow } from "../src/metering.ts";
import { fakeD1, testEnv } from "./harness.ts";

describe("keys", () => {
  test("API keys and licence keys have their documented shapes", () => {
    expect(isApiKeyShaped(newApiKey())).toBe(true);
    expect(isApiKeyShaped("sk-sotto-short")).toBe(false);
    const licence = newLicenceKey();
    expect(licence).toMatch(/^SOTTO(-[A-HJ-NP-Z2-9]{5}){5}$/);
    expect(new Set(Array.from({ length: 50 }, newLicenceKey)).size).toBe(50);
  });

  test("licence keys normalise from how people paste them", () => {
    const key = "SOTTO-ABCDE-FGHJK-LMNPQ-RSTUV-WXYZ2";
    expect(normaliseLicenceKey(key)).toBe(key);
    expect(normaliseLicenceKey(" sotto abcde fghjk lmnpq rstuv wxyz2 ")).toBe(key);
    expect(normaliseLicenceKey("ABCDEFGHJKLMNPQRSTUVWXYZ2")).toBe(key);
    expect(normaliseLicenceKey("SOTTO-ABCDE-FGHJK-LMNPQ-RSTUV-WXYZ0")).toBeNull(); // 0 isn't in the alphabet
    expect(normaliseLicenceKey("SOTTO-ABCDE")).toBeNull();
  });
});

describe("windows", () => {
  test("ISO weeks reset Monday 00:00 UTC, including across a 53-week year", () => {
    expect(weekWindow(new Date("2026-12-15T12:00:00Z"))).toEqual({
      period: "2026-W51",
      resetsAt: new Date("2026-12-21T00:00:00Z"),
    });
    expect(weekWindow(new Date("2026-12-21T00:00:00Z")).period).toBe("2026-W52");
    expect(weekWindow(new Date("2027-01-01T08:00:00Z")).period).toBe("2026-W53");
    expect(weekWindow(new Date("2027-01-04T00:00:00Z")).period).toBe("2027-W01");
    expect(weekWindow(new Date("2026-12-20T23:59:59Z")).resetsAt).toEqual(new Date("2026-12-21T00:00:00Z"));
  });

  test("days reset at midnight UTC", () => {
    expect(dayWindow(new Date("2026-12-15T23:59:59Z"))).toEqual({
      period: "2026-12-15",
      resetsAt: new Date("2026-12-16T00:00:00Z"),
    });
  });
});

describe("consume", () => {
  test("takes exactly `limit` units, and refunds give them back", async () => {
    const db = fakeD1();
    const window = weekWindow(new Date("2026-12-15T12:00:00Z"));
    const results = [];
    for (let i = 0; i < 5; i++) results.push(await consume(db, "a", "chat:week", window, 3));
    expect(results).toEqual([true, true, true, false, false]);
    await refund(db, "a", [{ bucket: "chat:week", period: window.period }]);
    expect(await consume(db, "a", "chat:week", window, 3)).toBe(true);
    expect(await consume(db, "a", "chat:week", window, 3)).toBe(false);
    expect(await consume(db, "b", "chat:week", window, 3)).toBe(true);
    expect(await consume(db, "a", "chat:week", window, 0)).toBe(false);
  });
});

describe("cleanup", () => {
  test("drops expired counters and old webhook ids, keeps current ones", async () => {
    const db = fakeD1();
    const now = new Date("2026-12-15T12:00:00Z");
    const nowSec = now.getTime() / 1000;
    db.sqlite.exec(`
      INSERT INTO usage VALUES ('a', 'chat:week', '2026-W40', 3, ${nowSec - 1}), ('a', 'chat:week', '2026-W51', 3, ${nowSec + 100});
      INSERT INTO trial_mints VALUES ('ip', '2026-12-01', 1, ${nowSec - 1});
      INSERT INTO stripe_events VALUES ('evt_old', 'x', ${nowSec - 31 * 86400}), ('evt_new', 'x', ${nowSec - 86400});
    `);
    await cleanup(db, now);
    expect(db.sqlite.prepare("SELECT period FROM usage").all()).toEqual([{ period: "2026-W51" }]);
    expect(db.sqlite.prepare("SELECT * FROM trial_mints").all()).toEqual([]);
    expect(db.sqlite.prepare("SELECT id FROM stripe_events").all()).toEqual([{ id: "evt_new" }]);
  });
});

describe("config", () => {
  test("the shipped wrangler.toml vars parse", async () => {
    const toml = Bun.TOML.parse(await Bun.file(new URL("../wrangler.toml", import.meta.url)).text()) as {
      vars: Record<string, string>;
    };
    const { PUBLIC_URL: _unset, ...env } = testEnv(fakeD1(), "http://x");
    const config = parseConfig({ ...env, ...toml.vars });
    expect(config.chatModels.length).toBeGreaterThan(0);
    expect(config.chatModels.some((m) => m.plans.includes("free"))).toBe(true);
    expect(config.publicUrl).toBeNull();
  });

  test("misconfiguration names the variable", () => {
    const env = testEnv(fakeD1(), "http://x");
    expect(() => parseConfig({ ...env, FREE_COMPILES_PER_WEEK: "lots" })).toThrow("FREE_COMPILES_PER_WEEK");
    expect(() => parseConfig({ ...env, CHAT_MODELS: "[]" })).toThrow("CHAT_MODELS");
    expect(() => parseConfig({ ...env, CHAT_MODELS: '[{"id":"x"}]' })).toThrow("CHAT_MODELS[0]");
    expect(() => parseConfig({ ...env, GROQ_BASE_URL: "groq" })).toThrow("GROQ_BASE_URL");
  });
});
