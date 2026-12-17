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
  // Pack v2 (rich context, Rust engine only; the TypeScript engine never writes these). See apps/engine/src/contracts.rs.
  /** 2 when the fields below were gathered. */
  version?: number;
  /** Which project the pack is about, how it was identified and how sure we are. */
  project?: ProjectPick;
  /** The browser tab the user is speaking into. */
  page?: PageRef;
  /** Code tied to what the user said: the best files, each with its relevant definitions. */
  code?: CodeRef[];
  /** Files changed recently, uncommitted first, newest first. */
  changes?: ChangeRef[];
  github?: GitHubContext;
  /** What was left out and why, in plain words. */
  notes?: string[];
  /** The model the user's agent runs, read from its own local files; the compiler tunes for it when the request names none. */
  model?: ModelPick;
}

export interface ModelPick {
  /** As the agent wrote it: "claude-opus-5-5", "gpt-6.2-sol", "anthropic/claude-sonnet-5-5". */
  id: string;
  source: "session" | "statusline" | "config" | "default";
  /** The catalog harness it was read for. */
  harness: string;
  /** ISO 8601: when the reply, status line or file was written. */
  observedAt?: string;
}

export interface PageRef {
  url?: string;
  title?: string;
  /**
   * "owner/repo" as the page itself shows it (the repo button beside an agent's composer on claude.ai/code,
   * chatgpt.com/codex, Devin or Jules), when the Mac app could read it. Those addresses and titles don't name it.
   */
  repo?: string;
}

export interface ProjectPick {
  name: string;
  /** The local clone; absent for a GitHub repo with no clone on this Mac. */
  root?: string;
  /** "owner/repo". */
  github?: string;
  source: "cwd" | "editor" | "browser" | "user";
  /** 0 to 1. Below the threshold the pack carries no repo context (`used` is false). */
  confidence: number;
  used: boolean;
  reason: string;
  alternatives?: { name: string; root: string; confidence: number }[];
}

export interface CodeRef {
  /** Relative to the repo root. */
  path: string;
  why: string[];
  lines?: { line: number; text: string }[];
  /** The user named the file or one of its definitions outright. */
  explicit?: boolean;
}

export interface ChangeRef {
  path: string;
  /** "a1b2c3d fix auth redirect"; absent when uncommitted. */
  commit?: string;
}

export interface CiState {
  ref: string;
  state: "failing" | "pending" | "passing" | "none";
  passed: number;
  pending: number;
  failing?: { name: string; summary?: string; annotations?: string[]; url?: string }[];
}

export interface GitHubContext {
  /** "owner/repo". */
  repo: string;
  defaultBranch?: string;
  /** The current branch's open pull request. */
  pr?: {
    number: number;
    title: string;
    url: string;
    draft: boolean;
    summary?: string;
    review: "approved" | "changes-requested" | "commented" | "none";
    checks: CiState;
    /** Review comments still open: not outdated and not answered by the author. */
    comments?: { author: string; path?: string; line?: number; text: string }[];
    files?: string[];
  };
  ci?: CiState;
  referenced?: {
    kind: "issue" | "pr";
    number: number;
    title: string;
    state: "open" | "closed";
    summary?: string;
    url?: string;
  }[];
  fetchedAt: string;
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
