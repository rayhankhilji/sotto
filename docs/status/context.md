# context status

Owner of `apps/engine/src/context/` (SOTTO.md §4).

## Now

- Rich context (pack v2) is on by default in the shipping Rust engine. Nothing in progress.
- `pack.model`: the model the user's agent runs, read locally; the compiler tunes for it when the request names
  none (2026-12-17).

## Done

- **Pack v2 (2026-12-16).** New `ContextPack` fields, all optional: `version`, `project`, `page`, `code`,
  `changes`, `github`, `notes` (shapes in `apps/engine/src/contracts.rs`). `rich: Some(false)` gives the v1 pack.
  - `tokens.rs`: ramble → stems, identifier splits, adjacent words run together, file names said aloud
    ("auth dot ts"), issue numbers, concept synonyms (weighted lower).
  - `index.rs`: `.git/index` v2–v4 parser (agrees with `git ls-files`; split/sparse indexes fall back to it),
    HEAD sha with packed refs, recent commits' files (bulk commits skipped), cached per index stamp / HEAD.
  - `symbols.rs`: regex definitions for TS/JS, Swift, Rust, Python, Go, Ruby, JVM/C#, C-family, shaders, PHP,
    GDScript, Lua, Elixir, Zig, SQL, CSS. Index (paths first, then symbols) built in the background from the
    key-down gather; files git saw unchanged keep their symbols on a rebuild.
  - `relevance.rs`: idf-weighted path and symbol scores, coverage of what was said, words that already name a
    file count less elsewhere, recency / PR files / failing-check annotations as lifts, a failing test's
    imported code under test, quoted definition lines (redacted).
  - `project.rs`: editor titles (VS Code, Cursor, Windsurf, Zed, Xcode, JetBrains formats) against the editors'
    own workspace lists; browser tabs against recent Claude Code / Codex projects, editor workspaces and git
    repos under code folders, by repo URL (GitHub, Devin, Codex cloud titles), name in title or ramble, a file
    only one project has, recency. Threshold 0.6; below it no repo, a note, and alternatives.
  - `github.rs`: REST over `net.rs`, token from env / gh hosts.yml / `gh auth token`, ETags, rate-limit stop,
    background snapshot per repo and branch (60 s fresh with a token, 10 min without).
  - `rich.rs`: gather, compile-time `focus`, one 24k-character budget filled by priority.
  - `cite.rs`: what the compiler takes from v2 (intent blocks, fidelity grounding, cited lines, files); wired
    into `core/intent.rs`, `core/fidelity.rs`, `core/compile.rs` with a few lines each, no-ops for v1 packs.
  - `cli/runtime.rs` and `cli/daemon.rs`: `context.gather` accepts `windowTitle`, `page`, `project`;
    `compile.run` runs `focus` on the pack before compiling.
  - Verified: `cargo test` (223, of which 15 rich end-to-end tests on synthetic repos and recorded GitHub
    responses in `apps/engine/tests/fixtures/github`), `cargo clippy -D warnings`, `cargo fmt --check`,
    `bun run check`, `scripts/e2e.sh` (16) and `bun test apps/cli` (42) against the release binary, and a
    real daemon gather on this repo (GitHub snapshot fetched through the proxy on the second press).

