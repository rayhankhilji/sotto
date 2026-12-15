#!/usr/bin/env bun
import type { ProviderInfo } from "@sotto/contracts";
import { isProviderKind, PROVIDERS } from "@sotto/providers";
import { runCompile, validTarget } from "./compile-command.ts";
import { ConfigError, configPath, getSetting, settingPatch } from "./config.ts";
import { serveDaemon } from "./daemon.ts";
import { describe } from "./errors.ts";
import { createRuntime, type Runtime } from "./runtime.ts";
import { styleFor } from "./style.ts";
import { VERSION } from "./version.ts";

const HELP = `sotto ${VERSION}: say what you want; get the prompt a specialist would write.

Usage
  sotto "make the room feel sunlit"         compile for the agent in this repo
  echo "…" | sotto                          read the request from stdin
  sotto compile "…" [options]

Options
  --target <agent>    claude-code, codex, cursor, gemini-cli or other
  --model <p/m>       compile with this model, e.g. ollama/qwen3:8b
  --learn             add a one-line gloss for each technical term
  --answer <text>     answer the clarifying question up front
  --json              print the full result as JSON
  --cwd <dir>         read context from another directory

Commands
  sotto providers [list]      what Sotto can use, and what auto picks
  sotto providers detect      probe this machine for local model servers
  sotto providers test [p/m]  make a real call to the compile model
  sotto config [get [key]]    show settings (${configPath()})
  sotto config set <key> <v>  change a setting, e.g. compileModel ollama/qwen3:8b
  sotto cloud trial           get a free Sotto Cloud key for this machine
  sotto cloud status          plan, usage and devices for your Sotto Cloud key
  sotto daemon                JSON-RPC over stdio, for the Mac app
  sotto mcp                   MCP server; add to Claude Code: claude mcp add sotto -- sotto mcp

Keys come from OPENROUTER_API_KEY, ANTHROPIC_API_KEY, OPENAI_API_KEY, GROQ_API_KEY,
GEMINI_API_KEY or SOTTO_CLOUD_KEY (with SOTTO_CLOUD_URL). Sotto never saves keys.
`;

interface Parsed {
  positional: string[];
  flags: Record<string, string | true>;
}

const VALUE_FLAGS = new Set(["target", "model", "answer", "cwd"]);
const BOOL_FLAGS = new Set(["learn", "json", "help", "version"]);

export function parseArgs(argv: string[]): Parsed {
  const positional: string[] = [];
  const flags: Record<string, string | true> = {};
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i] ?? "";
    if (arg === "--") {
      positional.push(...argv.slice(i + 1));
      break;
    }
    if (arg === "-h") flags.help = true;
    else if (arg === "-v") flags.version = true;
    else if (arg.startsWith("--")) {
      const [name = "", inline] = arg.slice(2).split(/=(.*)/s, 2);
      if (VALUE_FLAGS.has(name)) {
        const value = inline ?? argv[++i];
        if (value === undefined) throw new ConfigError(`--${name} needs a value.`, "Run sotto --help.");
        flags[name] = value;
      } else if (BOOL_FLAGS.has(name)) flags[name] = true;
      else throw new ConfigError(`Unknown option --${name}.`, "Run sotto --help.");
    } else positional.push(arg);
  }
  return { positional, flags };
}

