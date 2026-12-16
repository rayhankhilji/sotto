# Warp (terminal with built-in agent)

Read 2026-12-16.

## Detection

- `dev.warp.Warp-Stable`, `dev.warp.Warp-Preview` (casks `warp`, `warp@preview`; existing catalog lists Warp as a terminal). `Warp Agent CLI` installs `warp`. [1][2]

## Models

- Not stated on the rules page. Unknown.

## Context files

- `AGENTS.md` default (global `~/.agents/AGENTS.md`); `WARP.md` still supported and wins if both exist; `/init` can link `CLAUDE.md`, `.cursorrules`, `AGENT.md`, `GEMINI.md`, `.clinerules`, `.windsurfrules`, `.github/copilot-instructions.md`. [3]

## Prompt format

- Generic Markdown.

## Pitfalls

- Warp is both a terminal (where a CLI agent may run) and an agent. If a CLI agent is the foreground process, profile that agent; otherwise Warp's own agent.

## Unknowns

- Models.

## Sources

1. https://formulae.brew.sh/cask/warp (read 2026-12-16)
2. https://formulae.brew.sh/cask/warp-agent-cli (read 2026-12-16)
3. https://docs.warp.dev/agent-platform/capabilities/rules (read 2026-12-16)
