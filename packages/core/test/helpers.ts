import type { ContextPack, RepoContext, SessionContext, SessionTurn } from "@sotto/contracts";

export function pack(overrides: Partial<ContextPack> = {}): ContextPack {
  return { gatheredAt: "2026-12-15T10:00:00.000Z", ...overrides };
}

export function repo(stack: string[], extra: Partial<RepoContext> = {}): RepoContext {
  return {
    root: "/Users/me/code/game",
    name: "game",
    stack,
    tree: ["src/ (12 files)", "package.json", "index.html"],
    recentCommits: [],
    dirty: [],
    ...extra,
  };
}

export function session(...turns: [SessionTurn["role"], string][]): SessionContext {
  return { agent: "claude-code", recentTurns: turns.map(([role, text]) => ({ role, text })) };
}
