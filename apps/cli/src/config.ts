import { mkdir, rename, writeFile } from "node:fs/promises";
import { homedir } from "node:os";
import { dirname, join } from "node:path";
import type { AgentKind, AgentPrefs, ProviderKind, SottoConfig, Target } from "@sotto/contracts";
import { isProviderKind } from "@sotto/providers";

/** SottoConfig as loaded: `endpoints` is always present (empty when nothing is overridden). */
export type LocalConfig = SottoConfig & Required<Pick<SottoConfig, "endpoints">>;

export const DEFAULT_CONFIG: LocalConfig = {
  compileModel: "auto",
  providerOrder: [],
  learn: false,
  vocabulary: "upgrade",
  defaultTarget: { agent: "claude-code" },
  readSessions: true,
  readGitHub: true,
  endpoints: {},
};

const AGENTS: readonly AgentKind[] = ["claude-code", "codex", "cursor", "gemini-cli", "other"];

export function configPath(env: Record<string, string | undefined> = process.env): string {
  if (env.SOTTO_CONFIG_DIR) return join(env.SOTTO_CONFIG_DIR, "config.json");
  const base = env.XDG_CONFIG_HOME || join(homedir(), ".config");
  return join(base, "sotto", "config.json");
}

export class ConfigError extends Error {
  override readonly name = "ConfigError";
  constructor(
    message: string,
    readonly hint: string,
  ) {
    super(message);
  }
}

/** Missing file → defaults. A broken file is an error with the path, not a silent reset. */
export async function loadConfig(path = configPath()): Promise<LocalConfig> {
  const file = Bun.file(path);
  if (!(await file.exists())) return structuredClone(DEFAULT_CONFIG);
  let raw: unknown;
  try {
    raw = JSON.parse(await file.text());
  } catch {
    throw new ConfigError(`${path} isn't valid JSON.`, "Fix the file, or delete it to start from defaults.");
  }
  return applyPatch(structuredClone(DEFAULT_CONFIG), raw, path);
}

/** Atomic write (temp file + rename) so a crash never leaves half a config. */
export async function saveConfig(config: LocalConfig, path = configPath()): Promise<void> {
  await mkdir(dirname(path), { recursive: true });
  const temp = `${path}.${process.pid}.tmp`;
  await writeFile(temp, `${JSON.stringify(config, null, 2)}\n`);
  await rename(temp, path);
}

/** Validate an untrusted partial config field by field; unknown keys are rejected so typos surface. */
export function applyPatch(base: LocalConfig, patch: unknown, source = "config"): LocalConfig {
  if (!patch || typeof patch !== "object" || Array.isArray(patch)) {
    throw new ConfigError(`${source} must be a JSON object.`, 'Example: {"compileModel": "auto"}');
  }
  const next: LocalConfig = { ...base, endpoints: { ...base.endpoints } };
  for (const [key, value] of Object.entries(patch)) {
    const bad = (expected: string) =>
      new ConfigError(`${source}: ${key} must be ${expected}.`, `Got ${JSON.stringify(value)}.`);
    switch (key) {
      case "compileModel": {
        if (typeof value !== "string" || !value.trim()) throw bad('"auto" or "<provider>/<model>"');
        const provider = value.split("/")[0] ?? "";
        if (value !== "auto" && !isProviderKind(provider)) throw bad('"auto" or "<provider>/<model>"');
        next.compileModel = value.trim();
        break;
      }
      case "providerOrder":
        if (!Array.isArray(value) || !value.every((v) => typeof v === "string" && isProviderKind(v))) {
          throw bad("a list of provider names");
        }
        next.providerOrder = value as ProviderKind[];
        break;
      case "learn":
      case "readSessions":
      case "readGitHub":
        if (typeof value !== "boolean") throw bad("true or false");
        next[key] = value;
        break;
      case "vocabulary":
        if (value !== "upgrade" && value !== "keep") throw bad('"upgrade" or "keep"');
        next.vocabulary = value;
        break;
      case "defaultTarget":
        next.defaultTarget = parseTarget(value, bad);
        break;
      case "endpoints": {
        if (!value || typeof value !== "object" || Array.isArray(value))
          throw bad("an object of provider → URL");
        for (const [kind, url] of Object.entries(value)) {
          if (!isProviderKind(kind)) throw bad(`keyed by provider names (${kind} isn't one)`);
          if (url === null || url === "") {
            delete next.endpoints[kind];
            continue;
          }
          if (typeof url !== "string" || !/^https?:\/\/[^\s]+$/.test(url)) throw bad("http(s) URLs");
          next.endpoints[kind] = url.replace(/\/+$/, "");
        }
        break;
      }
      case "agents":
        next.agents = parseAgents(base.agents, value, bad);
        if (Object.keys(next.agents).length === 0) delete next.agents;
        break;
      case "usage": {
        const shape = "an object like { claudeLimitsCheck: true | false }";
        if (value !== null && (typeof value !== "object" || Array.isArray(value))) throw bad(shape);
        let check = value === null ? undefined : base.usage?.claudeLimitsCheck;
        for (const [field, v] of Object.entries(value ?? {})) {
          if (field !== "claudeLimitsCheck") throw bad(`${shape}; usage.${field} isn't a setting`);
          if (v !== null && typeof v !== "boolean")
            throw bad(`${shape}; usage.claudeLimitsCheck must be true or false`);
          check = v ?? undefined;
        }
        if (check === undefined) delete next.usage;
        else next.usage = { claudeLimitsCheck: check };
        break;
      }
      default:
        throw new ConfigError(
          `${source}: unknown setting "${key}".`,
          "Settings: compileModel, providerOrder, learn, vocabulary, defaultTarget, readSessions, readGitHub, endpoints, agents, usage.",
        );
    }
  }
  return next;
}

