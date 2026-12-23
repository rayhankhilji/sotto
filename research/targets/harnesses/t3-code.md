# T3 Code (desktop, web, mobile)

Read 2026-12-16. Verified from the repo and Homebrew.

## What it is

- Open-source (MIT) GUI for coding agents by Theo Browne and Julius Marminge (Ping Labs, `pingdotgg/t3code`). It has no agent of its own: "A Node WebSocket server wraps provider CLIs and agents." Bring-your-own-subscription. [1][2]
- Not the same product as T3 Chat (`t3.chat`, harnesses/t3-chat.md).

## Detection

- Desktop: Electron, `T3 Code (Beta).app`, bundle id `com.t3tools.t3code` (`DESKTOP_APP_ID` in `scripts/build-desktop-artifact.ts`; prefs path in cask `t3-code`). Dev builds `com.t3tools.t3code.dev`. [2][3]
- Web client: `app.t3.codes`. CLI: `t3` (cask `t3-code-cli`) hosts the server. [1][3]

## Models

- Whatever the wrapped agent runs: Codex, Claude Code, Cursor, Grok, OpenCode, Antigravity, Kiro, Pi, Muse Code, fx. [1]

## Context files

- The wrapped agent's own (CLAUDE.md for Claude Code, AGENTS.md for Codex…). T3 Code adds none.

## Prompt format

- Profile by the inner agent. When unknown, generic Markdown that is safe for every agent: outcome first, files as backtick paths, Done when.

## Pitfalls

- One window can hold threads for different agents; the bundle id does not say which. The window title or thread label may (unverified).

## Unknowns

- Whether the window title carries the active provider.

## Model in use (local, read 2026-12-17)

- Server settings: `<t3-home>/userdata/settings.json`, `~/.t3/userdata/settings.json` by default, `T3CODE_HOME` for another base dir. Its `defaultModelSelection` is `{ instanceId, model }`; per-project overrides are keyed by T3's project id, which a path can't be mapped to without its database, so they are not read. [4][5][6]
- "Remembered defaults" (the last provider and model for new threads) live in the web client's `localStorage` next to composer drafts (`t3code:composer-drafts:v1`, `stickyModelSelectionByProvider`). Drafts are prompt text, so Sotto does not read that store. [7][8]
- Threads run the wrapped agents with their own homes by default (Codex instances can point at another `CODEX_HOME`), so this project's latest Claude Code or Codex transcript says which model a thread ran. Sotto takes the newer of that and the default selection. [9]
- The settings file can hold API keys (`cloudSpeechCredentials`); Sotto reads only `defaultModelSelection.model`.
- Sotto: `context/model.rs` (`t3-code`).

## Sources

1. https://raw.githubusercontent.com/pingdotgg/t3code/main/AGENTS.md (read 2026-12-16)
2. https://github.com/pingdotgg/t3code (clone of main, 2026-12-16: `apps/desktop/package.json` productName "T3 Code (Beta)", `DESKTOP_APP_ID = "com.t3tools.t3code"`)
3. https://formulae.brew.sh/cask/t3-code (read 2026-12-16)
4. https://raw.githubusercontent.com/pingdotgg/t3code/main/docs/user/tools.md (read 2026-12-17: "`<t3-home>/userdata/settings.json` (`~/.t3/userdata/settings.json` by default)")
5. https://raw.githubusercontent.com/pingdotgg/t3code/main/docs/user/diagnostics.md (read 2026-12-17: "`--base-dir <path>` (or set `T3CODE_HOME`)")
6. https://raw.githubusercontent.com/pingdotgg/t3code/main/packages/contracts/src/settings.ts and `modelSelection.ts` (read 2026-12-17: `defaultModelSelection: NullOr(ModelSelection)`, `{ instanceId, model, options? }`)
7. https://raw.githubusercontent.com/pingdotgg/t3code/main/docs/user/composer.md (read 2026-12-17: "remembers your last provider, model, and options for new threads")
8. https://raw.githubusercontent.com/pingdotgg/t3code/main/apps/web/src/composerDraftStore.ts (read 2026-12-17: `COMPOSER_DRAFT_STORAGE_KEY`, `localStorage`, `stickyModelSelectionByProvider`)
9. https://raw.githubusercontent.com/pingdotgg/t3code/main/docs/user/providers-codex.md (read 2026-12-17: Codex instances and `CODEX_HOME`)
