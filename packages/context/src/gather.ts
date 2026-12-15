import { homedir } from "node:os";
import type { AppContext, ContextPack, IssueRef, RepoContext, SottoConfig } from "@sotto/contracts";
import { before, run } from "./exec.ts";
import {
  agentInstructions,
  dirtyFiles,
  findRoot,
  gitDirs,
  readBranch,
  readmeExcerpt,
  readRemote,
  recentCommits,
  repoName,
  trimmedTree,
} from "./repo.ts";
import { readSession } from "./sessions.ts";
import { detectStack, listDir } from "./stack.ts";
import { BUDGET, clip, oneLine, redact } from "./text.ts";

export interface GatherOptions {
  /** Where the user is speaking from: the terminal's cwd, or the CLI's. */
  cwd?: string | undefined;
  app?: AppContext | undefined;
  config: Pick<SottoConfig, "readSessions" | "readGitHub">;
  selection?: string | undefined;
  /** Overrides for tests. */
  home?: string;
  env?: Record<string, string | undefined>;
  /** Total time budget. Pieces still running when it ends are left out. Default 280 ms. */
  budgetMs?: number;
}

/**
 * What Sotto knows about where the user is speaking. Fast (< 300 ms) and never throws:
 * any piece that fails or runs late is simply absent, and the compiler copes with an empty pack.
 */
export async function gather(options: GatherOptions): Promise<ContextPack> {
  const started = performance.now();
  const deadline = started + (options.budgetMs ?? 280);
  const home = options.home ?? homedir();
  const pack: ContextPack = { gatheredAt: new Date().toISOString() };
  if (options.app) pack.app = options.app;
  if (options.selection?.trim()) pack.selection = clip(redact(options.selection), BUDGET.selection);

  const root = options.cwd ? await before(findRoot(options.cwd, home), deadline, undefined) : undefined;
  if (!root) return pack;

  const [repo, session, issues] = await Promise.all([
    gatherRepo(root, deadline),
    options.config.readSessions
      ? before(
          readSession({ root, home, agent: options.app?.agent, env: options.env ?? process.env }),
          deadline,
          undefined,
        )
      : undefined,
    options.config.readGitHub ? githubIssues(root, deadline) : undefined,
  ]);
  pack.repo = repo;
  if (session) pack.session = session;
  if (issues?.length) pack.issues = issues;
  return pack;
}

async function gatherRepo(root: string, deadline: number): Promise<RepoContext> {
  const entries = await listDir(root);
  const remaining = () => Math.max(20, deadline - performance.now());
  const dirs = await gitDirs(root);
  const [branch, remote, stack, tree, readme, instructions, commits, dirty] = await Promise.all([
    dirs ? before(readBranch(dirs), deadline, undefined) : undefined,
    dirs ? before(readRemote(dirs), deadline, undefined) : undefined,
    before(detectStack(root, entries), deadline, [] as string[]),
    before(trimmedTree(root, [...entries], remaining()), deadline, [] as string[]),
    before(readmeExcerpt(root, entries), deadline, undefined),
    before(agentInstructions(root, entries), deadline, {} as Record<string, string>),
    dirs ? before(recentCommits(root, remaining()), deadline, []) : [],
    dirs ? before(dirtyFiles(root, remaining()), deadline, [] as string[]) : [],
  ]);
  const repo: RepoContext = {
    root,
    name: repoName(root, remote),
    stack,
    tree,
    recentCommits: commits,
    dirty,
  };
  if (remote) repo.remote = remote;
  if (branch) repo.branch = branch;
  if (readme) repo.readme = readme;
  if (Object.keys(instructions).length > 0) repo.agentInstructions = instructions;
  return repo;
}

/**
 * Open issues and PRs via the GitHub CLI. Network-bound, so it rarely fits the gather budget on the
 * first call; results are cached per repo and refreshed in the background for the next gather.
 */
const issueCache = new Map<string, { at: number; issues: IssueRef[]; refreshing?: Promise<IssueRef[]> }>();
const ISSUE_TTL_MS = 5 * 60 * 1000;

async function githubIssues(root: string, deadline: number): Promise<IssueRef[] | undefined> {
  const cached = issueCache.get(root);
  const fresh = cached && Date.now() - cached.at < ISSUE_TTL_MS;
  if (cached && fresh) return cached.issues;
  const refreshing = cached?.refreshing ?? fetchIssues(root);
  issueCache.set(root, { at: cached?.at ?? 0, issues: cached?.issues ?? [], refreshing });
  refreshing.then((issues) => issueCache.set(root, { at: Date.now(), issues }));
  return before(refreshing, deadline, cached?.issues);
}

/**
 * One REST call (`gh api`, which fills {owner}/{repo} from the current repo); the issues endpoint
 * returns open PRs too, marked with `pull_request`. https://docs.github.com/en/rest/issues/issues#list-repository-issues
 */
async function fetchIssues(root: string): Promise<IssueRef[]> {
  const out = await run(
    [
      "gh",
      "api",
      "-X",
      "GET",
      "repos/{owner}/{repo}/issues",
      "-f",
      "state=open",
      "-f",
      `per_page=${BUDGET.issues}`,
    ],
    root,
    5000,
  );
  return parseIssues(out);
}

export function parseIssues(out: string | undefined): IssueRef[] {
  if (!out) return [];
  try {
    const list = JSON.parse(out) as unknown;
    if (!Array.isArray(list)) return [];
    return list.flatMap((item): IssueRef[] => {
      const { number, title, html_url, pull_request } = item as Record<string, unknown>;
      if (typeof number !== "number" || typeof title !== "string") return [];
      const ref: IssueRef = {
        kind: pull_request ? "pr" : "issue",
        number,
        title: oneLine(title, BUDGET.issueTitle),
      };
      if (typeof html_url === "string") ref.url = html_url;
      return [ref];
    });
  } catch {
    return [];
  }
}

/** For tests: the GitHub cache is process-wide. */
export function clearIssueCache(): void {
  issueCache.clear();
}
