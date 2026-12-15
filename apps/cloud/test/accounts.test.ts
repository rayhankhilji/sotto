import { afterEach, describe, expect, test } from "bun:test";
import { errorOf, type Harness, harness, json, newDeviceId } from "./harness.ts";

let h: Harness;
afterEach(() => h.upstream.stop());

describe("POST /v1/license/trial", () => {
  test("mints a free key and account for a device", async () => {
    h = harness();
    const { apiKey, account } = await h.trial();
    expect(apiKey).toMatch(/^sk-sotto-[0-9a-f]{48}$/);
    expect(account.plan).toBe("free");
    expect(account.usage.compiles).toEqual({ used: 0, limit: 3 });
    expect(account.usage.transcriptions).toEqual({ used: 0, limit: 2 });
    expect(account.usage.resetsAt).toBe("2026-12-21T00:00:00.000Z");
    expect(account.subscription).toBeNull();
    expect(account.devices).toHaveLength(1);
    expect(account.devices[0]?.current).toBe(true);
  });

  test("asking again from the same device rotates the key but keeps the account and its usage", async () => {
    h = harness();
    h.upstream.on("/openrouter/chat/completions", () => json({ choices: [] }));
    const deviceId = newDeviceId();
    const first = await h.trial(deviceId);
    await h.call("POST", "/v1/chat/completions", {
      key: first.apiKey,
      json: { model: "sotto-fast", messages: [{ role: "user", content: "hi" }] },
    });
    const second = await h.trial(deviceId);
    expect(second.apiKey).not.toBe(first.apiKey);
    expect(second.account.usage.compiles.used).toBe(1);
    expect(second.account.devices).toHaveLength(1);
    expect((await h.call("GET", "/v1/account", { key: first.apiKey })).status).toBe(401);
    // Re-minting for a known device doesn't count against the network's trial allowance.
    for (let i = 0; i < 5; i++) await h.trial(deviceId);
  });

  test("caps new trials per network per day", async () => {
    h = harness(); // TRIALS_PER_IP_PER_DAY = 3
    for (let i = 0; i < 3; i++) await h.trial(newDeviceId(), "198.51.100.1");
    const res = await h.call("POST", "/v1/license/trial", {
      json: { deviceId: newDeviceId() },
      headers: { "cf-connecting-ip": "198.51.100.1" },
    });
    expect(res.status).toBe(429);
    const error = await errorOf(res);
    expect(error.code).toBe("trial_limit");
    expect(error.resets_at).toBe("2026-12-16T00:00:00.000Z");
    // Other networks are unaffected; the next day the cap resets.
    await h.trial(newDeviceId(), "198.51.100.2");
    h.time.set("2026-12-16T00:00:01Z");
    await h.trial(newDeviceId(), "198.51.100.1");
  });

  test("stores no raw device ids or IPs", async () => {
    h = harness();
    const deviceId = newDeviceId();
    await h.trial(deviceId, "192.0.2.55");
    const dump = JSON.stringify([
      h.db.sqlite.prepare("SELECT * FROM accounts").all(),
      h.db.sqlite.prepare("SELECT * FROM api_keys").all(),
      h.db.sqlite.prepare("SELECT * FROM trial_mints").all(),
    ]);
    expect(dump).not.toContain(deviceId);
    expect(dump).not.toContain("192.0.2.55");
  });

  test("stops reading an oversized body at the limit instead of buffering it", async () => {
    h = harness();
    let sent = 0;
    const endless = new ReadableStream<Uint8Array>({
      pull(controller) {
        sent += 65_536;
        controller.enqueue(new Uint8Array(65_536).fill(32));
      },
    });
    const res = await h.call("POST", "/v1/license/trial", {
      body: endless,
      headers: { "content-type": "application/json" },
    });
    expect(res.status).toBe(413);
    expect(sent).toBeLessThan(2_000_000);
    const declared = await h.call("POST", "/v1/license/trial", {
      body: "{}",
      headers: { "content-type": "application/json", "content-length": "50000000" },
    });
    expect(declared.status).toBe(413);
  });

  test("rejects a missing or malformed device id", async () => {
    h = harness();
    for (const json of [{}, { deviceId: "short" }, { deviceId: "has spaces in it, sadly" }, "nope"]) {
      const res = await h.call("POST", "/v1/license/trial", { json });
      expect(res.status).toBe(400);
    }
  });
});

