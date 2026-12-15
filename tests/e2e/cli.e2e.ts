import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import type { CompileResult } from "@sotto/contracts";
import { type FakeModel, startFakeModel } from "./lib/fake-model.ts";
import { type Sandbox, sandbox, sottoCommand } from "./lib/sotto.ts";

/** `sotto` at a terminal, as its --help documents it, in a fixture repo against the fake model. */

const sotto = sottoCommand();
const UTTERANCE =
  "the hedges look flat at night so make the fireflies cast soft light on the leaves around them";
const SPECIFIC = "make the fireflies cast soft light on the leaves around them";

async function run(box: Sandbox, args: string[], stdin?: string) {
  const proc = Bun.spawn([...(sotto ?? []), ...args], {
    cwd: box.repo,
    env: box.env,
    stdin: stdin === undefined ? "ignore" : new TextEncoder().encode(stdin),
    stdout: "pipe",
    stderr: "pipe",
  });
  const [stdout, stderr, code] = await Promise.all([
    new Response(proc.stdout).text(),
    new Response(proc.stderr).text(),
    proc.exited,
  ]);
  return { stdout, stderr, code };
}

describe.skipIf(!sotto)("sotto CLI", () => {
  let model: FakeModel;
  let box: Sandbox;

  beforeAll(() => {
    model = startFakeModel();
    box = sandbox(
      { OPENAI_COMPATIBLE_BASE_URL: model.baseUrl },
      { compileModel: `openai-compatible/${model.modelId}`, readGitHub: false },
    );
  });

  afterAll(() => {
    model?.stop();
    box?.dispose();
  });

  test("compiles an utterance for the repo and prints the prompt", async () => {
    const { stdout, stderr, code } = await run(box, [UTTERANCE, "--target", "codex"]);
    expect({ code, stderr: code === 0 ? "" : stderr }).toEqual({ code: 0, stderr: "" });
    expect(stdout).toContain(SPECIFIC);
  });

  test("--json prints the full CompileResult", async () => {
    const { stdout, code } = await run(box, ["compile", UTTERANCE, "--target", "claude-code", "--json"]);
    expect(code).toBe(0);
    const result = JSON.parse(stdout) as CompileResult;
    expect(result.kind).toBe("prompt");
    if (result.kind === "prompt") {
      expect(result.profile).toStartWith("claude-code/");
      expect(result.intent.specifics.join(" ")).toContain(SPECIFIC);
    }
  });

  test("reads the request from stdin", async () => {
    const { stdout, code } = await run(box, ["--target", "codex"], `${UTTERANCE}\n`);
    expect(code).toBe(0);
    expect(stdout).toContain(SPECIFIC);
  });

  test("a model failure exits non-zero with a message and a next step on stderr", async () => {
    model.failNext(401);
    const { stdout, stderr, code } = await run(box, [UTTERANCE]);
    expect(code).not.toBe(0);
    expect(stdout).toBe("");
    expect(stderr.trim().split("\n").length).toBeGreaterThanOrEqual(1);
    expect(stderr.length).toBeGreaterThan(20);
  });

  test("providers lists the compatible server as available", async () => {
    const { stdout, code } = await run(box, ["providers"]);
    expect(code).toBe(0);
    expect(stdout.toLowerCase()).toContain("compatible");
  });
});
