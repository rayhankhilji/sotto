import { stat } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";
import { findRoot, gitDirs, readRemote, repoName } from "./repo.ts";
import { listDir } from "./stack.ts";

/** Folders whose children are a monorepo's own packages. */
const WORKSPACES = ["packages", "apps", "crates", "libs", "services", "modules"];
/** Package names too generic to be worth protecting as a spelling. */
const GENERIC = new Set(
  "app apps api cli client common config core docs examples lib libs mac ios android server shared src test tests ui utils web www site types scripts tools".split(
    " ",
  ),
);

/**
 * Names this project uses that a speaker might say and a transcriber might mangle: the repo's name and
 * its workspace packages. Suggestions only; the caller decides what to keep. Never throws.
 */
export async function projectNames(cwd: string, home = homedir()): Promise<string[]> {
  const root = await findRoot(cwd, home);
  if (!root) return [];
  const dirs = await gitDirs(root);
  const names = [repoName(root, dirs ? await readRemote(dirs) : undefined)];
  for (const workspace of WORKSPACES) {
    for (const entry of await listDir(join(root, workspace))) {
      if (entry.startsWith(".") || GENERIC.has(entry.toLowerCase())) continue;
      if (await isDir(join(root, workspace, entry))) names.push(entry);
    }
  }
  const seen = new Set<string>();
  return names.filter((n) => n.length > 2 && !seen.has(n.toLowerCase()) && seen.add(n.toLowerCase()));
}

async function isDir(path: string): Promise<boolean> {
  try {
    return (await stat(path)).isDirectory();
  } catch {
    return false;
  }
}
