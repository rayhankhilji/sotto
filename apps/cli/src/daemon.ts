import type {
  AppContext,
  CompiledPrompt,
  CompileRequest,
  CompileResult,
  DaemonMethod,
  DaemonNotifications,
  ProviderKind,
  Result,
  Target,
} from "@sotto/contracts";
import { isProviderKind } from "@sotto/providers";
import { describe } from "./errors.ts";
import type { Runtime } from "./runtime.ts";
import { VERSION } from "./version.ts";

/**
 * `sotto daemon`: newline-delimited JSON-RPC 2.0 over stdio (packages/contracts/src/rpc.ts).
 * One JSON object per line. Requests run concurrently; responses can arrive out of order.
 * stdout carries protocol only; logs go to stderr. A bad line gets an error reply, never a crash.
 */

export const ERRORS = {
  parse: -32700,
  invalidRequest: -32600,
  methodNotFound: -32601,
  invalidParams: -32602,
  internal: -32603,
  /** A provider failed: data.kind is auth | rate_limit | unreachable | bad_output | config. */
  provider: -32001,
  /** The compiler refused: data.kind is empty_utterance | intent_invalid | model_failed. */
  compile: -32002,
  /** compile.cancel (or shutdown) stopped the request. */
  cancelled: -32003,
  /** compile.retarget for a requestId the daemon doesn't hold (or that ended in a question). */
  unknownRequest: -32004,
  /** Settings were invalid. */
  config: -32005,
} as const;

type Id = string | number | null;

class RpcError extends Error {
  constructor(
    readonly code: number,
    message: string,
    readonly data?: { kind: string; hint: string },
  ) {
    super(message);
  }
}

interface Held {
  request: CompileRequest;
  result: CompileResult;
}

/** Results kept for compile.retarget. The app only retargets the card on screen, so a few suffice. */
const HELD_MAX = 32;

export interface DaemonIO {
  /** Raw bytes from the client (stdin). */
  input: AsyncIterable<Uint8Array>;
  /** Write one complete line (no trailing newline needed). */
  write: (line: string) => void;
  log?: (message: string) => void;
}