describe("licence keys", () => {
  async function proWithLicence() {
    const buyer = await h.trial();
    h.makePro(buyer.apiKey);
    const res = await h.call("POST", "/v1/license/issue", { key: buyer.apiKey });
    expect(res.status).toBe(200);
    const { licenceKey } = (await res.json()) as { licenceKey: string };
    return { buyer, licenceKey };
  }

  test("only Pro accounts get one", async () => {
    h = harness();
    const { apiKey } = await h.trial();
    const res = await h.call("POST", "/v1/license/issue", { key: apiKey });
    expect(res.status).toBe(403);
    expect((await errorOf(res)).code).toBe("pro_required");
  });

  test("activating on another device joins the Pro account", async () => {
    h = harness();
    const { licenceKey } = await proWithLicence();
    expect(licenceKey).toMatch(/^SOTTO(-[A-Z2-9]{5}){5}$/);

    // People paste keys lowercased, spaced or without dashes.
    const typed = licenceKey.toLowerCase().replaceAll("-", " ");
    const res = await h.call("POST", "/v1/license/activate", {
      json: { licenceKey: typed, deviceId: newDeviceId() },
    });
    expect(res.status).toBe(200);
    const { apiKey, account } = (await res.json()) as {
      apiKey: string;
      account: { plan: string; devices: unknown[] };
    };
    expect(account.plan).toBe("pro");
    expect(account.devices).toHaveLength(2);
    expect((await h.account(apiKey)).plan).toBe("pro");
  });

  test("enforces the device limit, but the same device can re-activate", async () => {
    h = harness(); // MAX_DEVICES_PER_LICENSE = 2 (the buyer's device counts)
    const { licenceKey } = await proWithLicence();
    const second = newDeviceId();
    expect(
      (await h.call("POST", "/v1/license/activate", { json: { licenceKey, deviceId: second } })).status,
    ).toBe(200);
    const third = await h.call("POST", "/v1/license/activate", {
      json: { licenceKey, deviceId: newDeviceId() },
    });
    expect(third.status).toBe(409);
    expect((await errorOf(third)).code).toBe("device_limit");
    expect(
      (await h.call("POST", "/v1/license/activate", { json: { licenceKey, deviceId: second } })).status,
    ).toBe(200);
  });

  test("removing a device frees its slot and revokes its key", async () => {
    h = harness();
    const { buyer, licenceKey } = await proWithLicence();
    const res = await h.call("POST", "/v1/license/activate", {
      json: { licenceKey, deviceId: newDeviceId() },
    });
    const { apiKey: secondKey } = (await res.json()) as { apiKey: string };
    const devices = (await h.account(buyer.apiKey)).devices;
    const other = devices.find((d) => !d.current);
    if (!other) throw new Error("expected a second device");

    expect((await h.call("DELETE", `/v1/account/devices/${other.id}`, { key: buyer.apiKey })).status).toBe(
      200,
    );
    expect((await h.call("GET", "/v1/account", { key: secondKey })).status).toBe(401);
    expect(
      (await h.call("POST", "/v1/license/activate", { json: { licenceKey, deviceId: newDeviceId() } }))
        .status,
    ).toBe(200);
    expect((await h.call("DELETE", "/v1/account/devices/nope", { key: buyer.apiKey })).status).toBe(404);
  });

  test("a reissued licence replaces the old one; activated devices keep working", async () => {
    h = harness();
    const { buyer, licenceKey: old } = await proWithLicence();
    const fresh = (await (await h.call("POST", "/v1/license/issue", { key: buyer.apiKey })).json()) as {
      licenceKey: string;
    };
    expect(fresh.licenceKey).not.toBe(old);
    const res = await h.call("POST", "/v1/license/activate", {
      json: { licenceKey: old, deviceId: newDeviceId() },
    });
    expect(res.status).toBe(404);
    expect((await errorOf(res)).code).toBe("licence_not_found");
    expect((await h.account(buyer.apiKey)).plan).toBe("pro");
  });

  test("a lapsed subscription's licence can't activate new devices", async () => {
    h = harness();
    const { licenceKey } = await proWithLicence();
    h.db.sqlite.prepare("UPDATE accounts SET subscription_status = 'canceled'").run();
    const res = await h.call("POST", "/v1/license/activate", {
      json: { licenceKey, deviceId: newDeviceId() },
    });
    expect(res.status).toBe(403);
    expect((await errorOf(res)).code).toBe("subscription_inactive");
  });

  test("malformed keys get a format hint", async () => {
    h = harness();
    const res = await h.call("POST", "/v1/license/activate", {
      json: { licenceKey: "SOTTO-1234", deviceId: newDeviceId() },
    });
    expect(res.status).toBe(400);
    expect((await errorOf(res)).code).toBe("invalid_licence_key");
  });
});

describe("GET /v1/account", () => {
  test("Pro shows no weekly limits and the fair-use cap", async () => {
    h = harness();
    const { apiKey } = await h.trial();
    h.makePro(apiKey);
    const account = await h.account(apiKey);
    expect(account.plan).toBe("pro");
    expect(account.usage.compiles.limit).toBeNull();
    expect(account.usage.fairUsePerDay).toBe(5);
    expect(account.subscription?.status).toBe("active");
  });
});
