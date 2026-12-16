import { dirname } from "node:path";
import { gather, projectNames } from "@sotto/context";
import type {
  AppContext,
  CompiledPrompt,
  CompileRequest,
  CompileResult,
  LLM,
  ProviderInfo,
  ProviderKind,
  Result,
  SottoConfig,
  UserTerm,
} from "@sotto/contracts";
import { builtinLexicons, compile, type Lexicon, type LexiconEntry, retarget, retrieve } from "@sotto/core";
import {
  type CloudAccount,
  checkModel,
  cloudAccount,
  cloudTrial,
  createLLM,
  detectLocal,
  type Endpoints,
  type Fetch,
  isTranscribeKind,
  listProviders,
  PROVIDERS,
  ProviderError,
  type ProviderTarget,
  pickAuto,
  resolveEndpoints,
  resolveSecrets,
  resolveTarget,
  type Secrets,
  TRANSCRIBE_KINDS,
  transcribe,
  warmTarget,
  withFallback,
} from "@sotto/providers";
import { applyPatch, configPath, type LocalConfig, loadConfig, saveConfig } from "./config.ts";
import { deviceId } from "./device.ts";
import { cleanTerms, loadTerms, saveTerms, termsPath } from "./terms.ts";

export interface RuntimeOptions {
  configPath?: string;
  env?: Record<string, string | undefined>;
  fetch?: Fetch;
}

export type Stage = "lexicon" | "intent" | "question" | "render" | "fidelity";

/** Local servers come and go; re-probe at most this often unless asked. */
const DETECT_TTL_MS = 15_000;
/** A warmed connection stays open far longer than this (keep-alive); a key-down within it needn't re-check. */
const WARM_TTL_MS = 20_000;
/** lexicon.list paging. */
const LIST_DEFAULT = 50;
const LIST_MAX = 200;

/**
 * Everything the CLI, daemon and MCP server share: config, secrets held in memory, provider
 * resolution, context gathering and the compiler. IO lives here; the commands only present it.
 */
