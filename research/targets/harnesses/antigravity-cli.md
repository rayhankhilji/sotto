# Antigravity CLI (terminal)

Read 2026-12-16.

## Detection

- Binary `agy`, installed to `~/.local/bin/agy`. Cask `antigravity-cli`. [1][2]

## Models

- `agy models` lists Gemini 3.8 / 3.7 / 3.6 Flash (High/Medium/Low) and Gemini 3.1 Pro in Google's codelab; the official page shows "Gemini 4 Neon Medium" in a screenshot and asks users to confirm their model. Third-party guides say the default is Gemini 3.5 Flash. The default is not verified. [1][3]

## Context files

- Not stated on the official CLI page; it mentions importing rules from Claude Code, Codex, Cursor and Gemini CLI. Third-party guides say it reads `AGENTS.md` and the legacy `GEMINI.md`. Unverified. [1][4]

## Prompt format

- Gemini profile (providers/google.md). Google's codelab suggests `/plan` first for larger work. [3]

## Pitfalls

- Successor to Gemini CLI for free users since 2026-06-18. [5]

## Unknowns

- Default model and context-file names.

## Sources

1. https://antigravity.google/docs/cli (read 2026-12-16)
2. https://formulae.brew.sh/cask/antigravity-cli (read 2026-12-16)
3. https://codelabs.developers.google.com/antigravity-cli-hands-on (read 2026-12-16)
4. https://dev.to/arindam_1729/antigravity-cli-a-hands-on-guide-to-googles-terminal-coding-agent-5bc7 (search result; third party)
5. https://geminicli.com/docs/get-started/ (read 2026-12-16)
