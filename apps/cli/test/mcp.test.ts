import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StdioClientTransport } from "@modelcontextprotocol/sdk/client/stdio.js";
import { type FakeModel, fakeModel } from "./fake-model.ts";

const MAIN = join(import.meta.dir, "..", "src", "main.ts");
/** The engine under test: SOTTO_BIN (e.g. the Rust build), else the TypeScript CLI from source. */
const SOTTO = process.env.SOTTO_BIN ? [resolve(process.env.SOTTO_BIN)] : ["bun", MAIN];
const REPO = join(import.meta.dir, "..", "..", "..");

let model: FakeModel;
let configDir: string;
let client: Client;

type ToolResult = {
  content: { type: string; text: string }[];
  isError?: boolean;
  structuredContent?: Record<string, unknown>;
};

beforeAll(async () => {
  model = fakeModel();
  configDir = await mkdtemp(join(tmpdir(), "sotto-mcp-"));
  await writeFile(
    join(configDir, "config.json"),
    JSON.stringify({ compileModel: "openai-compatible/fake", readGitHub: false }),
  );
  const env: Record<string, string> = {};
  for (const [k, v] of Object.entries(process.env)) if (v !== undefined) env[k] = v;
  Object.assign(env, {
    SOTTO_CONFIG_DIR: configDir,
    OPENAI_COMPATIBLE_BASE_URL: `${model.url}/v1`,
    ANTHROPIC_API_KEY: "",
  });
  // The client name is what Claude Code reports; Sotto renders for the agent that called it.
  client = new Client({ name: "claude-code", version: "2.4.0" });
  await client.connect(
    new StdioClientTransport({
      command: SOTTO[0] ?? "bun",
      args: [...SOTTO.slice(1), "mcp"],
      env,
      cwd: REPO,
      stderr: "pipe",
    }),
  );
});

afterAll(async () => {
  await client.close();
  model.stop();
  await rm(configDir, { recursive: true, force: true });
});

describe("sotto mcp, via the MCP SDK client", () => {
  test("lists the three tools with input schemas", async () => {
    const { tools } = await client.listTools();
    expect(tools.map((t) => t.name).sort()).toEqual(["compile_prompt", "gather_context", "lookup_term"]);
    const compile = tools.find((t) => t.name === "compile_prompt");
    expect(compile?.inputSchema.required).toEqual(["utterance"]);
  });

  test("compile_prompt compiles for the calling agent from the repo's context", async () => {
    const res = (await client.callTool({
      name: "compile_prompt",
      arguments: { utterance: "make it sunlit and light up a wall the sun never touches" },
    })) as ToolResult;
    expect(res.isError).toBeUndefined();
    expect(res.content[0]?.text.toLowerCase()).toContain("a wall the sun never touches");
    expect(res.content[0]?.text).toContain("claude-code/");
    const result = res.structuredContent?.result as { kind: string; profile: string };
    expect(result.kind).toBe("prompt");
  });

  test("blank optional arguments mean the defaults, as some clients send every field", async () => {
    const res = (await client.callTool({
      name: "compile_prompt",
      arguments: { utterance: "make it sunlit", model: "", answer: "", learn: false },
    })) as ToolResult;
    expect(res.isError).toBeUndefined();
    expect((res.structuredContent?.result as { kind: string } | undefined)?.kind).toBe("prompt");
  });

  test("compile_prompt returns the clarifying question, then compiles with the answer", async () => {
    const utterance = "sun on the wall, or maybe a sunset";
    const first = (await client.callTool({ name: "compile_prompt", arguments: { utterance } })) as ToolResult;
    expect(first.content[0]?.text).toContain("Sotto needs one answer first");
    const second = (await client.callTool({
      name: "compile_prompt",
      arguments: { utterance, answer: "Fixed afternoon light", target: "codex" },
    })) as ToolResult;
    expect((second.structuredContent?.result as { profile: string } | undefined)?.profile).toStartWith(
      "codex/",
    );
  });

  test("gather_context reads the repo; lookup_term finds lexicon entries by plain words", async () => {
    const ctx = (await client.callTool({ name: "gather_context", arguments: {} })) as ToolResult;
    expect(JSON.parse(ctx.content[0]?.text ?? "{}").repo.name).toBe("sotto");
    const term = (await client.callTool({
      name: "lookup_term",
      arguments: { query: "global illumination" },
    })) as ToolResult;
    expect(term.content[0]?.text).toContain("Settles:");
    const none = (await client.callTool({
      name: "lookup_term",
      arguments: { query: "zzzz qqqq" },
    })) as ToolResult;
    expect(none.content[0]?.text).toBe('No lexicon term matches "zzzz qqqq".');
  });

  test("model failures come back as tool errors with a next step", async () => {
    const res = (await client.callTool({
      name: "compile_prompt",
      arguments: { utterance: "anything", model: "anthropic/claude-haiku-5-5" },
    })) as ToolResult;
    expect(res.isError).toBe(true);
    expect(res.content[0]?.text).toContain("ANTHROPIC_API_KEY");
  });
});
