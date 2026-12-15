import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { symlink } from "node:fs/promises";
import { join } from "node:path";
import { BUDGET, cleanRemote, detectStack, encodeClaudeProject, gather, redact } from "../src/index.ts";
import { claudeTranscript, codexRollout, git, jsonl, tempDir, write } from "./fixtures.ts";

const all = { readSessions: true, readGitHub: false };
let home: { path: string; cleanup: () => Promise<void> };
let repo: string;

beforeAll(async () => {
  home = await tempDir("home");
  repo = join(home.path, "code", "sunroom");
  await write(
    join(repo, "package.json"),
    JSON.stringify({
      dependencies: { three: "^0.180.0", "@react-three/fiber": "^9" },
      devDependencies: { vite: "^7", typescript: "^5" },
    }),
  );
  await write(
    join(repo, "README.md"),
    "[![CI](https://x/badge.svg)](https://x)\n# Sunroom\n\n<p align=center>hi</p>\nA room that catches the light.\n",
  );
  await write(join(repo, "CLAUDE.md"), "Use bun. Keep scenes under 16 ms a frame.\n");
  await write(join(repo, "AGENTS.md"), "x".repeat(5000));
  await write(
    join(repo, ".cursor", "rules", "style.mdc"),
    "---\nalwaysApply: true\n---\nNo default exports.\n",
  );
  await write(join(repo, "src", "scene.ts"), "export const scene = 1;\n");
  await write(join(repo, "src", "light.ts"), "export const light = 1;\n");
  await write(join(repo, "node_modules", "three", "index.js"), "");
  await write(join(repo, ".gitignore"), "node_modules\n");
  git(repo, "init", "-q", "-b", "main");
  git(
    repo,
    "remote",
    "add",
    "origin",
    "https://someone:ghp_secretsecretsecretsecret1234@github.com/acme/sunroom.git",
  );
  git(repo, "add", ".");
  git(repo, "commit", "-q", "-m", "Add the room");
  await write(join(repo, "src", "scene.ts"), "export const scene = 2;\n");
  await write(join(repo, "notes.txt"), "draft\n");
});

afterAll(() => home.cleanup());

describe("gather: repo", () => {
  test("a full pack from a nested cwd, fast", async () => {
    const started = performance.now();
    const pack = await gather({ cwd: join(repo, "src"), config: all, home: home.path, env: {} });
    expect(performance.now() - started).toBeLessThan(300);
    const r = pack.repo;
    expect(r?.root).toBe(repo);
    expect(r?.name).toBe("sunroom");
    expect(r?.branch).toBe("main");
    expect(r?.remote).toBe("https://github.com/acme/sunroom.git");
    expect(r?.stack).toEqual(["react-three-fiber", "three.js", "vite", "typescript"]);
    expect(r?.tree).toEqual([
      ".cursor/ (1 file)",
      "src/ (2 files)",
      ".gitignore",
      "AGENTS.md",
      "CLAUDE.md",
      "package.json",
      "README.md",
    ]);
    expect(r?.readme).toBe("# Sunroom\n\nhi\nA room that catches the light.");
    expect(r?.agentInstructions?.["CLAUDE.md"]).toBe("Use bun. Keep scenes under 16 ms a frame.");
    expect(r?.agentInstructions?.["AGENTS.md"]?.length).toBeLessThanOrEqual(BUDGET.instructionFile);
    expect(r?.agentInstructions?.[".cursor/rules/style.mdc"]).toContain("No default exports.");
    expect(r?.recentCommits).toEqual([
      { sha: expect.any(String), subject: "Add the room", date: expect.any(String) },
    ]);
    expect(r?.dirty.sort()).toEqual(["notes.txt", "src/scene.ts"]);
    expect(pack.gatheredAt).toMatch(/^\d{4}-\d\d-\d\dT/);
  });

  test("no cwd, or a cwd outside any project, gives an empty pack instead of throwing", async () => {
    expect(await gather({ config: all, home: home.path, env: {} })).toEqual({
      gatheredAt: expect.any(String),
    });
    const nowhere = await gather({
      cwd: join(home.path, "missing", "dir"),
      config: all,
      home: home.path,
      env: {},
    });
    expect(nowhere.repo).toBeUndefined();
  });

  test("app and selection pass through; the selection is redacted and trimmed", async () => {
    const pack = await gather({
      cwd: repo,
      app: { name: "Ghostty", agent: "claude-code" },
      selection: `token=abcdef123456 ${"y".repeat(3000)}`,
      config: { readSessions: false, readGitHub: false },
      home: home.path,
      env: {},
    });
    expect(pack.app).toEqual({ name: "Ghostty", agent: "claude-code" });
    expect(pack.selection?.startsWith("token=[redacted]")).toBe(true);
    expect(pack.selection?.length).toBeLessThanOrEqual(BUDGET.selection);
    expect(pack.session).toBeUndefined();
  });
});

