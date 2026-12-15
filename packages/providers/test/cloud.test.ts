import { afterEach, describe, expect, test } from "bun:test";
import { cloudAccount, cloudTrial, parseAccount } from "../src/index.ts";
import { type FakeServer, fakeServer, json } from "./fake-server.ts";

/** Shapes from apps/cloud/README.md ("Sotto's own") and apps/cloud/src/app.ts accountView. */
const account = {
  plan: "free",
  usage: {
    compiles: { used: 3, limit: 100 },
    transcriptions: { used: 0, limit: 300 },
    resetsAt: "2026-12-21T00:00:00.000Z",
  },
  subscription: null,
  devices: [
    {
      id: "k1",
      createdAt: "2026-12-15T10:00:00.000Z",
      lastUsedAt: "2026-12-15T10:00:00.000Z",
      current: true,
    },
  ],
  deviceLimit: 3,
};

describe("Sotto Cloud account", () => {
  let server: FakeServer | undefined;
  afterEach(() => server?.stop());

  test("trial posts the device id and returns the key with its account", async () => {
    server = fakeServer(() => json({ apiKey: "sk-sotto-abc", account }));
    const minted = await cloudTrial("0f6c1a2e-1b9d-4c55-9a51-3f0f5f2f9b10", { baseUrl: server.url });
    expect(minted.apiKey).toBe("sk-sotto-abc");
    expect(minted.account.usage.compiles).toEqual({ used: 3, limit: 100 });
    const sent = server.requests[0];
    expect(sent?.method).toBe("POST");
    expect(sent?.path).toBe("/v1/license/trial");
    expect(sent?.body).toEqual({ deviceId: "0f6c1a2e-1b9d-4c55-9a51-3f0f5f2f9b10" });
    expect(sent?.headers.get("authorization")).toBeNull();
  });

  test("status reads /v1/account with the device key", async () => {
    server = fakeServer(() =>
      json({ ...account, plan: "pro", usage: { ...account.usage, fairUsePerDay: 2000 } }),
    );
    const got = await cloudAccount("sk-sotto-abc", { baseUrl: `${server.url}/v1` });
    expect(got.plan).toBe("pro");
    expect(got.usage.fairUsePerDay).toBe(2000);
    expect(server.requests[0]?.path).toBe("/v1/account");
    expect(server.requests[0]?.headers.get("authorization")).toBe("Bearer sk-sotto-abc");
  });

  test("no address, no key, or a bad device id fail before any request, with a next step", async () => {
    await expect(cloudAccount("sk-sotto-abc", { baseUrl: undefined })).rejects.toMatchObject({
      kind: "config",
      message: "Sotto Cloud has no address set.",
    });
    await expect(cloudAccount(undefined, { baseUrl: "http://127.0.0.1:9" })).rejects.toMatchObject({
      kind: "auth",
      hint: "Get a free one with: sotto cloud trial (then set SOTTO_CLOUD_KEY).",
    });
    await expect(cloudTrial("short", { baseUrl: "http://127.0.0.1:9" })).rejects.toMatchObject({
      kind: "config",
    });
  });

  test("the server's errors come through as ProviderErrors", async () => {
    server = fakeServer(() =>
      json({ error: { message: "Too many new trials from this network today.", code: "trial_limit" } }, 429, {
        "retry-after": "40000",
      }),
    );
    await expect(
      cloudTrial("0f6c1a2e-1b9d-4c55-9a51-3f0f5f2f9b10", { baseUrl: server.url }),
    ).rejects.toMatchObject({ kind: "rate_limit", message: expect.stringContaining("Too many new trials") });
    server.stop();
    server = fakeServer(() => json({ error: { message: "Invalid API key.", code: "invalid_api_key" } }, 401));
    await expect(cloudAccount("sk-sotto-revoked", { baseUrl: server.url })).rejects.toMatchObject({
      kind: "auth",
    });
  });

  test("a reply that isn't an account is bad_output, not a crash", async () => {
    expect(parseAccount({ plan: "gold" })).toBeUndefined();
    server = fakeServer(() => json({ hello: "world" }));
    await expect(cloudAccount("sk-sotto-abc", { baseUrl: server.url })).rejects.toMatchObject({
      kind: "bad_output",
    });
  });
});
