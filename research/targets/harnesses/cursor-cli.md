# Cursor CLI, `cursor-agent` (terminal)

Read 2026-12-16.

## Detection

- Binary `cursor-agent` (cask `cursor-cli`, version 2026.12.15 at read time). [1][2]

## Models

- Same picker as the Grok Build (formerly Cursor) app; see harnesses/cursor.md.

## Context files

- `.cursor/rules/*.mdc` and `AGENTS.md` (shared with the app). [3]

## Prompt format

- Cursor profile: plain Markdown, `@file` mentions only when files are known. [4]

## Pitfalls

- After the rename the TUI `grok` carries Cursor's harness; `cursor-agent` may be phased out. Unverified.

## Unknowns

- Whether `cursor-agent` remains a separate product after 2026-11-30.

## Sources

1. https://formulae.brew.sh/cask/cursor-cli (read 2026-12-16)
2. apps/mac/Sources/SottoKit/Detection/AppDetection.swift (repo)
3. https://docs.grok.com/build/agents-window/rules (read 2026-12-16)
4. https://docs.grok.com/build/agents-window/agent/prompting (read 2026-12-16)
