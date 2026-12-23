import { afterEach, describe, expect, test } from "bun:test";
import type { LLMRequest } from "@sotto/contracts";
import { createLLM, ProviderError, withFallback } from "../src/index.ts";
import { type FakeServer, fakeServer, json } from "./fake-server.ts";

const servers: FakeServer[] = [];
afterEach(() => {
  for (const s of servers.splice(0)) s.stop();
});

const request: LLMRequest = { system: "s", messages: [{ role: "user", content: "hi" }] };
const answer = (text: string) => () => json({ choices: [{ message: { content: text } }] });

function llmAt(reply: Parameters<typeof fakeServer>[0], timeoutMs?: number) {
  const server = fakeServer(reply);
  servers.push(server);
  const llm = createLLM(
    { kind: "openai-compatible", model: `m${servers.length}`, baseUrl: `${server.url}/v1` },
    timeoutMs ? { timeoutMs } : {},
  );
  return { llm, server };
}

describe("withFallback", () => {
  test("a provider that keeps failing with 5xx hands over once; id names who answered", async () => {
    const down = llmAt(() => json({ error: { message: "overloaded" } }, 503, { "retry-after": "0" }));
    const up = llmAt(answer("from the fallback"));
    const llm = withFallback(down.llm, up.llm);
    const res = await llm.complete(request);
    expect(res.text).toBe("from the fallback");
    expect(down.server.requests).toHaveLength(2); // its own retry first
    expect(llm.id).toBe(up.llm.id);
  });

  test("a timeout hands over too", async () => {
    const slow = llmAt(async () => {
      await Bun.sleep(300);
      return answer("late")();
    }, 50);
    const up = llmAt(answer("on time"));
    expect((await withFallback(slow.llm, up.llm).complete(request)).text).toBe("on time");
  });

  test("auth, bad requests and cancellation never hand over", async () => {
    const rejected = llmAt(() => json({ error: { message: "bad key" } }, 401));
    const spare = llmAt(answer("should not be asked"));
    const error = await withFallback(rejected.llm, spare.llm)
      .complete(request)
      .catch((e: unknown) => e);
    expect(error).toBeInstanceOf(ProviderError);
    expect((error as ProviderError).kind).toBe("auth");

    const controller = new AbortController();
    const hanging = llmAt(async () => {
      await Bun.sleep(1000);
      return answer("never")();
    });
    const pending = withFallback(hanging.llm, spare.llm).complete({ ...request, signal: controller.signal });
    setTimeout(() => controller.abort(), 30);
    await expect(pending).rejects.toThrow();
    expect(spare.server.requests).toHaveLength(0);
  });

  test("when both are down, the primary's error is reported", async () => {
    const down = llmAt(() => json({ error: { message: "primary down" } }, 500, { "retry-after": "0" }));
    const alsoDown = llmAt(() => json({ error: { message: "fallback down" } }, 500, { "retry-after": "0" }));
    const error = (await withFallback(down.llm, alsoDown.llm)
      .complete(request)
      .catch((e: unknown) => e)) as ProviderError;
    expect(error.message).toContain("primary down");
  });
});
