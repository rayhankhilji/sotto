# Paradev, formerly Superset (desktop, CLI, mobile)

Read 2026-12-16. Verified from the repo and Homebrew.

## What it is

- "The open-source workspace for Claude Code, Codex, and any coding agent": parallel agents, one git worktree and branch per task, terminals, review and browser preview. MIT. Owner: the `paradevai` GitHub organisation; site paradev.com, docs docs.paradev.com. Renamed from Superset (`superset` still works as a CLI alias). Press reports an $11.5M seed led by Union Square Ventures (unverified). [1][2][4]
- It "does not proxy model calls": agents use the user's own subscriptions and keys. [1]

## Detection

- Desktop `Paradev.app`, bundle id `com.superset.desktop` (cask `paradev`, old token `superset`; `appId` in `apps/desktop/electron-builder.ts`). macOS arm64/x64; Linux AppImage experimental; no Windows. CLI `paradev` / `superset`. [1][2][3]

## Models

- Whatever the wrapped agent runs. Built-in agents: Amp, Antigravity CLI, Claude Code, Codex CLI, Cursor Agent, Droid, fx, Gemini CLI, GitHub Copilot, Grok, Hermes, Muse Code, Devin, Kimi Code, Kiro, Mastra Code, Mistral Vibe, Oh My Pi, OpenCode, Pi, Polygraph. [1]

## Context files

- The inner agent's own; Paradev's README does not mention AGENTS.md or CLAUDE.md. [1]

## Prompt format

- Profile by the inner agent; each Paradev task is a terminal running a CLI agent, so terminal process detection under the Paradev app pid can identify it (same approach as the existing `TerminalResolver`). Engineering inference, not verified on a Mac.

## Pitfalls

- Bundle id still says "superset"; the name "Superset" also belongs to Apache Superset (unrelated). [1]

## Unknowns

- Whether Paradev's terminals expose a tty that `TerminalResolver` can walk.

## Sources

1. https://raw.githubusercontent.com/ParadevAI/Paradev/main/README.md (read 2026-12-16)
2. https://raw.githubusercontent.com/paradevai/paradev/main/apps/desktop/electron-builder.ts (read 2026-12-16: `appId: "com.superset.desktop"`)
3. https://formulae.brew.sh/cask/paradev (read 2026-12-16)
4. https://magica.com/news/paradev-seed-funding-coding-agent-workspace (search result; press)
