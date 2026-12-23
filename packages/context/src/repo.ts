import { readdir, stat } from "node:fs/promises";
import { basename, dirname, isAbsolute, join, relative, resolve } from "node:path";
import type { CommitRef } from "@sotto/contracts";
import { run } from "./exec.ts";
import { listDir, readText } from "./stack.ts";
import { BUDGET, cleanRemote, clip, oneLine } from "./text.ts";

/** Files that mark a project root even without git (a Godot project in a plain folder still counts). */
const ROOT_MARKERS = [
  ".git",
  "package.json",
  "Cargo.toml",
  "pyproject.toml",
  "go.mod",
  "project.godot",
  "Package.swift",
  "deno.json",
  "pubspec.yaml",
];

/** Nearest ancestor of `cwd` that is a git repo, else the nearest with a project marker. Never $HOME or /. */
export async function findRoot(cwd: string, home: string): Promise<string | undefined> {
  let markerRoot: string | undefined;
  for (let dir = resolve(cwd); ; dir = dirname(dir)) {
    if (dir === home || dir === dirname(dir)) break;
    const entries = await listDir(dir);
    if (entries.includes(".git")) return dir;
    if (!markerRoot && ROOT_MARKERS.some((m) => entries.includes(m))) markerRoot = dir;
  }
  return markerRoot;
}

export interface GitDirs {
  /** Per-worktree dir (HEAD lives here). */
  gitDir: string;
  /** Shared dir (config lives here); differs from gitDir in linked worktrees. */
  commonDir: string;
}

export async function gitDirs(root: string): Promise<GitDirs | undefined> {
  const dotGit = join(root, ".git");
  try {
    const info = await stat(dotGit);
    if (info.isDirectory()) return { gitDir: dotGit, commonDir: dotGit };
    // Linked worktree or submodule: ".git" is a file pointing at the real dir.
    const pointer = /^gitdir:\s*(.+)$/m.exec(await readText(dotGit))?.[1]?.trim();
    if (!pointer) return undefined;
    const gitDir = isAbsolute(pointer) ? pointer : resolve(root, pointer);
    const common = (await readText(join(gitDir, "commondir"))).trim();
    return { gitDir, commonDir: common ? resolve(gitDir, common) : gitDir };
  } catch {
    return undefined;
  }
}

/** Branch from HEAD without spawning git; detached HEAD reads as its short sha. */
export async function readBranch(dirs: GitDirs): Promise<string | undefined> {
  const head = (await readText(join(dirs.gitDir, "HEAD"))).trim();
  const ref = /^ref:\s*refs\/heads\/(.+)$/.exec(head)?.[1];
  if (ref) return ref;
  return /^[0-9a-f]{7,}$/.test(head) ? head.slice(0, 7) : undefined;
}

/** origin's URL (else the first remote), with any embedded credentials removed. */
export async function readRemote(dirs: GitDirs): Promise<string | undefined> {
  const config = await readText(join(dirs.commonDir, "config"));
  const remotes = [...config.matchAll(/\[remote "([^"]+)"\]([^[]*)/g)].map((m) => ({
    name: m[1],
    url: /^\s*url\s*=\s*(.+)$/m.exec(m[2] ?? "")?.[1],
  }));
  const pick = remotes.find((r) => r.name === "origin") ?? remotes[0];
  return pick?.url ? cleanRemote(pick.url) : undefined;
}

export async function recentCommits(root: string, timeoutMs: number): Promise<CommitRef[]> {
  const out = await run(
    ["git", "log", `-n${BUDGET.commits}`, "--no-merges", "--format=%h%x1f%s%x1f%cI"],
    root,
    timeoutMs,
  );
  if (!out) return [];
  return out
    .split("\n")
    .filter(Boolean)
    .map((line) => {
      const [sha = "", subject = "", date = ""] = line.split("\x1f");
      return { sha, subject: oneLine(subject, BUDGET.commitSubject), date };
    });
}

/**
 * `-z` gives raw paths (no C-style quoting of spaces or non-ASCII names) separated by NUL. A rename or copy
 * entry ("R  new") is followed by its old path as a field of its own, which is skipped.
 */
export async function dirtyFiles(root: string, timeoutMs: number): Promise<string[]> {
  const out = await run(
    ["git", "status", "--porcelain=v1", "-z", "--untracked-files=normal"],
    root,
    timeoutMs,
  );
  if (!out) return [];
  const files: string[] = [];
  const fields = out.split("\0");
  for (let i = 0; i < fields.length && files.length < BUDGET.dirty; i++) {
    const entry = fields[i] ?? "";
    if (entry.length <= 3) continue;
    files.push(entry.slice(3));
    if (/^(?:[RC]|.[RC])/.test(entry)) i++;
  }
  return files;
}

/** Directories never worth showing a model. */
const SKIP_DIRS = new Set([
  ".git",
  "node_modules",
  "dist",
  "build",
  ".build",
  "target",
  ".next",
  ".nuxt",
  ".svelte-kit",
  ".turbo",
  ".cache",
  "coverage",
  "__pycache__",
  ".venv",
  "venv",
  ".godot",
  "Library",
  "Temp",
  "Obj",
  "DerivedData",
  ".swiftpm",
  ".idea",
  ".vscode",
  ".wrangler",
  ".DS_Store",
]);