export async function createRuntime(options: RuntimeOptions = {}) {
  const env = options.env ?? process.env;
  const path = options.configPath ?? configPath(env);
  let config = await loadConfig(path);
  let secretOverrides: Secrets = {};
  let localCache: { at: number; providers: ProviderInfo[] } | undefined;
  // Validated on first use, not at startup: the daemon answers sotto.hello before it needs them.
  const lexicons = (): Lexicon[] => builtinLexicons();
  const termsFile = termsPath(path);
  // Read on first compile or lexicon call; the app's window writes them through setUserTerms.
  let userTerms: Promise<UserTerm[]> | undefined;
  const terms = (): Promise<UserTerm[]> => {
    userTerms ??= loadTerms(termsFile).catch((error: unknown) => {
      userTerms = undefined;
      throw error;
    });
    return userTerms;
  };
  const llmOptions = options.fetch ? { fetch: options.fetch } : {};

  const secrets = () => resolveSecrets(env, secretOverrides);
  const endpoints = (): Endpoints => resolveEndpoints(env, config.endpoints);
  const cloudOptions = () => ({
    baseUrl: endpoints()["sotto-cloud"] ?? PROVIDERS["sotto-cloud"].baseUrl,
    ...llmOptions,
  });

  async function detect(fresh = false): Promise<ProviderInfo[]> {
    if (!fresh && localCache && Date.now() - localCache.at < DETECT_TTL_MS) return localCache.providers;
    const providers = await detectLocal({
      endpoints: endpoints(),
      ...(options.fetch ? { fetch: options.fetch } : {}),
    });
    localCache = { at: Date.now(), providers };
    return providers;
  }

  async function providers(): Promise<ProviderInfo[]> {
    return listProviders({ secrets: secrets(), endpoints: endpoints(), local: await detect() });
  }

  /** The model that compiles: an explicit "<provider>/<model>", else the configured one, else auto. */
  async function resolveLLM(model?: string): Promise<{ llm: LLM; target: ProviderTarget }> {
    const compileModel = model?.trim() || config.compileModel;
    // Only probe localhost when the choice depends on it.
    const needsLocal =
      compileModel === "auto" || PROVIDERS[compileModel.split("/")[0] as ProviderKind]?.local;
    const target = resolveTarget({
      compileModel,
      providerOrder: config.providerOrder,
      secrets: secrets(),
      endpoints: endpoints(),
      providers: listProviders({
        secrets: secrets(),
        endpoints: endpoints(),
        local: needsLocal ? await detect() : [],
      }),
    });
    return { llm: createLLM(target, llmOptions), target };
  }

  /**
   * The compile model, plus one fallback for outages when the user has set up another provider: the next
   * ready one in the auto order, from what is already known (no extra probing on the critical path).
   * resolveTarget gives it a key only for the address that key was configured for.
   */
  async function compileLLM(model?: string): Promise<LLM> {
    const { llm, target } = await resolveLLM(model);
    const ready = listProviders({
      secrets: secrets(),
      endpoints: endpoints(),
      local: localCache?.providers ?? [],
    }).filter((p) => p.available && p.kind !== target.kind);
    const next = pickAuto({ providerOrder: config.providerOrder }, ready);
    if (!next) return llm;
    const fallback = resolveTarget({
      compileModel: next.kind,
      providerOrder: config.providerOrder,
      secrets: secrets(),
      endpoints: endpoints(),
      providers: ready,
    });
    return withFallback(llm, createLLM(fallback, llmOptions));
  }

  /** The last provider.warm: repeated key-downs inside WARM_TTL_MS reuse it instead of touching the network. */
  let warming: { key: string; at: number; done: Promise<boolean> } | undefined;
  let primed = false;

  return {
    getConfig(): LocalConfig {
      return structuredClone(config);
    },

    async setConfig(patch: Partial<SottoConfig> | Record<string, unknown>): Promise<LocalConfig> {
      const next = applyPatch(config, patch, "config.set");
      await saveConfig(next, path);
      config = next;
      localCache = undefined;
      return structuredClone(config);
    },

    /** Keys from the app's Keychain. Memory only; an empty string removes one. */
    setSecrets(update: Partial<Record<ProviderKind, string>>): void {
      const next = { ...secretOverrides };
      for (const [kind, value] of Object.entries(update) as [ProviderKind, string | undefined][]) {
        if (value) next[kind] = value;
        else delete next[kind];
      }
      secretOverrides = next;
    },

    detect,
    providers,
    resolveLLM,

    /**
     * provider.warm: resolve the model the next compile will use and open its connection (or load the
     * local model) while the user is still talking. Never spends tokens, never throws; idempotent.
     */
    async warm(): Promise<{ warmed: boolean; ms: number }> {
      const started = performance.now();
      const ms = () => Math.round(performance.now() - started);
      if (!primed) {
        // The first retrieval in a process pays lexicon validation and JIT (~15 ms); pay it now, not mid-compile.
        retrieve("make the light bounce around the room", { gatheredAt: "" }, lexicons());
        primed = true;
      }
      let target: ProviderTarget;
      try {
        ({ target } = await resolveLLM());
      } catch {
        // Nothing usable is configured: there is nothing to warm, and the compile will say what to set.
        return { warmed: false, ms: ms() };
      }
      const key = `${target.kind} ${target.baseUrl ?? ""} ${target.model}`;
      if (!warming || warming.key !== key || Date.now() - warming.at > WARM_TTL_MS) {
        warming = { key, at: Date.now(), done: warmTarget(target, llmOptions) };
      }
      return { warmed: await warming.done, ms: ms() };
    },

    async testProvider(
      kind: ProviderKind,
      model: string,
    ): Promise<{ ok: boolean; ms: number; error?: string }> {
      try {
        const { llm } = await resolveLLM(model ? `${kind}/${model}` : kind);
        return await checkModel(llm);
      } catch (error) {
        const message = error instanceof ProviderError ? `${error.message} ${error.hint}` : String(error);
        return { ok: false, ms: 0, error: message };
      }
    },

    gatherContext(input: { cwd?: string | undefined; app?: AppContext | undefined; selection?: string }) {
      return gather({ ...input, config, env });
    },

    async compile(
      request: CompileRequest,
      run: {
        model?: string | undefined;
        signal?: AbortSignal;
        onStage?: (stage: Stage, detail?: string) => void;
      } = {},
    ): Promise<{ result: CompileResult; model: string }> {
      const llm = await compileLLM(run.model);
      const withLearn: CompileRequest =
        request.learn === undefined ? { ...request, learn: config.learn } : request;
      const prefs = config.agents?.[request.target.agent];
      const result = await compile(withLearn, {
        llm,
        lexicons: lexicons(),
        userTerms: await terms(),
        ...(prefs ? { prefs } : {}),
        ...(run.signal ? { signal: run.signal } : {}),
        ...(run.onStage ? { onStage: run.onStage } : {}),
      });
      return { result, model: llm.id };
    },

    /**
     * A free Sotto Cloud key for this machine. The device id lives next to the config so asking again
     * recovers the same trial account; the key itself is only held in memory (and returned).
     */
    async cloudTrial(): Promise<{ apiKey: string; account: CloudAccount }> {
      const minted = await cloudTrial(await deviceId(dirname(path)), cloudOptions());
      secretOverrides = { ...secretOverrides, "sotto-cloud": minted.apiKey };
      return minted;
    },

    cloudAccount(): Promise<CloudAccount> {
      return cloudAccount(secrets()["sotto-cloud"], cloudOptions());
    },

    /** Re-render for request.target with that agent's preferences. Zero model calls. */
    async retarget(previous: CompiledPrompt, request: CompileRequest): Promise<CompiledPrompt> {
      const prefs = config.agents?.[request.target.agent];
      return retarget(previous, request, {
        lexicons: lexicons(),
        userTerms: await terms(),
        ...(prefs ? { prefs } : {}),
      });
    },

    /** account.usage: which kind of plan compiles, and this week's numbers when it's Sotto Cloud. */
    async accountUsage(): Promise<Result<"account.usage">> {
      const { target } = await resolveLLM();
      if (target.kind !== "sotto-cloud") return { kind: PROVIDERS[target.kind].local ? "local" : "own-key" };
      const { usage } = await cloudAccount(target.apiKey, cloudOptions());
      return {
        kind: "cloud",
        compilesUsed: usage.compiles.used,
        ...(usage.compiles.limit === null ? {} : { compilesLimit: usage.compiles.limit }),
        transcriptionsUsed: usage.transcriptions.used,
        ...(usage.transcriptions.limit === null ? {} : { transcriptionsLimit: usage.transcriptions.limit }),
        resetsAt: usage.resetsAt,
      };
    },

    /** lexicon.list: the built-in fields, one page of matching entries, and the user's own terms whole. */
    async lexiconList(query: {
      field?: string | undefined;
      query?: string | undefined;
      offset?: number | undefined;
      limit?: number | undefined;
      cwd?: string | undefined;
    }): Promise<Result<"lexicon.list">> {
      const all = lexicons();
      const user = await terms();
      const pool = query.query?.trim()
        ? lookup(all, query.query, Number.POSITIVE_INFINITY)
        : all.flatMap((l) => l.entries);
      const matching = query.field ? pool.filter((e) => e.field === query.field) : pool;
      const offset = Math.max(0, Math.floor(query.offset ?? 0));
      const limit = Math.min(LIST_MAX, Math.max(1, Math.floor(query.limit ?? LIST_DEFAULT)));
      const result: Result<"lexicon.list"> = {
        fields: all.map((l) => ({ field: l.field, title: l.title, count: l.entries.length })),
        entries: matching
          .slice(offset, offset + limit)
          .map(({ id, term, field, definition, settles }) => ({ id, term, field, definition, settles })),
        total: matching.length,
        user,
      };
      if (query.cwd) {
        const have = new Set(user.map((t) => t.term.toLowerCase()));
        result.suggestions = (await projectNames(query.cwd)).filter((n) => !have.has(n.toLowerCase()));
      }
      return result;
    },

    /** lexicon.setUserTerms: replace the list, tidied; saved atomically before it takes effect. */
    async setUserTerms(raw: unknown): Promise<UserTerm[]> {
      const next = cleanTerms(raw, "lexicon.setUserTerms");
      await saveTerms(next, termsFile);
      userTerms = Promise.resolve(next);
      return next;
    },

    /** Provider speech-to-text: the named provider, else the first of Sotto Cloud / Groq / OpenAI that is set up, in the user's order. */
    async transcribe(input: {
      audio: Uint8Array;
      mimeType: string;
      provider?: ProviderKind | undefined;
      prompt?: string | undefined;
      language?: string | undefined;
      signal?: AbortSignal;
    }): Promise<{ text: string; ms: number }> {
      const keys = secrets();
      const urls = endpoints();
      const order = [...config.providerOrder, ...TRANSCRIBE_KINDS];
      const ready = (k: ProviderKind) => isTranscribeKind(k) && keys[k] && (urls[k] ?? PROVIDERS[k].baseUrl);
      const kind = input.provider ?? order.find(ready);
      if (!kind || !isTranscribeKind(kind)) {
        throw new ProviderError({
          kind: "config",
          provider: input.provider ?? "groq",
          message: input.provider
            ? `${PROVIDERS[input.provider].label} doesn't do speech-to-text in Sotto.`
            : "No speech-to-text provider has a key.",
          hint: "Set up Sotto Cloud (sotto cloud trial), add a Groq or OpenAI key, or use on-device dictation.",
        });
      }
      const url = urls[kind];
      return transcribe(
        { kind, apiKey: keys[kind], ...(url ? { baseUrl: url } : {}) },
        {
          audio: input.audio,
          mimeType: input.mimeType,
          ...(input.prompt ? { prompt: input.prompt } : {}),
          ...(input.language ? { language: input.language } : {}),
        },
        { ...llmOptions, ...(input.signal ? { signal: input.signal } : {}) },
      );
    },

    lookupTerm(query: string, limit = 5): LexiconEntry[] {
      return lookup(lexicons(), query, limit);
    },
  };
}