export async function serveDaemon(runtime: Runtime, io: DaemonIO): Promise<void> {
  const log = io.log ?? ((m: string) => process.stderr.write(`[sotto daemon] ${m}\n`));
  const running = new Map<string, AbortController>();
  const held = new Map<string, Held>();
  const pending = new Set<Promise<void>>();

  const send = (message: object) => io.write(JSON.stringify(message));
  const notify = <N extends keyof DaemonNotifications>(method: N, params: DaemonNotifications[N]) =>
    send({ jsonrpc: "2.0", method, params });

  const hold = (requestId: string, entry: Held) => {
    held.delete(requestId);
    held.set(requestId, entry);
    while (held.size > HELD_MAX) {
      const oldest = held.keys().next().value;
      if (oldest === undefined) break;
      held.delete(oldest);
    }
  };

  // usage.* needs apps/usage, which only the Rust engine links, and prompt.suggest needs the engine's prompt
  // writer; here those methods are method-not-found.
  const handlers: {
    [M in Exclude<DaemonMethod, `usage.${string}` | "prompt.suggest">]: (
      params: Record<string, unknown>,
    ) => Promise<Result<M>>;
  } = {
    "sotto.hello": async () => ({ version: VERSION, protocol: 1 }),

    "context.gather": async (p) => {
      return runtime.gatherContext({ cwd: optionalString(p, "cwd"), app: optionalApp(p.app) });
    },

    "compile.run": async (p) => {
      const requestId = requiredString(p, "requestId");
      const { requestId: _drop, ...rest } = p;
      const request = compileRequest(rest);
      if (running.has(requestId)) {
        throw new RpcError(
          ERRORS.invalidParams,
          `A compile with requestId "${requestId}" is already running.`,
        );
      }
      const controller = new AbortController();
      running.set(requestId, controller);
      try {
        const { result } = await runtime.compile(request, {
          signal: controller.signal,
          onStage: (stage, detail) =>
            notify("compile.progress", detail ? { requestId, stage, detail } : { requestId, stage }),
        });
        if (controller.signal.aborted) throw new RpcError(ERRORS.cancelled, "Cancelled.");
        hold(requestId, { request, result });
        notify("compile.progress", { requestId, stage: "done" });
        return result;
      } catch (error) {
        if (controller.signal.aborted) {
          throw new RpcError(ERRORS.cancelled, "Cancelled.", {
            kind: "cancelled",
            hint: "Speak again when ready.",
          });
        }
        throw error;
      } finally {
        running.delete(requestId);
      }
    },

    "compile.cancel": async (p) => {
      const controller = running.get(requiredString(p, "requestId"));
      controller?.abort();
      return { cancelled: controller !== undefined };
    },

    "compile.retarget": async (p) => {
      const requestId = requiredString(p, "requestId");
      const target = parseTarget(p.target);
      const entry = held.get(requestId) ?? restored(p.restore);
      if (entry?.result.kind !== "prompt") {
        throw new RpcError(
          ERRORS.unknownRequest,
          entry
            ? "That request ended in a question, so there's no prompt to retarget."
            : `No compiled prompt for requestId "${requestId}".`,
          { kind: "unknown_request", hint: "Run compile.run first, then retarget its requestId." },
        );
      }
      const request = { ...entry.request, target };
      const result: CompiledPrompt = await runtime.retarget(entry.result, request);
      hold(requestId, { request, result });
      return result;
    },

    "transcribe.run": async (p) => {
      const audioBase64 = requiredString(p, "audioBase64");
      const provider = optionalString(p, "provider");
      if (provider !== undefined && !isProviderKind(provider)) {
        throw new RpcError(ERRORS.invalidParams, `Unknown provider "${provider}".`);
      }
      return runtime.transcribe({
        audio: decodeBase64(audioBase64),
        mimeType: requiredString(p, "mimeType"),
        provider: provider as ProviderKind | undefined,
        prompt: optionalString(p, "prompt"),
        language: optionalString(p, "language"),
      });
    },

    // params.target is accepted for the contract; which model compiles doesn't depend on the agent today.
    "provider.warm": async () => runtime.warm(),
    "providers.list": async () => runtime.providers(),
    "providers.detectLocal": async () => runtime.detect(true),

    "providers.test": async (p) => {
      const kind = requiredString(p, "kind");
      if (!isProviderKind(kind)) throw new RpcError(ERRORS.invalidParams, `Unknown provider "${kind}".`);
      return runtime.testProvider(kind, optionalString(p, "model") ?? "");
    },

    "config.setSecrets": async (p) => {
      const secrets = p.secrets;
      if (!secrets || typeof secrets !== "object" || Array.isArray(secrets)) {
        throw new RpcError(ERRORS.invalidParams, "secrets must be an object of provider → key.");
      }
      const clean: Partial<Record<ProviderKind, string>> = {};
      for (const [kind, value] of Object.entries(secrets)) {
        if (!isProviderKind(kind) || typeof value !== "string") {
          throw new RpcError(ERRORS.invalidParams, `secrets.${kind} must be a string for a known provider.`);
        }
        clean[kind] = value;
      }
      runtime.setSecrets(clean);
      return { ok: true };
    },

    "config.get": async () => runtime.getConfig(),

    "lexicon.list": async (p) =>
      runtime.lexiconList({
        field: optionalString(p, "field"),
        query: optionalString(p, "query"),
        offset: optionalCount(p, "offset"),
        limit: optionalCount(p, "limit"),
        cwd: optionalString(p, "cwd"),
      }),

    "lexicon.setUserTerms": async (p) => {
      if (!Array.isArray(p.terms))
        throw new RpcError(ERRORS.invalidParams, "terms must be a list of { term, definition? }.");
      return { terms: await runtime.setUserTerms(p.terms) };
    },

    "account.usage": async () => runtime.accountUsage(),

    "config.set": async (p) => {
      if (!p.patch || typeof p.patch !== "object")
        throw new RpcError(ERRORS.invalidParams, "patch must be an object.");
      return runtime.setConfig(p.patch as Record<string, unknown>);
    },
  };

  const handle = async (line: string): Promise<void> => {
    let message: unknown;
    try {
      message = JSON.parse(line);
    } catch {
      send({
        jsonrpc: "2.0",
        id: null,
        error: { code: ERRORS.parse, message: "That line isn't valid JSON." },
      });
      return;
    }
    if (!message || typeof message !== "object" || Array.isArray(message)) {
      send({
        jsonrpc: "2.0",
        id: null,
        error: { code: ERRORS.invalidRequest, message: "Send one JSON-RPC object per line." },
      });
      return;
    }
    const { id: rawId, method, params } = message as { id?: unknown; method?: unknown; params?: unknown };
    const hasId = rawId !== undefined;
    const id: Id = typeof rawId === "string" || typeof rawId === "number" ? rawId : null;
    const reply = (body: object) => {
      // Notifications (no id) get no reply, per JSON-RPC 2.0.
      if (hasId) send({ jsonrpc: "2.0", id, ...body });
    };
    if ((message as { jsonrpc?: unknown }).jsonrpc !== "2.0" || typeof method !== "string") {
      const error = { code: ERRORS.invalidRequest, message: 'Requests need "jsonrpc": "2.0" and a method.' };
      send({ jsonrpc: "2.0", id, error });
      return;
    }
    const handler = Object.hasOwn(handlers, method) ? handlers[method as keyof typeof handlers] : undefined;
    if (!handler) {
      reply({ error: { code: ERRORS.methodNotFound, message: `Unknown method "${method}".` } });
      return;
    }
    if (params !== undefined && (typeof params !== "object" || params === null || Array.isArray(params))) {
      reply({ error: { code: ERRORS.invalidParams, message: "params must be an object." } });
      return;
    }
    try {
      const result = await handler((params ?? {}) as Record<string, unknown>);
      reply({ result });
    } catch (error) {
      reply({ error: toRpcError(error) });
      if (!(error instanceof RpcError)) log(`${method} failed: ${describe(error).message}`);
    }
  };

  let buffer = "";
  const decoder = new TextDecoder();
  const dispatch = (line: string) => {
    if (!line.trim()) return;
    const task = handle(line).catch((error: unknown) => log(`unexpected: ${String(error)}`));
    pending.add(task);
    task.finally(() => pending.delete(task));
  };
  for await (const chunk of io.input) {
    buffer += decoder.decode(chunk, { stream: true });
    let newline = buffer.indexOf("\n");
    while (newline !== -1) {
      dispatch(buffer.slice(0, newline));
      buffer = buffer.slice(newline + 1);
      newline = buffer.indexOf("\n");
    }
  }
  dispatch(buffer + decoder.decode());
  // The client closed stdin: stop work nobody will read, then let replies already computed go out.
  for (const controller of running.values()) controller.abort();
  await Promise.allSettled([...pending]);
}

