import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { builtinLexicons } from "@sotto/core";
import { chooseTarget } from "../src/compile-command.ts";
import {
  applyPatch,
  ConfigError,
  DEFAULT_CONFIG,
  loadConfig,
  saveConfig,
  settingPatch,
} from "../src/config.ts";
import { parseArgs } from "../src/main.ts";
import { lookup } from "../src/runtime.ts";
import { type FakeModel, fakeModel } from "./fake-model.ts";

const MAIN = join(import.meta.dir, "..", "src", "main.ts");
const REPO = join(import.meta.dir, "..", "..", "..");

describe("config", () => {
  test("patches are validated field by field; unknown keys and bad values explain themselves", () => {
    const next = applyPatch(DEFAULT_CONFIG, {
      compileModel: "ollama/qwen3:8b",
      providerOrder: ["ollama", "openrouter"],
      endpoints: { "openai-compatible": "http://box:8080/v1/" },
    });
    expect(next.compileModel).toBe("ollama/qwen3:8b");
    expect(next.endpoints).toEqual({ "openai-compatible": "http://box:8080/v1" });
    expect(() => applyPatch(DEFAULT_CONFIG, { compileModle: "auto" })).toThrow(
      /unknown setting "compileModle"/,
    );
    expect(() => applyPatch(DEFAULT_CONFIG, { providerOrder: ["mistral"] })).toThrow(ConfigError);
    expect(() => applyPatch(DEFAULT_CONFIG, { endpoints: { ollama: "ftp://x" } })).toThrow(/http\(s\) URLs/);
    expect(applyPatch(next, { endpoints: { "openai-compatible": "" } }).endpoints).toEqual({});
  });

  test("set-style values parse as JSON, lists accept commas, sub-keys merge", () => {
    expect(settingPatch(DEFAULT_CONFIG, "learn", "true")).toEqual({ learn: true });
    expect(settingPatch(DEFAULT_CONFIG, "providerOrder", "ollama, groq")).toEqual({
      providerOrder: ["ollama", "groq"],
    });
    expect(settingPatch(DEFAULT_CONFIG, "endpoints.ollama", "http://mac-mini:11434")).toEqual({
      endpoints: { ollama: "http://mac-mini:11434" },
    });
    const withCodex = { ...DEFAULT_CONFIG, defaultTarget: { agent: "codex" as const } };
    expect(settingPatch(withCodex, "defaultTarget.model", "gpt-6.2-sol")).toEqual({
      defaultTarget: { agent: "codex", model: "gpt-6.2-sol" },
    });
  });

  test("round-trips through disk; a broken file is an error, not a silent reset", async () => {
    const dir = await mkdtemp(join(tmpdir(), "sotto-config-"));
    const path = join(dir, "nested", "config.json");
    expect(await loadConfig(path)).toEqual(DEFAULT_CONFIG);
    await saveConfig(applyPatch(DEFAULT_CONFIG, { learn: true }), path);
    expect((await loadConfig(path)).learn).toBe(true);
    await writeFile(path, "{ nope");
    await expect(loadConfig(path)).rejects.toThrow("isn't valid JSON");
    await rm(dir, { recursive: true, force: true });
  });
});

describe("arguments and target", () => {
  test("flags with inline or separate values, booleans, and --", () => {
    expect(
      parseArgs(["compile", "make", "it", "--target=codex", "--model", "ollama/qwen3:8b", "--json"]),
    ).toEqual({
      positional: ["compile", "make", "it"],
      flags: { target: "codex", model: "ollama/qwen3:8b", json: true },
    });
    expect(parseArgs(["--", "--learn", "is", "a", "word"]).positional).toEqual([
      "--learn",
      "is",
      "a",
      "word",
    ]);
    expect(() => parseArgs(["--colour"])).toThrow("Unknown option --colour.");
    expect(() => parseArgs(["--model"])).toThrow("--model needs a value.");
  });

  test("target: flag, then the agent shell we're in, then the session's agent, then the default", () => {
    const pack = { gatheredAt: "", session: { agent: "codex" as const, recentTurns: [] } };
    const fallback = { agent: "cursor" as const };
    expect(chooseTarget("gemini-cli", pack, fallback, { CLAUDECODE: "1" })).toEqual({ agent: "gemini-cli" });
    expect(chooseTarget(undefined, pack, fallback, { CLAUDECODE: "1" })).toEqual({ agent: "claude-code" });
    expect(chooseTarget(undefined, pack, fallback, {})).toEqual({ agent: "codex" });
    expect(chooseTarget(undefined, { gatheredAt: "" }, fallback, {})).toEqual(fallback);
  });

  test("lookup finds terms by name, alias or plain words", () => {
    const lexicons = builtinLexicons();
    expect(lookup(lexicons, "global illumination", 3)[0]?.id).toBe("graphics/global-illumination");
    expect(lookup(lexicons, "", 3)).toEqual([]);
  });
});

