import { cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import type { SottoConfig } from "@sotto/contracts";

export const ROOT = resolve(import.meta.dir, "../../..");

/**
 * How to run `sotto`: the compiled binary from `SOTTO_BIN` (what CI and scripts/e2e.sh use), else the CLI
 * from source via the `bin` entry in apps/cli/package.json. Null while the CLI isn't on the branch, so the
 * suites report themselves skipped instead of failing for a missing piece.
 */
export function sottoCommand(): string[] | null {
  const bin = process.env.SOTTO_BIN;
  if (bin) {
    if (!existsSync(bin))
      throw new Error(
        `SOTTO_BIN=${bin} doesn't exist. Build it with cargo build --release --manifest-path apps/engine/Cargo.toml.`,
      );
    return [resolve(bin)];
  }
  const pkgPath = join(ROOT, "apps/cli/package.json");
  if (!existsSync(pkgPath)) return null;
  const pkg = JSON.parse(readFileSync(pkgPath, "utf8")) as { bin?: string | Record<string, string> };
  const entry = typeof pkg.bin === "string" ? pkg.bin : pkg.bin?.sotto;
  if (!entry) return null;
  return [process.execPath, join(ROOT, "apps/cli", entry)];
}

export interface Sandbox {
  /** A throwaway HOME so config, sessions and keys never touch the real machine. */
  home: string;
  /** A git repo copied from tests/e2e/fixtures/glow-garden with one commit and one uncommitted change. */
  repo: string;
  env: Record<string, string>;
  dispose(): void;
}

/**
 * Env for a hermetic run: no provider keys leak in from the host; the fake model is the only compatible
 * server. `config` is written where the CLI reads it ($XDG_CONFIG_HOME/sotto/config.json), for entry points
 * like `sotto mcp` that have no config.set call.
 */
export function sandbox(extraEnv: Record<string, string> = {}, config?: Partial<SottoConfig>): Sandbox {
  const base = mkdtempSync(join(tmpdir(), "sotto-e2e-"));
  const home = join(base, "home");
  const repo = join(base, "glow-garden");
  mkdirSync(home, { recursive: true });
  cpSync(join(import.meta.dir, "../fixtures/glow-garden"), repo, { recursive: true });

  const git = (...args: string[]) => {
    const r = Bun.spawnSync(["git", ...args], {
      cwd: repo,
      env: { PATH: process.env.PATH ?? "", HOME: home, GIT_CONFIG_NOSYSTEM: "1" },
    });
    if (r.exitCode !== 0) throw new Error(`git ${args.join(" ")} failed: ${r.stderr.toString()}`);
  };
  git("init", "-q", "-b", "main");
  git("-c", "user.name=E2E", "-c", "user.email=e2e@example.invalid", "add", ".");
  git(
    "-c",
    "user.name=E2E",
    "-c",
    "user.email=e2e@example.invalid",
    "commit",
    "-q",
    "-m",
    "Walkable garden at dusk",
  );
  writeFileSync(join(repo, "src/fireflies.ts"), "export const FIREFLY_COUNT = 40;\n");

  const env: Record<string, string> = {
    PATH: process.env.PATH ?? "",
    HOME: home,
    XDG_CONFIG_HOME: join(home, ".config"),
    XDG_DATA_HOME: join(home, ".local/share"),
    XDG_CACHE_HOME: join(home, ".cache"),
    TMPDIR: tmpdir(),
    NO_COLOR: "1",
    ...extraEnv,
  };
  if (config) {
    mkdirSync(join(home, ".config/sotto"), { recursive: true });
    writeFileSync(join(home, ".config/sotto/config.json"), JSON.stringify(config, null, 2));
  }
  return { home, repo, env, dispose: () => rmSync(base, { recursive: true, force: true }) };
}