/**
 * Top-level tree with file counts per directory: "src/ (42 files)", "package.json".
 * Counts come from `git ls-files` when available (respects .gitignore), else a capped walk.
 */
export async function trimmedTree(root: string, entries: string[], timeoutMs: number): Promise<string[]> {
  const tracked = await run(["git", "ls-files", "-z"], root, timeoutMs);
  const counts = new Map<string, number>();
  const trackedTop = new Set<string>();
  if (tracked) {
    for (const file of tracked.split("\0")) {
      if (!file) continue;
      const slash = file.indexOf("/");
      const top = slash === -1 ? file : file.slice(0, slash);
      trackedTop.add(top);
      if (slash !== -1) counts.set(top, (counts.get(top) ?? 0) + 1);
    }
  }
  const dirs: string[] = [];
  const files: string[] = [];
  for (const name of entries.sort((a, b) => a.localeCompare(b))) {
    if (SKIP_DIRS.has(name)) continue;
    if (tracked && !trackedTop.has(name)) continue;
    if (!tracked && name.startsWith(".") && name !== ".cursor" && name !== ".claude") continue;
    let isDir = counts.has(name);
    if (!tracked) isDir = await isDirectory(join(root, name));
    if (isDir) {
      const count = counts.get(name) ?? (await countFiles(join(root, name), 2000));
      dirs.push(`${name}/ (${count >= 2000 ? "2000+" : count} file${count === 1 ? "" : "s"})`);
    } else files.push(name);
  }
  return [...dirs, ...files].slice(0, BUDGET.treeEntries);
}

async function isDirectory(path: string): Promise<boolean> {
  try {
    return (await stat(path)).isDirectory();
  } catch {
    return false;
  }
}

async function countFiles(dir: string, cap: number): Promise<number> {
  let count = 0;
  const queue = [dir];
  while (queue.length > 0 && count < cap) {
    const current = queue.pop();
    if (current === undefined) break;
    const items = await readdir(current, { withFileTypes: true }).catch(() => []);
    for (const item of items) {
      if (SKIP_DIRS.has(item.name)) continue;
      if (item.isDirectory()) queue.push(join(current, item.name));
      else count++;
    }
  }
  return count;
}

/** The README's opening, without badges, images or HTML. */
export async function readmeExcerpt(root: string, entries: string[]): Promise<string | undefined> {
  const name = entries.find((e) => /^readme(\.(md|markdown|txt|rst))?$/i.test(e));
  if (!name) return undefined;
  const text = (await readText(join(root, name), 40_000))
    .replace(/<!--[\s\S]*?-->/g, "")
    .replace(/<[^>]+>/g, "")
    .replace(/\[!\[[^\]]*\]\([^)]*\)\]\([^)]*\)/g, "") // linked badges first
    .replace(/!\[[^\]]*\]\([^)]*\)/g, "")
    .replace(/\n{3,}/g, "\n\n")
    .trim();
  return text ? clip(text, BUDGET.readme) : undefined;
}

/**
 * Agent instruction files the user's agent already reads. Keyed by path relative to the root.
 * Claude Code: CLAUDE.md, .claude/CLAUDE.md, CLAUDE.local.md (https://code.claude.com/docs/en/memory)
 * Codex: AGENTS.md (https://learn.chatgpt.com/docs/agent-configuration/agents-md)
 * Gemini CLI: GEMINI.md (https://geminicli.com/docs/cli/gemini-md/)
 * Cursor: .cursor/rules/*.mdc and legacy .cursorrules (https://docs.grok.com/build/agents-window/rules)
 */
export async function agentInstructions(root: string, entries: string[]): Promise<Record<string, string>> {
  const candidates = ["CLAUDE.md", "AGENTS.md", "GEMINI.md", "CLAUDE.local.md", ".cursorrules"].filter((f) =>
    entries.includes(f),
  );
  if (entries.includes(".claude")) {
    if ((await listDir(join(root, ".claude"))).includes("CLAUDE.md")) candidates.push(".claude/CLAUDE.md");
  }
  if (entries.includes(".cursor")) {
    const rules = (await listDir(join(root, ".cursor", "rules"))).filter(
      (f) => f.endsWith(".mdc") || f.endsWith(".md"),
    );
    candidates.push(...rules.sort().map((f) => `.cursor/rules/${f}`));
  }
  const out: Record<string, string> = {};
  let total = 0;
  for (const path of candidates) {
    if (total >= BUDGET.instructionsTotal) break;
    const text = (await readText(join(root, path), 50_000)).trim();
    if (!text) continue;
    const budget = Math.min(BUDGET.instructionFile, BUDGET.instructionsTotal - total);
    out[path] = clip(text, budget);
    total += out[path].length;
  }
  return out;
}

export function repoName(root: string, remote: string | undefined): string {
  const fromRemote = remote ? /([^/:]+?)(?:\.git)?\/?$/.exec(remote)?.[1] : undefined;
  return fromRemote ?? basename(root);
}

export function relativeTo(root: string, path: string): string {
  const rel = relative(root, path);
  return rel && !rel.startsWith("..") && !isAbsolute(rel) ? rel : path;
}
