import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import type { CompiledPrompt, CompileResult, ContextPack } from "@sotto/contracts";
import { type FakeModel, startFakeModel } from "./lib/fake-model.ts";
import { DaemonClient, type Notification, RpcError } from "./lib/rpc.ts";
import { type Sandbox, sandbox, sottoCommand } from "./lib/sotto.ts";

/** The Rust engine that ships, rather than the TypeScript reference build. */
const shipsEngine = Boolean(process.env.SOTTO_BIN) && !process.env.SOTTO_BIN?.includes("apps/cli/dist");

/**
 * The Mac app's whole conversation with `sotto daemon`, over real stdio, with the real compiler and
 * providers, against a fake OpenAI-compatible model: hello → context.gather on a fixture repo →
 * compile.run with progress → retarget → providers.
 */

const sotto = sottoCommand();
const UTTERANCE =
  "ok so I want the garden to feel warmer at dusk, like the fireflies light up the hedges they fly past, and keep it running smooth on my laptop";

describe.skipIf(!sotto)("sotto daemon over stdio", () => {
  let model: FakeModel;
  let box: Sandbox;
  let daemon: DaemonClient;
  let pack: ContextPack;
  let compiled: CompiledPrompt;

  beforeAll(async () => {
    model = startFakeModel();
    box = sandbox({ OPENAI_COMPATIBLE_BASE_URL: model.baseUrl });
    daemon = new DaemonClient([...(sotto ?? []), "daemon"], { cwd: box.repo, env: box.env });
    await daemon.request("config.set", {
      patch: { compileModel: `openai-compatible/${model.modelId}`, readGitHub: false },
    });
  });

  afterAll(async () => {
    await daemon?.close();
    model?.stop();
    box?.dispose();
  });

  test("sotto.hello reports a version and protocol 1", async () => {
    const hello = await daemon.request("sotto.hello", { client: "e2e", version: "0.0.0" });
    expect(hello.protocol).toBe(1);
    expect(hello.version).toMatch(/^\d+\.\d+\.\d+/);
  });

  test("context.gather reads the fixture repo", async () => {
    const started = performance.now();
    pack = await daemon.request("context.gather", {
      cwd: box.repo,
      app: { name: "Ghostty", agent: "claude-code" },
    });
    const ms = performance.now() - started;
    expect(pack.repo?.name).toBe("glow-garden");
    expect(pack.repo?.stack).toContain("three.js");
    expect(pack.repo?.stack).toContain("vite");
    expect(pack.repo?.recentCommits[0]?.subject).toBe("Walkable garden at dusk");
    expect(pack.repo?.dirty).toContain("src/fireflies.ts");
    expect(Object.keys(pack.repo?.agentInstructions ?? {})).toContain("CLAUDE.md");
    expect(Number.isNaN(Date.parse(pack.gatheredAt))).toBe(false);
    // SOTTO.md budget is 300 ms; allow process and IPC overhead on a cold CI runner.
    expect(ms).toBeLessThan(1500);
  });

  test("compile.run streams progress and returns a prompt built from the speaker's words", async () => {
    const result: CompileResult = await daemon.request(
      "compile.run",
      { requestId: "r1", utterance: UTTERANCE, target: { agent: "claude-code" }, context: pack },
      30_000,
    );
    expect(result.kind).toBe("prompt");
    if (result.kind !== "prompt") return;
    compiled = result;

    expect(result.profile).toStartWith("claude-code/");
    expect(result.prompt).toContain("fireflies light up the hedges they fly past");
    expect(result.fidelity.specificsPreserved).toBe(true);
    expect(result.fidelity.ungroundedTerms).toEqual([]);

    const stages = daemon.notifications
      .filter((n): n is Notification<"compile.progress"> => n.method === "compile.progress")
      .filter((n) => n.params.requestId === "r1")
      .map((n) => n.params.stage);
    expect(stages.length).toBeGreaterThan(1);
    expect(stages).toContain("intent");
    expect(stages.at(-1)).toBe("done");

    // Exactly one model call, structured, to the configured model.
    expect(model.requests).toHaveLength(1);
    const sent = model.requests[0]?.body ?? {};
    expect(sent.model).toBe(model.modelId);
    expect((sent.response_format as { type?: string } | undefined)?.type).toBe("json_schema");
  });

  test("only the trimmed pack leaves the machine: the project's own briefing, never file contents", () => {
    const sent = JSON.stringify(model.requests[0]?.body ?? {});
    expect(sent).toContain("glow-garden");
    // The engine that ships also sends the agent instructions and README, so the prompt can name the project's real
    // gates and conventions. The TypeScript reference (apps/cli/dist, or source when cargo is missing) predates that.
    if (shipsEngine) expect(sent).toContain("Keep scene setup in src/scene.ts"); // CLAUDE.md
    expect(sent).not.toContain("HemisphereLight"); // source
  });

  test("compile.retarget re-renders for Codex without another model call", async () => {
    const started = performance.now();
    const result = await daemon.request("compile.retarget", { requestId: "r1", target: { agent: "codex" } });
    expect(performance.now() - started).toBeLessThan(500);
    expect(result.kind).toBe("prompt");
    if (result.kind !== "prompt") return;
    expect(result.profile).toStartWith("codex/");
    expect(result.intent).toEqual(compiled.intent);
    expect(result.prompt).toContain("fireflies light up the hedges they fly past");
    expect(model.requests).toHaveLength(1);
  });

  test("providers.list shows the compatible server; providers.test reaches it", async () => {
    const providers = await daemon.request("providers.list", {});
    const compatible = providers.find((p) => p.kind === "openai-compatible");
    expect(compatible?.available).toBe(true);
    const probe = await daemon.request("providers.test", { kind: "openai-compatible", model: model.modelId });
    expect(probe.ok).toBe(true);
  });

  test("a provider failure comes back as a JSON-RPC error a person can act on", async () => {
    model.failNext(401);
    const failure = await daemon
      .request(
        "compile.run",
        { requestId: "r2", utterance: UTTERANCE, target: { agent: "claude-code" }, context: pack },
        30_000,
      )
      .then(
        () => null,
        (e: unknown) => e,
      );
    expect(failure).toBeInstanceOf(RpcError);
    expect((failure as RpcError).message.length).toBeGreaterThan(10);
  });

  test("protocol errors follow JSON-RPC 2.0 and the daemon keeps serving", async () => {
    daemon.sendRaw("this is not json\n");
    const unknown = await daemon
      .request("no.such.method" as "sotto.hello", { client: "e2e", version: "0" })
      .then(
        () => null,
        (e: unknown) => e,
      );
    expect(unknown).toBeInstanceOf(RpcError);
    expect((unknown as RpcError).code).toBe(-32601);
    // The parse error is written before the daemon answers the next request, so wait for one first.
    expect((await daemon.request("sotto.hello", { client: "e2e", version: "0" })).protocol).toBe(1);
    const parseError = daemon.unsolicited.find(
      (m) => (m.error as { code?: number } | undefined)?.code === -32700,
    );
    expect(parseError?.id).toBeNull();
  });

  test("stdout carries only JSON-RPC, and closing stdin exits cleanly", async () => {
    expect(daemon.strayStdout).toEqual([]);
    expect(await daemon.close()).toBe(0);
  });
});