describe("gather: sessions", () => {
  test("reads the latest Claude Code transcript for the repo: human turns, text, one-line tools", async () => {
    const dir = join(home.path, ".claude", "projects", encodeClaudeProject(repo));
    await write(
      join(dir, "old.jsonl"),
      jsonl([{ type: "user", message: { role: "user", content: "stale" } }]),
      new Date(Date.now() - 60_000),
    );
    await write(join(dir, "current.jsonl"), jsonl(claudeTranscript(repo)));
    const pack = await gather({ cwd: repo, config: all, home: home.path, env: {} });
    expect(pack.session).toEqual({
      agent: "claude-code",
      recentTurns: [
        { role: "user", text: "add a sunlit room scene" },
        { role: "assistant", text: "I'll add a room with a directional light." },
        { role: "tool", text: "Edit: src/scene.ts · Bash: Start dev server" },
        { role: "assistant", text: "The room renders. The far wall uses ambient light only." },
        { role: "user", text: "no, the light is still flat. export KEY=[redacted]" },
      ],
    });
    expect(JSON.stringify(pack.session)).not.toContain("private reasoning");
  });

  test("the app's agent picks which session store to read", async () => {
    const day = join(home.path, ".codex", "sessions", "2026", "12", "15");
    await write(join(day, "rollout-2026-12-15T10-00-00-t1.jsonl"), jsonl(codexRollout(repo)));
    const pack = await gather({ cwd: repo, app: { agent: "codex" }, config: all, home: home.path, env: {} });
    expect(pack.session).toEqual({
      agent: "codex",
      recentTurns: [
        { role: "user", text: "make the synth pad warmer" },
        { role: "tool", text: "shell: npm test · apply_patch: src/synth.ts" },
        { role: "assistant", text: "Lowered the filter cutoff and added chorus." },
      ],
    });
  });

  test("compressed Codex rollouts and CODEX_HOME are supported", async () => {
    const codexHome = join(home.path, "alt-codex");
    const day = join(codexHome, "sessions", "2026", "12", "15");
    const bytes = Bun.zstdCompressSync(new TextEncoder().encode(jsonl(codexRollout(repo))));
    await write(join(day, "rollout-2026-12-15T11-00-00-t2.jsonl.zst"), "");
    await Bun.write(join(day, "rollout-2026-12-15T11-00-00-t2.jsonl.zst"), bytes);
    const pack = await gather({
      cwd: repo,
      app: { agent: "codex" },
      config: all,
      home: home.path,
      env: { CODEX_HOME: codexHome },
    });
    expect(pack.session?.recentTurns.at(-1)?.text).toBe("Lowered the filter cutoff and added chorus.");
  });

  test("a transcript under a parent dir counts only if its recent cwd is inside the repo", async () => {
    const other = await tempDir("other");
    const otherRepo = join(other.path, "proj", "game");
    await write(join(otherRepo, "project.godot"), "config_version=5\n");
    const parent = join(other.path, ".claude", "projects", encodeClaudeProject(join(other.path, "proj")));
    await write(join(parent, "a.jsonl"), jsonl(claudeTranscript(join(other.path, "proj", "elsewhere"))));
    let pack = await gather({ cwd: otherRepo, config: all, home: other.path, env: {} });
    expect(pack.repo?.stack).toEqual(["godot"]);
    expect(pack.session).toBeUndefined();
    await write(join(parent, "b.jsonl"), jsonl(claudeTranscript(otherRepo)));
    pack = await gather({ cwd: otherRepo, config: all, home: other.path, env: {} });
    expect(pack.session?.agent).toBe("claude-code");
    await other.cleanup();
  });

  test("a sibling repo whose name extends this one's is not mistaken for a session inside it", async () => {
    const other = await tempDir("sibling");
    const app = join(other.path, "code", "app");
    const sibling = join(other.path, "code", "app-two");
    await write(join(app, "go.mod"), "module app\n");
    await write(join(sibling, "go.mod"), "module app-two\n");
    // "/code/app-two" and "/code/app/two" encode to the same project dir name prefix.
    const projects = join(other.path, ".claude", "projects");
    await write(join(projects, encodeClaudeProject(sibling), "s.jsonl"), jsonl(claudeTranscript(sibling)));
    let pack = await gather({ cwd: app, config: all, home: other.path, env: {} });
    expect(pack.session).toBeUndefined();
    const inside = join(app, "pkg");
    await write(join(projects, encodeClaudeProject(inside), "s.jsonl"), jsonl(claudeTranscript(inside)));
    pack = await gather({ cwd: app, config: all, home: other.path, env: {} });
    expect(pack.session?.agent).toBe("claude-code");
    await other.cleanup();
  });

  test("old sessions are ignored, and readSessions: false reads nothing", async () => {
    const other = await tempDir("aged");
    const r = join(other.path, "r");
    await write(join(r, "go.mod"), "module r\n");
    const dir = join(other.path, ".claude", "projects", encodeClaudeProject(r));
    await write(join(dir, "s.jsonl"), jsonl(claudeTranscript(r)), new Date(Date.now() - 7 * 3600_000));
    expect((await gather({ cwd: r, config: all, home: other.path, env: {} })).session).toBeUndefined();
    await write(join(dir, "t.jsonl"), jsonl(claudeTranscript(r)));
    expect((await gather({ cwd: r, config: all, home: other.path, env: {} })).session).toBeDefined();
    expect(
      (
        await gather({
          cwd: r,
          config: { readSessions: false, readGitHub: false },
          home: other.path,
          env: {},
        })
      ).session,
    ).toBeUndefined();
    await other.cleanup();
  });
});