const PREF_FLAGS = ["askQuestion", "doneWhen", "keepVerbatim"] as const;

/**
 * Per-agent prompt preferences, merged into what is set: `{ codex: { doneWhen: false } }` changes one
 * flag, a null field clears it back to the default, a null agent clears all of that agent's.
 */
function parseAgents(
  base: SottoConfig["agents"],
  value: unknown,
  bad: (expected: string) => ConfigError,
): NonNullable<SottoConfig["agents"]> {
  const shape = `an object of agent → { ${PREF_FLAGS.join(", ")}: true | false, model: string }`;
  if (!value || typeof value !== "object" || Array.isArray(value)) throw bad(shape);
  const next: NonNullable<SottoConfig["agents"]> = {};
  for (const [agent, prefs] of Object.entries(base ?? {})) next[agent as AgentKind] = { ...prefs };
  for (const [agent, patch] of Object.entries(value)) {
    if (!isAgentKind(agent)) throw bad(`keyed by agents: ${AGENTS.join(", ")} (${agent} isn't one)`);
    if (patch === null) {
      delete next[agent];
      continue;
    }
    if (typeof patch !== "object" || Array.isArray(patch)) throw bad(shape);
    const prefs: AgentPrefs = { ...next[agent] };
    for (const [field, v] of Object.entries(patch)) {
      if (v === null) {
        delete prefs[field as keyof AgentPrefs];
      } else if ((PREF_FLAGS as readonly string[]).includes(field)) {
        if (typeof v !== "boolean") throw bad(`${shape}; ${agent}.${field} must be true or false`);
        prefs[field as (typeof PREF_FLAGS)[number]] = v;
      } else if (field === "model") {
        if (typeof v !== "string") throw bad(`${shape}; ${agent}.model must be a string`);
        if (v.trim()) prefs.model = v.trim();
        else delete prefs.model;
      } else {
        throw bad(`${shape}; ${agent}.${field} isn't a preference`);
      }
    }
    if (Object.keys(prefs).length) next[agent] = prefs;
    else delete next[agent];
  }
  return next;
}

function parseTarget(value: unknown, bad: (expected: string) => ConfigError): Target {
  if (typeof value === "string") value = { agent: value };
  if (!value || typeof value !== "object") throw bad(`{ "agent": ${AGENTS.join(" | ")} }`);
  const { agent, model } = value as { agent?: unknown; model?: unknown };
  if (typeof agent !== "string" || !AGENTS.includes(agent as AgentKind))
    throw bad(`an agent: ${AGENTS.join(", ")}`);
  const target: Target = { agent: agent as AgentKind };
  if (typeof model === "string" && model) target.model = model;
  return target;
}

export function isAgentKind(value: string): value is AgentKind {
  return AGENTS.includes(value as AgentKind);
}

/** Read one setting by dotted path ("endpoints.ollama", "defaultTarget.agent"). */
export function getSetting(config: LocalConfig, path: string): unknown {
  let value: unknown = config;
  for (const part of path.split(".")) {
    if (!value || typeof value !== "object") return undefined;
    value = (value as Record<string, unknown>)[part];
  }
  return value;
}

/**
 * Turn `sotto config set <path> <value>` into a patch. Values parse as JSON when they can
 * (true, ["ollama"], {"agent":"codex"}), else stay strings; lists also accept "a,b".
 */
export function settingPatch(config: LocalConfig, path: string, raw: string): Record<string, unknown> {
  let value: unknown = raw;
  try {
    value = JSON.parse(raw);
  } catch {
    if (path === "providerOrder")
      value = raw
        .split(",")
        .map((s) => s.trim())
        .filter(Boolean);
  }
  const [head, ...rest] = path.split(".");
  if (!head) throw new ConfigError("Name a setting.", "Example: sotto config set compileModel auto");
  if (rest.length === 0) return { [head]: value };
  if (head === "endpoints" && rest.length === 1) return { endpoints: { [rest.join(".")]: value } };
  if (head === "usage" && rest.length === 1) return { usage: { [rest[0] ?? ""]: value } };
  if (head === "agents" && (rest.length === 1 || rest.length === 2)) {
    const [agent = "", field] = rest;
    return { agents: { [agent]: field ? { [field]: value } : value } };
  }
  if (head === "defaultTarget" && rest.length === 1) {
    return { defaultTarget: { ...config.defaultTarget, [rest[0] ?? ""]: value } };
  }
  throw new ConfigError(`"${path}" isn't a setting.`, "Run: sotto config get");
}
