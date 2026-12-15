import type { CompiledPrompt, CompileRequest, CompileResult, Target } from "./compile.ts";
import type { AppContext, ContextPack } from "./context.ts";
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
  "context.gather": { params: { cwd?: string; app?: AppContext }; result: ContextPack };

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
  "config.setSecrets": { params: { secrets: Partial<Record<ProviderKind, string>> }; result: { ok: true } };
  "config.get": { params: Record<string, never>; result: SottoConfig };
  "config.set": { params: { patch: Partial<SottoConfig> }; result: SottoConfig };
}

export interface DaemonNotifications {
  "compile.progress": { requestId: string; stage: CompileStage; detail?: string };
}

export type CompileStage = "context" | "lexicon" | "intent" | "question" | "render" | "fidelity" | "done";

export interface SottoConfig {
  /** Which model compiles: "<provider>/<model>". "auto" picks the best available, preferring the user's order. */
  compileModel: string;
  /** Provider preference order for "auto". */
  providerOrder: ProviderKind[];
  learn: boolean;
  /** Default target when the agent can't be detected. */
  defaultTarget: Target;
  /** Allow reading agent session transcripts (~/.claude/projects, ~/.codex/sessions). Local only. */
  readSessions: boolean;
  /** Allow `gh` / GitHub API lookups for issues. */
  readGitHub: boolean;
  /** Custom base URLs per provider (self-hosted, proxies, a non-default Sotto Cloud). */
  endpoints?: Partial<Record<ProviderKind, string>>;
}

export type DaemonMethod = keyof DaemonMethods;
export type Params<M extends DaemonMethod> = DaemonMethods[M]["params"];
export type Result<M extends DaemonMethod> = DaemonMethods[M]["result"];
