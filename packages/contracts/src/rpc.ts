import type {
  AgentPrefs,
  CompiledPrompt,
  CompileRequest,
  CompileResult,
  PromptSuggestion,
  Target,
  UserTerm,
  Vocabulary,
} from "./compile.ts";
import type { AgentKind, AppContext, ContextPack, PageRef } from "./context.ts";
import type { ProviderInfo, ProviderKind } from "./llm.ts";

/**
 * The Mac app talks to the bundled `sotto daemon` over stdio:
 * newline-delimited JSON-RPC 2.0, one object per line, UTF-8.
 * Requests carry an id; notifications (no id) flow daemon → app for progress.
 * The Swift side mirrors these types in apps/mac (SottoKit/RPC). Keep both in sync; this file wins.
 */
export interface DaemonMethods {
  /** Health + version. */
  "sotto.hello": { params: { client: string; version: string }; result: { version: string; protocol: 1 } };

  /** Gather context for where the user is speaking. `cwd` comes from the frontmost terminal's shell, if known. */
  "context.gather": {
    /** windowTitle: the frontmost editor window's title; page: the browser tab; project: the user's pick (root or name). */
    params: {
      cwd?: string;
      app?: AppContext;
      windowTitle?: string;
      page?: PageRef;
      project?: string;
      /** The catalog harness id the client detected; the engine reads that agent's model. */
      harness?: string;
    };
    result: ContextPack;
  };

  /** The main call. Progress arrives as `compile.progress` notifications with the same requestId. */
  "compile.run": { params: CompileRequest & { requestId: string }; result: CompileResult };
  "compile.cancel": { params: { requestId: string }; result: { cancelled: boolean } };

  /** Re-render an existing intent for a different target without another model call. */
  "compile.retarget": {
    /**
     * `restore` lets a client retarget a prompt the daemon no longer holds (history, after a restart):
     * pass back the request and result exactly as compile.run returned them.
     */
    params: {
      requestId: string;
      target: Target;
      restore?: { request: CompileRequest; result: CompiledPrompt };
    };
    result: CompileResult;
  };

  /**
   * The type-ahead prompt coach. `text` is what the user is typing into the agent's input box (already a prompt
   * draft, not a ramble); the result is the same expert rewrite compile.run writes, never a question. Previews
   * arrive as `compile.partial` with this requestId, and `compile.cancel` stops it (send a new requestId per
   * keystroke pause and cancel the last). A draft too short, not a request, or already precise comes back with
   * `worth: false`, usually without a model call.
   */
  "prompt.suggest": {
    params: { requestId: string; text: string; target: Target; context: ContextPack };
    result: PromptSuggestion;
  };

  /** Provider speech-to-text, for users who prefer it over Apple's on-device recogniser. Audio is base64. */
  "transcribe.run": {
    params: {
      audioBase64: string;
      mimeType: string;
      provider?: ProviderKind;
      prompt?: string;
      language?: string;
    };
    result: { text: string; ms: number };
  };

  /**
   * Called on key-down, before any words exist: open (or keep warm) the connection to the provider the next
   * compile will use, so TLS and DNS are paid while the user is still talking. Cheap and idempotent; never
   * sends a prompt or spends tokens. `warmed` is false when there is nothing to warm (no provider configured).
   */
  "provider.warm": { params: { target?: Target }; result: { warmed: boolean; ms: number } };

  "providers.list": { params: Record<string, never>; result: ProviderInfo[] };
  /** Probe localhost for Ollama / LM Studio / other OpenAI-compatible servers. */
  "providers.detectLocal": { params: Record<string, never>; result: ProviderInfo[] };
  "providers.test": {
    params: { kind: ProviderKind; model: string };
    result: { ok: boolean; ms: number; error?: string };
  };

  /** Secrets live in the macOS Keychain; the app hands them to the daemon at launch and on change. Never written to disk by the daemon. */
  /**
   * The lexicon page. Built-in expert terms, filtered by `field` and/or `query` (term, alias or plain words),
   * a page at a time (`offset`, `limit` default 50, max 200); `fields` always lists every field with its count.
   * `user` is the user's own terms, always whole. With `cwd`, `suggestions` offers names from that repo (its
   * name, package and app folder names) that aren't user terms yet; nothing is saved until setUserTerms.
   */
  "lexicon.list": {
    params: { field?: string; query?: string; offset?: number; limit?: number; cwd?: string };
    result: {
      fields: { field: string; title: string; count: number }[];
      entries: LexiconTermInfo[];
      /** Entries matching field/query, before paging. */
      total: number;
      user: UserTerm[];
      suggestions?: string[];
    };
  };
  /** Replace the user's own terms (trimmed, deduplicated case-insensitively). Saved in the config dir. */
  "lexicon.setUserTerms": { params: { terms: UserTerm[] }; result: { terms: UserTerm[] } };

