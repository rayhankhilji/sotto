import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { type FakeModel, fakeModel } from "./fake-model.ts";

const MAIN = join(import.meta.dir, "..", "src", "main.ts");
/** The engine under test: SOTTO_BIN (e.g. the Rust build), else the TypeScript CLI from source. */
const SOTTO = process.env.SOTTO_BIN ? [resolve(process.env.SOTTO_BIN)] : ["bun", MAIN];
const REPO = join(import.meta.dir, "..", "..", "..");

type Message = {
  jsonrpc: "2.0";
  id?: string | number | null;
  method?: string;
  params?: Record<string, unknown>;
  result?: unknown;
  error?: { code: number; message: string; data?: { kind: string; hint: string } };
};

/** A scripted client for `sotto daemon`, speaking newline-delimited JSON-RPC over the real process's stdio. */
function startDaemon(env: Record<string, string>) {
  const proc = Bun.spawn([...SOTTO, "daemon"], {
    stdin: "pipe",
    stdout: "pipe",
    stderr: "pipe",
    env: { ...process.env, ...env },
  });
  const messages: Message[] = [];
  const rawLines: string[] = [];
  const waiters: { match: (m: Message) => boolean; resolve: (m: Message) => void }[] = [];
  (async () => {
    const decoder = new TextDecoder();
    let buffer = "";
    for await (const chunk of proc.stdout) {
      buffer += decoder.decode(chunk, { stream: true });
      let i = buffer.indexOf("\n");
      while (i !== -1) {
        const line = buffer.slice(0, i);
        buffer = buffer.slice(i + 1);
        rawLines.push(line);
        const message = JSON.parse(line) as Message;
        messages.push(message);
        for (const w of [...waiters]) {
          if (w.match(message)) {
            waiters.splice(waiters.indexOf(w), 1);
            w.resolve(message);
          }
        }
        i = buffer.indexOf("\n");
      }
    }
  })();
  const sendRaw = (line: string) => {
    proc.stdin.write(`${line}\n`);
    proc.stdin.flush();
  };
  const waitFor = (match: (m: Message) => boolean) =>
    new Promise<Message>((resolve) => {
      const found = messages.find(match);
      if (found) resolve(found);
      else waiters.push({ match, resolve });
    });
  let next = 1;
  const call = (method: string, params?: unknown) => {
    const id = next++;
    sendRaw(JSON.stringify({ jsonrpc: "2.0", id, method, ...(params === undefined ? {} : { params }) }));
    return waitFor((m) => m.id === id);
  };
  return { proc, messages, rawLines, sendRaw, waitFor, call };
}

let model: FakeModel;
let configDir: string;
let daemon: ReturnType<typeof startDaemon>;

beforeAll(async () => {
  model = fakeModel();
  configDir = await mkdtemp(join(tmpdir(), "sotto-daemon-"));
  daemon = startDaemon({
    SOTTO_CONFIG_DIR: configDir,
    OPENAI_COMPATIBLE_BASE_URL: `${model.url}/v1`,
    // Keep the daemon away from real keys and real local servers on this machine.
    OPENROUTER_API_KEY: "",
    SOTTO_CLOUD_KEY: "",
    OLLAMA_HOST: "127.0.0.1:9",
  });
});

afterAll(async () => {
  daemon.proc.kill();
  model.stop();
  await rm(configDir, { recursive: true, force: true });
});

