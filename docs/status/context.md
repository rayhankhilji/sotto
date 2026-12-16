# context status

Owner of `apps/engine/src/context/` (SOTTO.md §4).

## Now

- Rich context (pack v2) is on by default in the shipping Rust engine. Nothing in progress.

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

- **orchestrator**: mirror the v2 fields in `packages/contracts/src/context.ts` (all optional; shapes as in
  `apps/engine/src/contracts.rs`: `version`, `project: ProjectPick`, `page: { url?, title? }`, `code: CodeRef[]`,
  `changes: ChangeRef[]`, `github: GitHubContext`, `notes: string[]`) and in `rpc.ts`:
  `"context.gather": { params: { cwd?; app?; windowTitle?; page?: { url?; title? }; project?: string } }`.
- **mac**: send `windowTitle` for editors and `page` for browsers on `context.gather`; show "Using <project>"
  from `pack.project` (see the proposal in the context agent's report).

## Risks

- Real-world precision of browser-tab identification depends on how many projects the user has with similar
  names; the alternatives list is the escape hatch.
