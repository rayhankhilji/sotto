# Claude desktop app (Chat, Cowork, Code tabs)

Read 2026-12-16.

## Detection

- `Claude.app`, bundle id `com.anthropic.claudefordesktop` (helper `.helper`) (cask `claude`). [1]

## Models

- Claude models (providers/anthropic.md). [2]

## Context files

- Code tab: includes Claude Code and reads the same settings as the CLI, so CLAUDE.md applies; Chat tab: none (projects/instructions live in the app). [3]

## Prompt format

- Claude profile. In the Code tab the prompt can name repo files and checks; in Chat it should ask for what to return (a diff, a file, an answer). [3]

## Pitfalls

- One bundle id covers a chat surface and a coding agent. Without the tab, assume the Code tab only when a cwd/repo was resolved for the session.

## Unknowns

- Whether the active tab is readable through Accessibility.

## Sources

1. https://formulae.brew.sh/cask/claude (read 2026-12-16)
2. https://platform.claude.com/docs/en/about-claude/models/overview (read 2026-12-16)
3. https://code.claude.com/docs/en/desktop (search summary, 2026-12-16)