export type Runtime = Awaited<ReturnType<typeof createRuntime>>;

/** Exact term or alias first, then entries whose words cover the query. Pure. */
export function lookup(lexicons: readonly Lexicon[], query: string, limit: number): LexiconEntry[] {
  const q = norm(query);
  if (!q) return [];
  const words = q.split(" ");
  const scored: { entry: LexiconEntry; score: number }[] = [];
  for (const entry of lexicons.flatMap((l) => l.entries)) {
    const names = [entry.term, ...entry.aliases].map(norm);
    let score = 0;
    if (names.includes(q) || norm(entry.id) === q) score = 100;
    else if (names.some((n) => n.includes(q))) score = 60;
    else {
      const hay = norm(`${entry.term} ${entry.aliases.join(" ")} ${entry.definition}`);
      const hits = words.filter((w) => w.length > 2 && hay.includes(w)).length;
      score = hits === 0 ? 0 : (hits / words.length) * 40;
    }
    if (score > 0) scored.push({ entry, score });
  }
  return scored
    .sort((a, b) => b.score - a.score || a.entry.term.localeCompare(b.entry.term))
    .slice(0, limit)
    .map((s) => s.entry);
}

function norm(text: string): string {
  return text
    .toLowerCase()
    .replace(/[^a-z0-9/]+/g, " ")
    .trim();
}