export function toRpcError(error: unknown): { code: number; message: string; data?: object } {
  if (error instanceof RpcError) {
    return error.data
      ? { code: error.code, message: error.message, data: error.data }
      : { code: error.code, message: error.message };
  }
  const problem = describe(error);
  const code =
    problem.kind === "cancelled"
      ? ERRORS.cancelled
      : problem.kind === "config" && error instanceof Error && error.name === "ConfigError"
        ? ERRORS.config
        : ["auth", "rate_limit", "unreachable", "bad_output", "config"].includes(problem.kind)
          ? ERRORS.provider
          : ["empty_utterance", "intent_invalid", "model_failed"].includes(problem.kind)
            ? ERRORS.compile
            : ERRORS.internal;
  const data = {
    kind: problem.kind,
    hint: problem.hint,
    ...(problem.provider ? { provider: problem.provider } : {}),
  };
  return { code, message: problem.message, data };
}

// ── Param parsing: the app is trusted, but a malformed call must fail clearly ──

function requiredString(p: Record<string, unknown>, key: string): string {
  const value = p[key];
  if (typeof value !== "string" || !value)
    throw new RpcError(ERRORS.invalidParams, `${key} must be a non-empty string.`);
  return value;
}

function optionalString(p: Record<string, unknown>, key: string): string | undefined {
  const value = p[key];
  if (value === undefined || value === null) return undefined;
  if (typeof value !== "string") throw new RpcError(ERRORS.invalidParams, `${key} must be a string.`);
  return value;
}

