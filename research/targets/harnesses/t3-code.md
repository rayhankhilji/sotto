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

## Sources

1. https://raw.githubusercontent.com/pingdotgg/t3code/main/AGENTS.md (read 2026-12-16)
2. https://github.com/pingdotgg/t3code (clone of main, 2026-12-16: `apps/desktop/package.json` productName "T3 Code (Beta)", `DESKTOP_APP_ID = "com.t3tools.t3code"`)
3. https://formulae.brew.sh/cask/t3-code (read 2026-12-16)