describe("the sotto command, end to end", () => {
  let model: FakeModel;
  let configDir: string;
  let env: Record<string, string>;

  beforeAll(async () => {
    model = fakeModel();
    configDir = await mkdtemp(join(tmpdir(), "sotto-cli-"));
    env = {
      ...(process.env as Record<string, string>),
      SOTTO_CONFIG_DIR: configDir,
      OPENAI_COMPATIBLE_BASE_URL: `${model.url}/v1`,
      CLAUDECODE: "",
      GROQ_API_KEY: "",
      NO_COLOR: "1",
    };
  });
  afterAll(async () => {
    model.stop();
    await rm(configDir, { recursive: true, force: true });
  });

  const sotto = async (args: string[], stdin?: string) => {
    const proc = Bun.spawn(["bun", MAIN, ...args], {
      cwd: REPO,
      env,
      stdin: stdin === undefined ? "ignore" : new Blob([stdin]),
      stdout: "pipe",
      stderr: "pipe",
    });
    const [stdout, stderr, code] = await Promise.all([
      new Response(proc.stdout).text(),
      new Response(proc.stderr).text(),
      proc.exited,
    ]);
    return { stdout, stderr, code };
  };

  test("config set, then a piped compile prints only the prompt", async () => {
    expect((await sotto(["config", "set", "compileModel", "openai-compatible/fake"])).stdout).toBe(
      'compileModel = "openai-compatible/fake"\n',
    );
    const run = await sotto([
      "make it sunlit and light up a wall the sun never touches",
      "--target",
      "codex",
    ]);
    expect(run.code).toBe(0);
    expect(run.stdout.startsWith("Make the room feel sunlit")).toBe(true);
    expect(run.stdout.toLowerCase()).toContain("a wall the sun never touches");
    expect(run.stderr).toBe("");
  });

  test("stdin as the request, --json for the whole result", async () => {
    const run = await sotto(["--json", "--target", "gemini-cli"], "make the room feel sunlit");
    const result = JSON.parse(run.stdout);
    expect(result.kind).toBe("prompt");
    expect(result.profile).toStartWith("gemini-cli/");
    expect(result.model).toBe("openai-compatible/fake");
  });

  test("a question exits 3 with how to answer; --answer resolves it", async () => {
    const asked = await sotto(["sun on the wall, or maybe a sunset"]);
    expect(asked.code).toBe(3);
    expect(asked.stderr).toContain("Should the light move with the time of day?");
    expect(asked.stderr).toContain("--answer");
    const answered = await sotto(["sun on the wall, or maybe a sunset", "--answer", "Fixed afternoon light"]);
    expect(answered.code).toBe(0);
  });

  test("errors print the problem and the next step, exit 1", async () => {
    const run = await sotto(["hello", "--model", "groq/openai/gpt-oss-120b"]);
    expect(run.code).toBe(1);
    expect(run.stderr).toContain("No Groq key is set.");
    expect(run.stderr).toContain("GROQ_API_KEY");
    const target = await sotto(["hello", "--target", "vim"]);
    expect(target.stderr).toContain('Unknown target "vim".');
  });

  test("providers lists what auto resolves to", async () => {
    await sotto(["config", "set", "compileModel", "auto"]);
    const run = await sotto(["providers"]);
    expect(run.stdout).toContain("OpenAI-compatible server");
    expect(run.stdout).toMatch(/compile model {2}auto → /);
  });
});
