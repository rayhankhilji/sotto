import { afterAll, beforeAll, expect, test } from "bun:test";
import { mkdir } from "node:fs/promises";
import { join } from "node:path";
import { projectNames } from "../src/index.ts";
import { tempDir, write } from "./fixtures.ts";

let home: { path: string; cleanup: () => Promise<void> };

beforeAll(async () => {
  home = await tempDir("names");
  const repo = join(home.path, "code", "moss-runner");
  await write(join(repo, "package.json"), "{}");
  await write(
    join(repo, ".git", "config"),
    '[remote "origin"]\n\turl = git@github.com:someone/MossRunner.git\n',
  );
  for (const dir of [
    "packages/levelkit",
    "packages/core",
    "apps/web",
    "apps/editor-pro",
    "packages/.cache",
  ]) {
    await mkdir(join(repo, dir), { recursive: true });
  }
  await write(join(repo, "packages", "notes.md"), "not a package");
});
afterAll(() => home.cleanup());

test("suggests the repo name (from the remote) and its own workspace packages, not generic ones", async () => {
  const names = await projectNames(join(home.path, "code", "moss-runner", "packages", "levelkit"), home.path);
  expect(names.sort()).toEqual(["MossRunner", "editor-pro", "levelkit"]);
});

test("outside any project there is nothing to suggest", async () => {
  expect(await projectNames(home.path, home.path)).toEqual([]);
});