describe("sotto daemon over stdio", () => {
  test("malformed lines get JSON-RPC errors and the daemon keeps going", async () => {
    daemon.sendRaw("this is not json");
    const parse = await daemon.waitFor((m) => m.error?.code === -32700);
    expect(parse.id).toBeNull();
    daemon.sendRaw(JSON.stringify([1, 2]));
    await daemon.waitFor((m) => m.error?.code === -32600);
    const unknown = await daemon.call("nope.nothing");
    expect(unknown.error?.code).toBe(-32601);
    const bad = await daemon.call("compile.cancel", { requestId: 7 });
    expect(bad.error?.code).toBe(-32602);
    const hello = await daemon.call("sotto.hello", { client: "test", version: "1" });
    expect(hello.result).toEqual({ version: expect.any(String), protocol: 1 });
  });

  test("config.set persists, config.get reads it back", async () => {
    const set = await daemon.call("config.set", {
      patch: { compileModel: "openai-compatible/fake", readGitHub: false },
    });
    expect(set.result).toMatchObject({ compileModel: "openai-compatible/fake", readGitHub: false });
    const saved = JSON.parse(await Bun.file(join(configDir, "config.json")).text());
    expect(saved.compileModel).toBe("openai-compatible/fake");
    const get = await daemon.call("config.get", {});
    expect(get.result).toMatchObject({ compileModel: "openai-compatible/fake" });
    const invalid = await daemon.call("config.set", { patch: { compileModel: "nonsense/x" } });
    expect(invalid.error?.code).toBe(-32005);
    expect(invalid.error?.data?.hint).toBeTruthy();
  });

  test("vocabulary upgrades by default; config.set turns it to keep", async () => {
    const before = await daemon.call("config.get", {});
    expect(before.result).toMatchObject({ vocabulary: "upgrade" });
    const keep = await daemon.call("config.set", { patch: { vocabulary: "keep" } });
    expect(keep.result).toMatchObject({ vocabulary: "keep" });
    const bad = await daemon.call("config.set", { patch: { vocabulary: "fancy" } });
    expect(bad.error?.code).toBe(-32005);
    await daemon.call("config.set", { patch: { vocabulary: "upgrade" } });
  });

  test("context.gather, compile.run with progress, then compile.retarget", async () => {
    const gathered = await daemon.call("context.gather", {
      cwd: REPO,
      app: { name: "Ghostty", agent: "claude-code" },
    });
    const context = gathered.result as { repo?: { name: string }; app?: unknown };
    expect(context.repo?.name).toBe("sotto");
    expect(context.app).toEqual({ name: "Ghostty", agent: "claude-code" });

    const run = await daemon.call("compile.run", {
      requestId: "r1",
      utterance: "make it feel sunlit and light up a wall the sun never touches",
      target: { agent: "claude-code" },
      context,
    });
    const result = run.result as { kind: string; prompt: string; profile: string };
    expect(result.kind).toBe("prompt");
    expect(result.prompt.toLowerCase()).toContain("a wall the sun never touches");
    expect(result.profile).toStartWith("claude-code/");
    const stages = daemon.messages
      .filter((m) => m.method === "compile.progress" && m.params?.requestId === "r1")
      .map((m) => m.params?.stage);
    expect(stages[0]).toBe("lexicon");
    expect(stages).toContain("intent");
    expect(stages.at(-1)).toBe("done");

    const calls = model.calls;
    const re = await daemon.call("compile.retarget", { requestId: "r1", target: { agent: "codex" } });
    expect((re.result as { profile: string }).profile).toStartWith("codex/");
    expect(model.calls).toBe(calls);

    const missing = await daemon.call("compile.retarget", { requestId: "nope", target: { agent: "codex" } });
    expect(missing.error?.code).toBe(-32004);

    const lexiconStage = daemon.messages.find(
      (m) => m.method === "compile.progress" && m.params?.requestId === "r1" && m.params?.stage === "lexicon",
    );
    expect(String(lexiconStage?.params?.detail)).toMatch(/^\d+ terms? found$/);
  });

  test("compile.retarget restores a prompt the daemon no longer holds", async () => {
    const context = { gatheredAt: new Date().toISOString() };
    const request = {
      utterance: "light up a wall the sun never touches",
      target: { agent: "claude-code" },
      context,
    };
    const run = await daemon.call("compile.run", { requestId: "kept", ...request });
    const calls = model.calls;
    const re = await daemon.call("compile.retarget", {
      requestId: "from-history",
      target: { agent: "gemini-cli" },
      restore: { request, result: run.result },
    });
    expect((re.result as { profile: string }).profile).toStartWith("gemini-cli/");
    expect(model.calls).toBe(calls);

    const bad = await daemon.call("compile.retarget", {
      requestId: "from-history-2",
      target: { agent: "codex" },
      restore: { request, result: { kind: "question" } },
    });
    expect(bad.error?.code).toBe(-32602);
  });

  test("compile.cancel stops a running compile", async () => {
    const context = { gatheredAt: new Date().toISOString() };
    const calls = model.calls;
    const aborted = model.aborted;
    const pending = daemon.call("compile.run", {
      requestId: "slow",
      utterance: "build the scene slowly",
      target: { agent: "codex" },
      context,
    });
    await daemon.waitFor(
      (m) =>
        m.method === "compile.progress" && m.params?.requestId === "slow" && m.params?.stage === "intent",
    );
    // Cancel once the model call is in flight, so there is an HTTP request to drop.
    for (let i = 0; i < 100 && model.calls === calls; i++) await Bun.sleep(10);
    const cancel = await daemon.call("compile.cancel", { requestId: "slow" });
    expect(cancel.result).toEqual({ cancelled: true });
    const result = await pending;
    expect(result.error?.code).toBe(-32003);
    // The HTTP request itself was dropped, not just the reply ignored.
    for (let i = 0; i < 50 && model.aborted === aborted; i++) await Bun.sleep(10);
    expect(model.aborted).toBe(aborted + 1);
  });

  test("provider.warm opens the compile model's connection once, then rate-limits", async () => {
    const heads = model.heads;
    const first = await daemon.call("provider.warm", { target: { agent: "claude-code" } });
    expect(first.result).toEqual({ warmed: true, ms: expect.any(Number) });
    const again = await daemon.call("provider.warm", {});
    expect(again.result).toMatchObject({ warmed: true });
    expect(model.heads).toBe(heads + 1);
    expect(model.calls).toBeGreaterThan(0); // and no model call was spent by warming:
    const calls = model.calls;
    await daemon.call("provider.warm", {});
    expect(model.calls).toBe(calls);
  });

  test("a question comes back as a result, and answers resolve it", async () => {
    const context = { gatheredAt: new Date().toISOString(), app: { agent: "claude-code" } };
    const utterance = "sunlight on the wall, or maybe a sunset";
    const first = await daemon.call("compile.run", {
      requestId: "q1",
      utterance,
      target: { agent: "claude-code" },
      context,
    });
    const question = first.result as { kind: string; id: string; options: string[] };
    expect(question.kind).toBe("question");
    expect(question.options.length).toBeGreaterThanOrEqual(2);
    const second = await daemon.call("compile.run", {
      requestId: "q2",
      utterance,
      target: { agent: "claude-code" },
      context,
      answers: { [question.id]: question.options[0] },
    });
    expect((second.result as { kind: string }).kind).toBe("prompt");
  });

  test("providers.list, providers.test, secrets and transcription", async () => {
    const list = await daemon.call("providers.list", {});
    const providers = list.result as { kind: string; available: boolean }[];
    expect(providers.find((p) => p.kind === "openai-compatible")?.available).toBe(true);
    expect(providers.find((p) => p.kind === "groq")?.available).toBe(false);

    const ok = await daemon.call("providers.test", { kind: "openai-compatible", model: "fake" });
    expect(ok.result).toMatchObject({ ok: true });
    const noKey = await daemon.call("providers.test", { kind: "anthropic", model: "claude-haiku-5-5" });
    expect(noKey.result).toMatchObject({ ok: false, error: expect.stringContaining("ANTHROPIC_API_KEY") });

    expect(
      (await daemon.call("transcribe.run", { audioBase64: "UklGRg==", mimeType: "audio/wav" })).error?.data
        ?.kind,
    ).toBe("config");
    await daemon.call("config.set", { patch: { endpoints: { groq: model.url } } });
    expect((await daemon.call("config.setSecrets", { secrets: { groq: "gsk_test" } })).result).toEqual({
      ok: true,
    });
    const heard = await daemon.call("transcribe.run", { audioBase64: "UklGRgAAAAA=", mimeType: "audio/wav" });
    expect(heard.result).toEqual({ text: "heard 8 bytes", ms: expect.any(Number) });
    const after = await daemon.call("providers.list", {});
    expect(
      (after.result as { kind: string; available: boolean }[]).find((p) => p.kind === "groq")?.available,
    ).toBe(true);
  });

  test("lexicon.list, lexicon.setUserTerms and account.usage over the wire", async () => {
    const page = await daemon.call("lexicon.list", { limit: 2, cwd: REPO });
    expect(page.result).toMatchObject({
      total: expect.any(Number),
      user: [],
      suggestions: expect.any(Array),
    });
    expect((page.result as { entries: unknown[] }).entries).toHaveLength(2);
    expect((await daemon.call("lexicon.list", { offset: -1 })).error?.code).toBe(-32602);

    const set = await daemon.call("lexicon.setUserTerms", {
      terms: [{ term: "SottoKit", definition: "our UI kit" }],
    });
    expect(set.result).toEqual({ terms: [{ term: "SottoKit", definition: "our UI kit" }] });
    expect(JSON.parse(await Bun.file(join(configDir, "user-terms.json")).text())).toHaveLength(1);
    expect((await daemon.call("lexicon.setUserTerms", { terms: "SottoKit" })).error?.code).toBe(-32602);
    expect((await daemon.call("lexicon.setUserTerms", { terms: [{ term: 1 }] })).error?.code).toBe(-32005);

    // The compile model here is an OpenAI-compatible server on the user's own key.
    expect((await daemon.call("account.usage", {})).result).toEqual({ kind: "own-key" });
  });

  test("stdout carries only JSON-RPC lines, and closing stdin ends the daemon", async () => {
    for (const line of daemon.rawLines) expect(JSON.parse(line).jsonrpc).toBe("2.0");
    daemon.proc.stdin.end();
    expect(await daemon.proc.exited).toBe(0);
    const stderr = await new Response(daemon.proc.stderr).text();
    expect(stderr).not.toContain("gsk_test");
  });
});