- **Detected model (2026-12-17).** `context/model.rs` fills `ContextPack.model = { id, source:
  session|statusline|config|default, harness, observedAt }` for the harness the user is in (`context.gather`'s
  new `harness` param, else the app's agent, else the session's), and `compile.run` / `compile.retarget` read
  it again for the request's target. `core/compile.rs` uses it only when neither the user's agent preference
  nor `Target.model` names one, and only if it was read for the target's harness; `catalog::resolve` is
  unchanged.
  - Freshest first: a session reply or status line under 6 h old (the newer wins), else the config file, else
    a reply under 14 days old, else the catalog default for the harness. Placeholders (`default`, `auto`,
    `<synthetic>`) are no signal.
  - Claude Code: `message.model` of the latest main-thread assistant line in the project's transcript; the
    status line (the `usage-statusline` hook now also keeps `model.id` per project, keyed by an FNV hash of
    the launch dir, current dir and repo root, never the path); `env.ANTHROPIC_MODEL`, then `model`, in
    `.claude/settings.local.json`, `.claude/settings.json`, `~/.claude/settings.json`.
  - Codex: the latest `turn_context` line's `payload.model` in the project's rollout; `config.toml`'s active
    `profile`'s model, else `model`.
  - Gemini CLI / Qwen Code: `model.name` (or a flat `model`) in the project's then the user's
    `.gemini`/`.qwen` `settings.json`. OpenCode: `model` in `.opencode/opencode.json(c)`, `opencode.json(c)`,
    `~/.config/opencode/`. Crush: `models.large.model` in `.crush/crush.json`, `.crush.json`, `crush.json`, the
    global data then config file. Kimi Code: `default_model` through `[models."<alias>"] model` in
    `~/.kimi-code/config.toml`, else `~/.kimi/config.toml`. Copilot CLI: `model` in
    `.github/copilot/settings.json`, then `~/.copilot/settings.json`. Grok Build CLI: `[models] default` through
    `[model."<name>"] model` in `~/.grok/config.toml`.
  - Not read: Amp (routes models itself), Cursor CLI (config not documented), the Grok Build (Cursor) app and
    other SQLite stores, Gemini CLI chat logs (project dirs are hashed with SHA-256 or a registry; settings
    cover the explicit choice).
  - Verified: 18 tests on synthetic homes (one per source, precedence, staleness, the status-line capture
    keeping nothing but the model, the compiler's layout following the detected model on a model-led
    harness); a real daemon gather on this machine read `claude-opus-5-5` from this session's transcript.
    Gather p50 18.8 ms / p95 20.7 ms with detection, as without.

- **Multi-model harnesses (2026-12-17).** `pack.model` now also covers the Grok Build app (`cursor`),
  `cursor-cli`, T3 Code and Paradev. Sources are cited in `research/targets/harnesses/*.md` under "Model in use".
  - Grok Build app: the Agent's model (`aiSettings.modelConfig.composer.modelName`, else `composerModel`) from
    the one settings value in `Cursor/User/globalStorage/state.vscdb`. It is read by `context/sqlite.rs`, a
    read-only SQLite file reader with no library: it handles B-trees, overflow pages and committed WAL frames
    (checked by salts and checksums), and has a 16k-page budget, a 60 ms deadline and a 4 MB value cap. It never
    writes. The result is cached per file stamp. A lookup in a 207 MB file takes under 1 ms. The release binary
    grew by 15.5 KB.
  - `cursor-cli`: `model.displayModelId`, else `model.modelId`, in `~/.cursor/cli-config.json`
    (`CURSOR_CONFIG_DIR`). Cursor's Auto ids (`auto…`) name no model.
  - T3 Code: `defaultModelSelection.model` in `~/.t3/userdata/settings.json` (`T3CODE_HOME`). The newer of that
    and this project's latest Claude Code or Codex transcript wins. Paradev uses the transcripts only.
  - Not read, because no source confirms a location: Devin Desktop (catalog default `swe-1.6` stays), and T3
    Code's and Paradev's `localStorage`, which sits next to prompt drafts. Web tabs (`grok-build-web`, `t3-chat`)
    have no local store; the Mac app's picker read covers them.
  - `project.rs` now reads the editors' recent folders the same way (`history.recentlyOpenedPathsList` only)
    instead of loading the whole `state.vscdb`.

- **Several Chrome sessions, one repo each (2026-12-17).** Cause: a claude.ai/code session's address
  (`/code/session_…`) and title ("Claude Code") don't name its repo, so every session fell back to "most recent
  project" at 0.35. That's under the 0.6 bar, so no session got repo context, and all of them got the same guess.
  The Mac app's `ProjectMemory` also keyed tabs by host and title, which carried one session's pick into the next.
  - New optional `page.repo` on `context.gather` (packages/contracts `PageRef`, `contracts.rs`, Swift
    `BrowserPage`). The Mac picker read (`ModelPicker.read`, the same 400 nodes and 30 ms) also returns an
    `owner/repo` button label on claude.ai/code, chatgpt.com/codex, Devin and Jules. `page_repo` prefers it:
    0.97–0.99, "page shows owner/repo".
  - `ProjectMemory` keys session hosts (claude.ai, chatgpt.com, chat.openai.com, app.devin.ai,
    jules.google.com) by host and path.
  - The daemon logs each browser gather's pick to stderr: host and path without the query, the shown repo, the
    pick, its confidence and its reason. It never logs prompt text.
  - Not grounded: the AX shapes of those composers. The docs don't show the controls and the apps aren't open
    source, so the Swift fixtures are synthetic until recorded on a Mac.