  /**
   * The plan card. "cloud": Sotto Cloud compiles, with this week's numbers from the cloud (a limit is absent
   * on Pro, i.e. unlimited). "own-key": a hosted provider on the user's key. "local": a model on this machine.
   * Own keys and local models carry no numbers. Fails with -32001 (kind config) when no model is set up.
   */
  "account.usage": {
    params: Record<string, never>;
    result: {
      kind: "cloud" | "own-key" | "local";
      compilesUsed?: number;
      compilesLimit?: number;
      transcriptionsUsed?: number;
      transcriptionsLimit?: number;
      /** ISO time the weekly counts reset. */
      resetsAt?: string;
    };
  };

  /**
   * Agent usage, read from each agent's own local logs by apps/usage (shapes in apps/usage/RPC.md). Nothing is
   * sent anywhere. Bad params (an unknown range, a bad date) fail with -32602 and `data: { message, hint }`.
   */
  "usage.refresh": { params: Record<string, never>; result: UsageRefresh };
  "usage.summary": { params: UsageSummaryParams; result: UsageSummary };
  "usage.limits": { params: Record<string, never>; result: UsageLimits };
  "usage.sources": { params: Record<string, never>; result: UsageSources };
  /** The Mac app's Usage page in one call: `days` (1 to 366) up to today, built from summary and limits. */
  "usage.report": { params: { days: number }; result: UsageReport };
  /**
   * Claude Code's status line, routed through `sotto usage-statusline -- <previous command>` so Sotto can read
   * the plan limits Claude Code passes it. Only on the user's say-so. `install` edits Claude Code's settings.json
   * (a backup next to it, the previous status line still shown), and calling it again changes nothing;
   * `uninstall` puts back exactly what was there.
   */
  "usage.statusline.status": { params: Record<string, never>; result: StatuslineState };
  "usage.statusline.install": {
    params: Record<string, never>;
    result: StatuslineState & { changed: boolean };
  };
  "usage.statusline.uninstall": {
    params: Record<string, never>;
    result: StatuslineState & { changed: boolean };
  };

  "config.setSecrets": { params: { secrets: Partial<Record<ProviderKind, string>> }; result: { ok: true } };
  "config.get": { params: Record<string, never>; result: SottoConfig };
  "config.set": { params: { patch: Partial<SottoConfig> }; result: SottoConfig };
}

export interface DaemonNotifications {
  "compile.progress": { requestId: string; stage: CompileStage; detail?: string };
  /**
   * The prompt as the model writes it, while its reply streams in (providers that stream: OpenRouter, Groq, LM
   * Studio, OpenAI-compatible), for `compile.run` and `prompt.suggest`. Show it as a preview; the result replaces it,
   * and can differ from it or be a question instead. None arrive after the result.
   */
  "compile.partial": { requestId: string; prompt: string };
  /** An agent's logs or plan limits changed; re-request what is shown. */
  "usage.changed": { generation: number };
}

/** An agent apps/usage reads: the coding agents plus Sotto's own model calls. */
export type UsageAgent = "claude-code" | "codex" | "gemini-cli" | "sotto";

export interface UsageRefresh {
  changed: boolean;
  generation: number;
  filesSeen: number;
  filesRead: number;
  bytesRead: number;
  linesSkippedMalformed: number;
  /** Agents re-read from scratch (a log shrank, vanished or was replaced). */
  rebuilt: UsageAgent[];
  durationMs: number;
}

export interface UsageSummaryParams {
  /** Default "30d"; ignored when since or until is given. */
  range?: "today" | "7d" | "30d" | "month" | "all";
  /** Local dates, inclusive, YYYY-MM-DD. */
  since?: string;
  until?: string;
  /** IANA name or a fixed offset ("-08:00"); default the system zone. */
  timezone?: string;
  agents?: UsageAgent[];
  project?: string;
}

export interface UsageTotals {
  /** Prompt tokens not read from or written to a cache. */
  input: number;
  /** Reasoning included. */
  output: number;
  cacheWrite: number;
  cacheRead: number;
  reasoning: number;
  totalTokens: number;
  /** At API list prices, USD. */
  costUsd: number;
  requests: number;
  /** Requests whose model has no price; their tokens count, their cost is 0. */
  unpricedRequests: number;
}

export interface UsageSummary {
  range: { since: string | null; until: string | null; timezone: string };
  totals: UsageTotals;
  /** Days with usage, oldest first; each splits by agent, costliest first. */
  days: (UsageTotals & { date: string; agents: (UsageTotals & { agent: UsageAgent })[] })[];
  agents: (UsageTotals & { agent: UsageAgent })[];
  projects: (UsageTotals & { path: string | null; name: string | null; agents: UsageAgent[] })[];
  models: (UsageTotals & { model: string; agent: UsageAgent })[];
  pricing: { source: string; snapshot: string };
  generation: number;
}

