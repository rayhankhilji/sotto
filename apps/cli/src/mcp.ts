import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";
import type { Transport } from "@modelcontextprotocol/sdk/shared/transport.js";
import type { AgentKind, CompileRequest, CompileResult } from "@sotto/contracts";
import { questionId } from "@sotto/core";
import { z } from "zod";
import { describe } from "./errors.ts";
import type { Runtime } from "./runtime.ts";
import { VERSION } from "./version.ts";

const AGENTS = ["claude-code", "codex", "cursor", "gemini-cli", "other"] as const;

/**
 * `sotto mcp`: lets Claude Code, Codex or any MCP client call Sotto directly.
 * Install in Claude Code with: claude mcp add sotto -- sotto mcp
 */
export function createMcpServer(runtime: Runtime, options: { cwd?: string } = {}): McpServer {
  const server = new McpServer(
    { name: "sotto", version: VERSION },
    {
      instructions:
        "Sotto turns a rough request into the prompt a specialist would write for this repo. " +
        "Use compile_prompt when the user rambles or asks for something outside their field; " +
        "use lookup_term to explain or check a technical term.",
    },
  );
  const defaultCwd = options.cwd ?? process.cwd();

  /** The client is usually the agent that will act on the prompt; render for it unless told otherwise. */
  const clientAgent = (): AgentKind => {
    const name = server.server.getClientVersion()?.name.toLowerCase() ?? "";
    if (name.includes("claude")) return "claude-code";
    if (name.includes("codex")) return "codex";
    if (name.includes("gemini")) return "gemini-cli";
    if (name.includes("cursor")) return "cursor";
    return runtime.getConfig().defaultTarget.agent;
  };

  server.registerTool(
    "compile_prompt",
    {
      title: "Compile a prompt",
      description:
        "Turn what the user said (rough, spoken, outside their field) into a precise prompt for a coding agent, " +
        "using the repo's stack, agent instructions and recent session. Returns the prompt, or one clarifying " +
        "question when two readings would build different things (call again with `answer`).",
      inputSchema: {
        utterance: z.string().min(1).describe("What the user said, as close to verbatim as possible."),
        cwd: z.string().optional().describe("Repo directory. Defaults to the server's working directory."),
        target: z
          .enum(AGENTS)
          .optional()
          .describe("Agent that will receive the prompt. Defaults to the calling client."),
        model: z
          .string()
          .optional()
          .describe('Compile model as "<provider>/<model>". Defaults to the user\'s setting.'),
        learn: z.boolean().optional().describe("Include a one-line gloss for each technical term added."),
        answer: z
          .string()
          .optional()
          .describe("The user's answer to the clarifying question from a previous call."),
      },
    },
    async (args) => {
      try {
        const context = await runtime.gatherContext({ cwd: args.cwd ?? defaultCwd });
        const request: CompileRequest = {
          utterance: args.utterance,
          target: { agent: args.target ?? clientAgent() },
          context,
        };
        if (args.learn !== undefined) request.learn = args.learn;
        if (args.answer) request.answers = { [questionId(args.utterance)]: args.answer };
        const { result, model } = await runtime.compile(request, { model: args.model });
        return { content: [{ type: "text", text: present(result, model) }], structuredContent: { result } };
      } catch (error) {
        return failure(error);
      }
    },
  );

  server.registerTool(
    "gather_context",
    {
      title: "Gather repo context",
      description:
        "What Sotto sees for a directory: repo, branch, stack, tree, agent instruction files, recent commits, " +
        "uncommitted files and the latest agent session (if the user allows session reading).",
      inputSchema: {
        cwd: z.string().optional().describe("Directory to read. Defaults to the server's working directory."),
      },
    },
    async (args) => {
      try {
        const pack = await runtime.gatherContext({ cwd: args.cwd ?? defaultCwd });
        return {
          content: [{ type: "text", text: JSON.stringify(pack, null, 2) }],
          structuredContent: { context: pack },
        };
      } catch (error) {
        return failure(error);
      }
    },
  );

  server.registerTool(
    "lookup_term",
    {
      title: "Look up a term",
      description:
        'Find a technical term in Sotto\'s curated lexicons by name or plain description ("light bouncing off walls"). ' +
        "Returns its definition, the decision it settles, what it implies for the build, and sources.",
      inputSchema: {
        query: z.string().min(1).describe("A term, or plain words describing it."),
        limit: z.number().int().min(1).max(10).optional(),
      },
    },
    async (args) => {
      const entries = runtime.lookupTerm(args.query, args.limit ?? 3);
      if (entries.length === 0) {
        return { content: [{ type: "text", text: `No lexicon term matches "${args.query}".` }] };
      }
      const text = entries
        .map(
          (e) =>
            `${e.term} (${e.id})\n${e.definition}\nSettles: ${e.settles}\nImplies: ${e.implies}\nSources: ${e.sources.join(", ")}`,
        )
        .join("\n\n");
      return { content: [{ type: "text", text }], structuredContent: { entries } };
    },
  );

  return server;
}

function present(result: CompileResult, model: string): string {
  if (result.kind === "question") {
    const options = result.options.map((o, i) => `${i + 1}. ${o}`).join("\n");
    return `Sotto needs one answer first: ${result.question}\n${options}\n(${result.why})\nCall compile_prompt again with the same utterance and answer set to the user's choice.`;
  }
  const terms = result.terms.map((t) => `${t.term}: ${t.settles}`).join("; ");
  return `${result.prompt}\n\n---\nCompiled by Sotto with ${model} (${result.profile})${terms ? `. Terms: ${terms}` : ""}.`;
}

function failure(error: unknown) {
  const problem = describe(error);
  return { isError: true, content: [{ type: "text" as const, text: `${problem.message}\n${problem.hint}` }] };
}

export async function serveMcp(
  runtime: Runtime,
  transport: Transport = new StdioServerTransport(),
): Promise<void> {
  const server = createMcpServer(runtime);
  await server.connect(transport);
}