function optionalCount(p: Record<string, unknown>, key: string): number | undefined {
  const value = p[key];
  if (value === undefined || value === null) return undefined;
  if (typeof value !== "number" || !Number.isInteger(value) || value < 0)
    throw new RpcError(ERRORS.invalidParams, `${key} must be a whole number ≥ 0.`);
  return value;
}

const AGENTS = ["claude-code", "codex", "cursor", "gemini-cli", "other"];

function optionalApp(value: unknown): AppContext | undefined {
  if (value === undefined || value === null) return undefined;
  if (typeof value !== "object" || Array.isArray(value))
    throw new RpcError(ERRORS.invalidParams, "app must be an object.");
  const { bundleId, name, agent } = value as Record<string, unknown>;
  const app: AppContext = {};
  if (typeof bundleId === "string") app.bundleId = bundleId;
  if (typeof name === "string") app.name = name;
  if (typeof agent === "string" && AGENTS.includes(agent)) app.agent = agent as AppContext["agent"] & string;
  return app;
}

function parseTarget(value: unknown): Target {
  if (!value || typeof value !== "object")
    throw new RpcError(ERRORS.invalidParams, "target must be { agent, model? }.");
  const { agent, model } = value as Record<string, unknown>;
  if (typeof agent !== "string" || !AGENTS.includes(agent)) {
    throw new RpcError(ERRORS.invalidParams, `target.agent must be one of ${AGENTS.join(", ")}.`);
  }
  const target: Target = { agent: agent as Target["agent"] };
  if (typeof model === "string" && model) target.model = model;
  return target;
}

/**
 * A prompt the client kept (history) and hands back so it can be retargeted after a daemon restart.
 * Only the shape retarget reads is checked; the content came from this daemon in the first place.
 */
function restored(raw: unknown): Held | undefined {
  if (raw === undefined) return undefined;
  if (!raw || typeof raw !== "object") throw new RpcError(ERRORS.invalidParams, "restore must be an object.");
  const { request, result } = raw as { request?: unknown; result?: unknown };
  if (!request || typeof request !== "object") {
    throw new RpcError(ERRORS.invalidParams, "restore.request must be the CompileRequest that was compiled.");
  }
  const r = result as Partial<CompiledPrompt> | undefined;
  if (
    r?.kind !== "prompt" ||
    typeof r.prompt !== "string" ||
    typeof r.profile !== "string" ||
    !r.intent ||
    typeof r.intent !== "object" ||
    !Array.isArray(r.terms)
  ) {
    throw new RpcError(
      ERRORS.invalidParams,
      "restore.result must be the compiled prompt compile.run returned.",
    );
  }
  return { request: compileRequest(request as Record<string, unknown>), result: r as CompiledPrompt };
}

function compileRequest(p: Record<string, unknown>): CompileRequest {
  if (typeof p.utterance !== "string")
    throw new RpcError(ERRORS.invalidParams, "utterance must be a string.");
  if (!p.context || typeof p.context !== "object") {
    throw new RpcError(ERRORS.invalidParams, "context must be a ContextPack (call context.gather first).");
  }
  const request: CompileRequest = {
    utterance: p.utterance,
    target: parseTarget(p.target),
    // The pack comes from our own context.gather, round-tripped through the app.
    context: p.context as CompileRequest["context"],
  };
  if (p.mode !== undefined) {
    if (p.mode !== "compile" && p.mode !== "followup" && p.mode !== "verbatim") {
      throw new RpcError(ERRORS.invalidParams, "mode must be compile, followup or verbatim.");
    }
    request.mode = p.mode;
  }
  if (typeof p.learn === "boolean") request.learn = p.learn;
  if (p.answers !== undefined) {
    if (
      !p.answers ||
      typeof p.answers !== "object" ||
      !Object.values(p.answers).every((v) => typeof v === "string")
    ) {
      throw new RpcError(ERRORS.invalidParams, "answers must map question ids to strings.");
    }
    request.answers = p.answers as Record<string, string>;
  }
  return request;
}

function decodeBase64(value: string): Uint8Array {
  const bytes = Buffer.from(value, "base64");
  if (bytes.length === 0) throw new RpcError(ERRORS.invalidParams, "audioBase64 is empty or not base64.");
  return new Uint8Array(bytes);
}
