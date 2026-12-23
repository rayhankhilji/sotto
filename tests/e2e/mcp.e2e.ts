import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StdioClientTransport } from "@modelcontextprotocol/sdk/client/stdio.js";
import { type FakeModel, fill, startFakeModel } from "./lib/fake-model.ts";
import { type Sandbox, sandbox, sottoCommand } from "./lib/sotto.ts";

/** `sotto mcp` as an agent would use it: the official MCP client over stdio, list tools, call the compiler. */

const sotto = sottoCommand();
const UTTERANCE =
  "make the pond ripple when the player walks past it, but keep the fireflies exactly as they are";

describe.skipIf(!sotto)("sotto mcp", () => {
  let model: FakeModel;
  let box: Sandbox;
  let client: Client;

  beforeAll(async () => {
    model = startFakeModel();
    box = sandbox(
      { OPENAI_COMPATIBLE_BASE_URL: model.baseUrl },
      { compileModel: `openai-compatible/${model.modelId}`, readGitHub: false },
    );
    const [command, ...args] = sotto ?? [];
    if (!command) throw new Error("unreachable: suite is skipped without a command");
    const transport = new StdioClientTransport({
      command,
      args: [...args, "mcp"],
      cwd: box.repo,
      env: box.env,
      stderr: "pipe",
    });
    client = new Client({ name: "sotto-e2e", version: "0.0.0" });
    await client.connect(transport);
  });

  afterAll(async () => {
    await client?.close();
    model?.stop();
    box?.dispose();
  });

  test("lists a compile tool with an input schema", async () => {
    const { tools } = await client.listTools();
    const compile = tools.find((t) => /compile/i.test(t.name));
    expect(compile).toBeDefined();
    expect(compile?.description?.length ?? 0).toBeGreaterThan(10);
    expect(compile?.inputSchema.type).toBe("object");
  });

  test("calling it compiles the utterance against the repo", async () => {
    const { tools } = await client.listTools();
    const tool = tools.find((t) => /compile/i.test(t.name));
    if (!tool) throw new Error("no compile tool");
    // Follow the tool's own schema: required arguments get a value of their type, then the utterance and
    // repo go into whichever arguments name them. Optional ones are left to the server's defaults.
    const properties = (tool.inputSchema.properties ?? {}) as Record<string, unknown>;
    const args: Record<string, unknown> = {};
    for (const key of tool.inputSchema.required ?? []) args[key] = fill(properties[key]);
    for (const key of Object.keys(properties)) {
      if (/utterance|speech|request/i.test(key)) args[key] = UTTERANCE;
      if (/^(cwd|dir|directory|repo)$/i.test(key)) args[key] = box.repo;
    }
    const result = await client.callTool({ name: tool.name, arguments: args });
    const text = (result.content as { type: string; text?: string }[])
      .filter((c) => c.type === "text")
      .map((c) => c.text ?? "")
      .join("\n");
    if (result.isError) throw new Error(`${tool.name}(${JSON.stringify(args)}) failed: ${text}`);
    expect(text).toContain("make the pond ripple when the player walks past it");
    expect(model.requests.length).toBeGreaterThan(0);
  });
});