## Measured (Linux x64, release, `cargo test --release -- --ignored bench_large_repo --nocapture`)

Synthetic repo, 50,002 tracked files, n = 30:

|                                           | p50      | p95      |
| ----------------------------------------- | -------- | -------- |
| v1 gather (before)                        | 89.4 ms  | 93.6 ms  |
| v2 gather at key-down                     | 85.5 ms  | 90.1 ms  |
| v2 focus at compile (ramble known)        | 15.3 ms  | 16.0 ms  |
| v2 gather with the ramble (CLI, one shot) | 102.0 ms | 108.3 ms |

The first press on a never-seen 50k-file repo indexes paths in the background and symbols in 0.6 s; a
compile that comes earlier than that gets no code and a note. GitHub fetches never count against the budget.

## Decisions

- Unresolved review comments without GraphQL: not outdated (`line`/`position` non-null) and the PR author did
  not reply last. Change requests' overall bodies come first.
- Issue title matching is local (against the cached open list); only numbers the user said go to GitHub.
- `state.vscdb` is SQLite: read as raw bytes for `"folderUri":"file:///…"`, no SQLite dependency.
- A single word in a vague tab ("onboarding") does not pick a project; a multi-word name, an identifier or a
  file name that exists in exactly one recent project does.

## Asks

- **orchestrator** (2026-12-17, done in the contracts commit after d0fec6e): mirror `pack.model` and the `harness` gather param:

  ```diff
  --- packages/contracts/src/context.ts
     /** What was left out and why, in plain words. */
     notes?: string[];
  +  /** The model the user's agent runs, read from its own local files; the compiler tunes for it when the request names none. */
  +  model?: ModelPick;
   }
  +
  +export interface ModelPick {
  +  /** As the agent wrote it: "claude-opus-5-5", "gpt-6.2-sol", "anthropic/claude-sonnet-5-5". */
  +  id: string;
  +  source: "session" | "statusline" | "config" | "default";
  +  /** The catalog harness it was read for. */
  +  harness: string;
  +  /** ISO 8601: when the reply, status line or file was written. */
  +  observedAt?: string;
  +}
  --- packages/contracts/src/rpc.ts
  -    params: { cwd?: string; app?: AppContext; windowTitle?: string; page?: PageRef; project?: string };
  +    params: { cwd?: string; app?: AppContext; windowTitle?: string; page?: PageRef; project?: string; harness?: string };
  ```

- **mac**: send the detected catalog harness id as `harness` on `context.gather`; send web-chat models read from
  the page as `Target.model` (an explicit model always wins). Optionally show `pack.model` beside the project chip.
- **profiles**: Claude Code's config may hold aliases (`opus`, `sonnet`, `haiku`, `opusplan`, `sonnet[1m]`);
  today they match only the generic Claude family entry. Session and status-line ids are full ids.

- **orchestrator**: mirror the v2 fields in `packages/contracts/src/context.ts` (all optional; shapes as in
  `apps/engine/src/contracts.rs`: `version`, `project: ProjectPick`, `page: { url?, title? }`, `code: CodeRef[]`,
  `changes: ChangeRef[]`, `github: GitHubContext`, `notes: string[]`) and in `rpc.ts`:
  `"context.gather": { params: { cwd?; app?; windowTitle?; page?: { url?; title? }; project?: string } }`.
- **mac**: send `windowTitle` for editors and `page` for browsers on `context.gather`; show "Using <project>"
  from `pack.project` (see the proposal in the context agent's report).

## Risks

- Real-world precision of browser-tab identification depends on how many projects the user has with similar
  names; the alternatives list is the escape hatch.