async function main(argv: string[]): Promise<number> {
  const { positional, flags } = parseArgs(argv);
  if (flags.version) {
    process.stdout.write(`${VERSION}\n`);
    return 0;
  }
  const [command, ...rest] = positional;
  if (flags.help || command === "help") {
    process.stdout.write(HELP);
    return 0;
  }

  const runtime = await createRuntime();
  switch (command) {
    case "daemon":
      await serveDaemon(runtime, {
        input: Bun.stdin.stream(),
        write: (line) => process.stdout.write(`${line}\n`),
      });
      return 0;
    case "mcp": {
      // Loaded only here: the MCP SDK and zod are over half the bundle, and the daemon never needs them.
      const { serveMcp } = await import("./mcp.ts");
      await serveMcp(runtime);
      // The stdio transport keeps the process alive until the client disconnects.
      await new Promise<void>((resolve) => process.stdin.once("close", resolve));
      return 0;
    }
    case "providers":
      return providersCommand(runtime, rest);
    case "config":
      return configCommand(runtime, rest);
    case "cloud":
      return cloudCommand(runtime, rest, flags.json === true);
    default: {
      const words = command === "compile" ? rest : positional;
      let utterance = words.join(" ").trim();
      if (!utterance && !process.stdin.isTTY) utterance = (await Bun.stdin.text()).trim();
      if (!utterance) {
        process.stdout.write(HELP);
        return 1;
      }
      const target = typeof flags.target === "string" ? flags.target : undefined;
      if (!validTarget(target)) {
        throw new ConfigError(
          `Unknown target "${target}".`,
          "Use claude-code, codex, cursor, gemini-cli or other.",
        );
      }
      return runCompile(runtime, {
        utterance,
        target,
        model: typeof flags.model === "string" ? flags.model : undefined,
        learn: flags.learn === true,
        json: flags.json === true,
        answer: typeof flags.answer === "string" ? flags.answer : undefined,
        cwd: typeof flags.cwd === "string" ? flags.cwd : process.cwd(),
      });
    }
  }
}

async function providersCommand(runtime: Runtime, args: string[]): Promise<number> {
  const [sub = "list", spec] = args;
  const s = styleFor(process.stdout);
  if (sub === "list" || sub === "detect") {
    const list = sub === "detect" ? await runtime.detect(true) : await runtime.providers();
    if (list.length === 0) {
      process.stdout.write(
        "No local model servers found. Start Ollama or LM Studio, or set a provider key.\n",
      );
      return 0;
    }
    for (const p of list) process.stdout.write(providerLine(p, s));
    if (sub === "list") {
      const auto = await runtime.resolveLLM("auto").then(
        ({ llm }) => llm.id,
        (error: unknown) => describe(error).message,
      );
      const configured = runtime.getConfig().compileModel;
      process.stdout.write(
        `\n${s.dim("compile model")}  ${configured}${configured === "auto" ? ` → ${auto}` : ""}\n`,
      );
    }
    return 0;
  }
  if (sub === "test") {
    const target = spec ?? runtime.getConfig().compileModel;
    const { llm } = await runtime.resolveLLM(target);
    process.stderr.write(s.dim(`Calling ${llm.id}…\n`));
    const [kind = "", ...model] = llm.id.split("/");
    if (!isProviderKind(kind)) return 1;
    const result = await runtime.testProvider(kind, model.join("/"));
    if (result.ok) process.stdout.write(`${llm.id} works (${result.ms} ms)\n`);
    else process.stdout.write(`${llm.id} failed: ${result.error}\n`);
    return result.ok ? 0 : 1;
  }
  throw new ConfigError(
    `Unknown command "providers ${sub}".`,
    "Use: sotto providers list | detect | test [provider/model]",
  );
}

function providerLine(p: ProviderInfo, s: ReturnType<typeof styleFor>): string {
  const state = p.available
    ? "ready"
    : p.local
      ? "not running"
      : !p.baseUrl
        ? "no address (SOTTO_CLOUD_URL)"
        : PROVIDERS[p.kind].envKey
          ? `no key (${PROVIDERS[p.kind].envKey})`
          : "not set up";
  const models =
    p.local && p.models.length > 0
      ? s.dim(
          `  ${p.models
            .map((m) => m.id)
            .slice(0, 4)
            .join(", ")}${p.models.length > 4 ? ", …" : ""}`,
        )
      : "";
  const where = p.local && p.baseUrl ? s.dim(`  ${p.baseUrl}`) : "";
  return `${p.available ? s.bold(p.label.padEnd(26)) : s.dim(p.label.padEnd(26))} ${p.available ? state : s.dim(state)}${where}${models}\n`;
}