describe("stack detection", () => {
  test("engines, Unity, Xcode, Rust, Python with Blender", async () => {
    const t = await tempDir("stacks");
    await write(join(t.path, "unity", "ProjectSettings", "ProjectVersion.txt"), "m_EditorVersion: 6000.0\n");
    await write(join(t.path, "unity", "Assets", "a.cs"), "");
    await write(join(t.path, "rs", "Cargo.toml"), '[dependencies]\nbevy = "0.16"\n');
    await write(join(t.path, "py", "pyproject.toml"), '[project]\ndependencies = ["numpy>=2"]\n');
    await write(join(t.path, "py", "addon.py"), "import bpy\n");
    await write(join(t.path, "mac", "App.xcodeproj", "project.pbxproj"), "");
    const stack = async (d: string) => {
      const { readdir } = await import("node:fs/promises");
      return detectStack(join(t.path, d), await readdir(join(t.path, d)));
    };
    expect(await stack("unity")).toEqual(["unity"]);
    expect(await stack("rs")).toEqual(["bevy", "rust"]);
    expect(await stack("py")).toEqual(["blender", "numpy", "python"]);
    expect(await stack("mac")).toEqual(["xcode", "swift"]);
    await t.cleanup();
  });
});

describe("uncommitted files", () => {
  test("names with spaces or accents and renames come through as real paths", async () => {
    const t = await tempDir("dirty");
    const r = join(t.path, "r");
    await write(join(r, "go.mod"), "module r\n");
    await write(join(r, "old.ts"), "a\n");
    await write(join(r, "a b.ts"), "a\n");
    git(r, "init", "-q", "-b", "main");
    git(r, "add", ".");
    git(r, "commit", "-q", "-m", "init");
    git(r, "mv", "old.ts", "new.ts");
    await write(join(r, "a b.ts"), "b\n");
    await write(join(r, "café.ts"), "c\n");
    const pack = await gather({ cwd: r, config: all, home: t.path, env: {}, budgetMs: 3000 });
    expect(pack.repo?.dirty.sort()).toEqual(["a b.ts", "café.ts", "new.ts"]);
    await t.cleanup();
  });
});

describe("untrusted repos", () => {
  test("instruction files that are pipes or devices are skipped, not read", async () => {
    const t = await tempDir("special");
    const r = join(t.path, "cloned");
    await write(join(r, "go.mod"), "module cloned\n");
    // A cloned repo can carry symlinks; one to a pipe (or /dev/stdin, the daemon's RPC channel) must not be opened.
    const fifo = join(t.path, "pipe");
    Bun.spawnSync(["mkfifo", fifo]);
    await symlink(fifo, join(r, "CLAUDE.md"));
    await symlink("/dev/zero", join(r, "AGENTS.md"));
    await symlink("/dev/zero", join(r, "README.md"));
    const started = performance.now();
    const pack = await gather({ cwd: r, config: all, home: t.path, env: {}, budgetMs: 3000 });
    expect(performance.now() - started).toBeLessThan(1000);
    expect(pack.repo?.agentInstructions).toBeUndefined();
    expect(pack.repo?.readme).toBeUndefined();
    await t.cleanup();
  });
});

describe("privacy helpers", () => {
  test("redact strips keys, bearer tokens and assignments but keeps prose", () => {
    expect(redact("use sk-ant-api03-abcdefghijklmnopqrstuvwxyz now")).toBe("use [redacted] now");
    expect(redact('-H "Authorization: Bearer abcdefghijklmnop1234"')).toBe(
      '-H "Authorization: Bearer [redacted]"',
    );
    expect(redact("- **Password:** `magnet-heron-sierra`")).toBe("- **Password:** [redacted]");
    expect(redact("the token budget is fine")).toBe("the token budget is fine");
    expect(redact("curl https://api.stripe.com/v1/charges -u sk_live_51Habcdefghijklmnopqrstuv:")).toBe(
      "curl https://api.stripe.com/v1/charges -u [redacted]:",
    );
    for (const token of [
      "whsec_abcdefghijklmnopqrstuvwxyz012345",
      "npm_abcdefghijklmnopqrstuvwxyz0123456789",
      "hf_abcdefghijklmnopqrstuvwxyzABCDEFGH",
      "glpat-abcdefghijklmnopqrst",
    ]) {
      expect(redact(`pasted ${token} here`)).toBe("pasted [redacted] here");
    }
  });

  test("remotes lose embedded credentials", () => {
    expect(cleanRemote("https://u:p@github.com/a/b.git")).toBe("https://github.com/a/b.git");
    expect(cleanRemote("git@github.com:a/b.git")).toBe("git@github.com:a/b.git");
  });
});
