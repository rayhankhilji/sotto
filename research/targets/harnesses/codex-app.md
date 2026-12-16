# Codex app / ChatGPT desktop app (desktop)

Read 2026-12-16.

## Detection

- `Codex.app` (cask `codex-app`) and `ChatGPT.app` (cask `chatgpt`) both quit bundle id `com.openai.codex`: the ChatGPT desktop app is now the same app as Codex. [1][2]
- `ChatGPT Classic.app` keeps the old id `com.openai.chat` (cask `chatgpt-classic`). [3]
- The existing AppCatalog maps `com.openai.chat` to Codex as "ChatGPT desktop"; that id is now ChatGPT Classic.

## Models

- GPT-6.x (providers/openai.md); Codex config default example `gpt-6.2-sol`. [4]

## Context files

- Codex reads `AGENTS.md` (harnesses/codex.md). In chat use, none.

## Prompt format

- Codex Markdown profile (Goal / Context / Constraints / Done when). [5]

## Pitfalls

- Chat and agent share one bundle id; same mitigation as Claude desktop.

## Unknowns

- How to tell the chat surface from a Codex task from Accessibility.

## Sources

1. https://formulae.brew.sh/cask/codex-app (read 2026-12-16)
2. https://formulae.brew.sh/cask/chatgpt (read 2026-12-16)
3. https://formulae.brew.sh/cask/chatgpt-classic (read 2026-12-16)
4. https://learn.chatgpt.com/docs/models (read 2026-12-16)
5. https://learn.chatgpt.com/guides/best-practices (read 2026-12-14/15)