export interface UsageMeter {
  /** "five-hour", "weekly", "weekly-opus", "weekly-sonnet", "spend" or "window-<minutes>". */
  id: string;
  label: string;
  /** 0–100, more where a plan allows overage. */
  usedPercent: number;
  windowMinutes: number | null;
  resetsAt: string | null;
  resetSinceObserved: boolean;
  projection: { percentAtReset: number; fullAt: string | null } | null;
}

export interface UsageProviderLimits {
  agent: UsageAgent;
  status: "available" | "stale" | "unavailable" | "error";
  source: "codex-log" | "claude-statusline" | "claude-oauth" | null;
  plan: string | null;
  observedAt: string | null;
  /** "statusline-not-captured", "oauth-error", "no-codex-sessions" or "no-limits-recorded". */
  reason: string | null;
  message: string | null;
  meters: UsageMeter[];
  /** The local five-hour block estimate from the agent's own logs (RPC.md). */
  block: Record<string, unknown> | null;
}

export interface UsageLimits {
  /** Claude Code and Codex, always both. */
  providers: UsageProviderLimits[];
  generatedAt: string;
  generation: number;
}

export interface UsageSources {
  sources: {
    agent: UsageAgent;
    paths: string[];
    records: number;
    firstSeen: string | null;
    lastSeen: string | null;
  }[];
  claudeOauthLimits: boolean;
  pricingSnapshot: string;
}

/** The Mac app's `TokenUsage.Report` (apps/mac SottoKit). */
export interface UsageReport {
  plans: {
    service: "claude" | "chatgpt";
    name: string | null;
    /** Null unless the reading is available or stale. `used` is 0–1. */
    windows: { kind: "session" | "week"; used: number; resetsAt: string }[] | null;
    status: UsageProviderLimits["status"];
    reason: string | null;
    message: string | null;
    observedAt: string | null;
  }[];
  /** Every day of the period, oldest first; days without usage are 0 tokens and a null cost. */
  daily: { date: string; tokens: number; cost: number | null; topSpender: AgentKind | "sotto" | null }[];
  agents: { spender: AgentKind | "sotto"; tokens: number; cost: number | null }[];
  projects: { name: string; agents: AgentKind[]; tokens: number }[];
  /** Agents whose logs carry no token counts. */
  withoutLogs: AgentKind[];
}

export interface StatuslineState {
  /** Whether Claude Code's status line runs through Sotto. */
  installed: boolean;
  /** Claude Code's settings file. */
  settingsPath: string;
}

/** A built-in lexicon entry, lean: what the Lexicon page shows. */
export interface LexiconTermInfo {
  id: string;
  term: string;
  field: string;
  definition: string;
  /** The decision the term commits the agent to. */
  settles: string;
}

export type CompileStage = "context" | "lexicon" | "intent" | "question" | "render" | "fidelity" | "done";

export interface SottoConfig {
  /** Which model compiles: "<provider>/<model>". "auto" picks the best available, preferring the user's order. */
  compileModel: string;
  /** Provider preference order for "auto". */
  providerOrder: ProviderKind[];
  learn: boolean;
  /**
   * "upgrade" (default): prompts use the field's precise vocabulary and record each replacement; "keep": keep the
   * speaker's wording. Absent in configs written before the setting existed.
   */
  vocabulary?: Vocabulary;
  /** Default target when the agent can't be detected. */
  defaultTarget: Target;
  /** Allow reading agent session transcripts (~/.claude/projects, ~/.codex/sessions). Local only. */
  readSessions: boolean;
  /** Allow `gh` / GitHub API lookups for issues. */
  readGitHub: boolean;
  /**
   * Remember each compile's request per project (one line, local only, at most 200) and put the latest in the pack
   * with what came of them. Default true; false stops recording and leaves `memory` out of the pack.
   */
  memory?: boolean;
  /** Custom base URLs per provider (self-hosted, proxies, a non-default Sotto Cloud). */
  endpoints?: Partial<Record<ProviderKind, string>>;
  /** Prompt preferences per agent (the Agents page). Absent or empty means Sotto's defaults. */
  agents?: Partial<Record<AgentKind, AgentPrefs>>;
  /** The Usage page. Absent means the defaults. */
  usage?: {
    /**
     * Opt-in, experimental: read Claude's plan limits with Claude Code's own stored sign-in (apps/usage/RPC.md).
     * Default false; the status-line capture is the recommended source.
     */
    claudeLimitsCheck?: boolean;
  };
}

export type DaemonMethod = keyof DaemonMethods;
export type Params<M extends DaemonMethod> = DaemonMethods[M]["params"];
export type Result<M extends DaemonMethod> = DaemonMethods[M]["result"];