async function configCommand(runtime: Runtime, args: string[]): Promise<number> {
  const [sub = "get", key, ...value] = args;
  if (sub === "get") {
    const shown = key ? getSetting(runtime.getConfig(), key) : runtime.getConfig();
    if (shown === undefined) throw new ConfigError(`"${key}" isn't a setting.`, "Run: sotto config get");
    process.stdout.write(`${typeof shown === "string" ? shown : JSON.stringify(shown, null, 2)}\n`);
    return 0;
  }
  if (sub === "set") {
    if (!key || value.length === 0)
      throw new ConfigError("Give a setting and a value.", "Example: sotto config set learn true");
    const next = await runtime.setConfig(settingPatch(runtime.getConfig(), key, value.join(" ")));
    process.stdout.write(`${key} = ${JSON.stringify(getSetting(next, key))}\n`);
    return 0;
  }
  if (sub === "path") {
    process.stdout.write(`${configPath()}\n`);
    return 0;
  }
  throw new ConfigError(
    `Unknown command "config ${sub}".`,
    "Use: sotto config get [key] | set <key> <value> | path",
  );
}

async function cloudCommand(runtime: Runtime, args: string[], json: boolean): Promise<number> {
  const [sub = "status"] = args;
  const s = styleFor(process.stderr);
  if (sub === "trial") {
    const { apiKey, account } = await runtime.cloudTrial();
    process.stdout.write(json ? `${JSON.stringify({ apiKey, account }, null, 2)}\n` : `${apiKey}\n`);
    const { compiles, transcriptions } = account.usage;
    const quota =
      compiles.limit === null
        ? "Pro"
        : `${compiles.limit} compiles and ${transcriptions.limit ?? "unlimited"} transcriptions a week`;
    process.stderr.write(
      `${s.bold(`Sotto Cloud key for this machine (${quota}).`)}\n` +
        `Sotto never saves keys: add export SOTTO_CLOUD_KEY=<the key above> to your shell profile.\n` +
        `${s.dim("Running this again replaces the key; your usage carries over.")}\n`,
    );
    return 0;
  }
  if (sub === "status") {
    const account = await runtime.cloudAccount();
    if (json) {
      process.stdout.write(`${JSON.stringify(account, null, 2)}\n`);
      return 0;
    }
    const o = styleFor(process.stdout);
    const usage = (u: { used: number; limit: number | null }) =>
      u.limit === null ? `${u.used} this week` : `${u.used} of ${u.limit} this week`;
    const lines: [string, string][] = [
      ["plan", account.plan === "pro" ? "Pro" : "Free"],
      ["compiles", usage(account.usage.compiles)],
      ["transcriptions", usage(account.usage.transcriptions)],
      ["resets", formatDate(account.usage.resetsAt)],
      ["devices", `${account.devices.length} of ${account.deviceLimit}`],
    ];
    if (account.usage.fairUsePerDay)
      lines.push(["fair use", `${account.usage.fairUsePerDay} requests a day`]);
    if (account.subscription) {
      const end = account.subscription.currentPeriodEnd;
      lines.push([
        "subscription",
        `${account.subscription.status}${end ? `, until ${formatDate(end)}` : ""}`,
      ]);
    }
    for (const [label, value] of lines) process.stdout.write(`${o.dim(label.padEnd(15))} ${value}\n`);
    return 0;
  }
  throw new ConfigError(`Unknown command "cloud ${sub}".`, "Use: sotto cloud trial | status");
}

function formatDate(iso: string): string {
  const date = new Date(iso);
  return Number.isNaN(date.getTime())
    ? iso
    : date.toLocaleString("en-GB", {
        weekday: "short",
        day: "numeric",
        month: "short",
        hour: "2-digit",
        minute: "2-digit",
        timeZone: "UTC",
        timeZoneName: "short",
      });
}

if (import.meta.main) {
  main(process.argv.slice(2)).then(
    (code) => process.exit(code),
    (error: unknown) => {
      const problem = describe(error);
      const s = styleFor(process.stderr);
      process.stderr.write(`${s.bold(problem.message)}\n${problem.hint}\n`);
      if (process.env.SOTTO_DEBUG && error instanceof Error) process.stderr.write(`${error.stack}\n`);
      process.exit(problem.kind === "cancelled" ? 130 : 1);
    },
  );
}
