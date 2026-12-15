/**
 * What Sotto knows about the situation the user is speaking into.
 * Gathered by @sotto/context (IO lives there); consumed by @sotto/core (pure).
 * Every field is optional: the compiler must degrade gracefully with an empty pack.
 * Excerpts are already trimmed to budget by the gatherer; core never reads files.
 */
export interface ContextPack {
  /** The app the user is talking into, as seen by the Mac app or CLI. */
  app?: AppContext;
  repo?: RepoContext;
  /** The agent session the user is talking to (e.g. the Claude Code transcript for this repo). */
  session?: SessionContext;
  /** Text the user has selected, if any. A follow-up often refers to it. */
  selection?: string;
  /** Open issues / PRs relevant to the repo, newest first. */
  issues?: IssueRef[];
  /** ISO timestamp of when the pack was gathered. */
  gatheredAt: string;
}

export interface AppContext {
  /** e.g. "com.mitchellh.ghostty", "com.todesktop.230313mzl4w4u92" (Cursor). */
  bundleId?: string;
  name?: string;
  /** Which agent we believe is running in that app, if detectable. */
  agent?: AgentKind;
}

export interface RepoContext {
  root: string;
  name: string;
  remote?: string;
  branch?: string;
  /** Detected stack, most specific first: ["three.js", "vite", "typescript"]. */
  stack: string[];
  /** Top-level tree, trimmed: "src/ (42 files)", "package.json". */
  tree: string[];
  readme?: string;
  /** Contents of CLAUDE.md / AGENTS.md / GEMINI.md / .cursor/rules, trimmed. Keyed by file name. */
  agentInstructions?: Record<string, string>;
  recentCommits: CommitRef[];
  /** Files changed but not committed. */
  dirty: string[];
}

export interface CommitRef {
  sha: string;
  subject: string;
  /** ISO date. */
  date: string;
}

export interface SessionContext {
  agent: AgentKind;
  /** Most recent turns last. Text only, trimmed; tool calls summarised to one line each. */
  recentTurns: SessionTurn[];
}

export interface SessionTurn {
  role: "user" | "assistant" | "tool";
  text: string;
}

export interface IssueRef {
  kind: "issue" | "pr";
  number: number;
  title: string;
  url?: string;
}

export type AgentKind = "claude-code" | "codex" | "cursor" | "gemini-cli" | "other";
