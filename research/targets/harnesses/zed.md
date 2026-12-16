# Zed (editor)

Read 2026-12-16.

## Detection

- `dev.zed.Zed`, `dev.zed.Zed-Preview` (casks `zed`, `zed@preview`). [1]

## Models

- Zed Agent with any provider; external agents over ACP (Claude, Gemini, Grok Build, Kimi, Devin…). [2][3]

## Context files

- First match wins: `.rules`, `.cursorrules`, `.windsurfrules`, `.clinerules`, `.github/copilot-instructions.md`, `AGENT.md`, `AGENTS.md`, `CLAUDE.md`, `GEMINI.md` (search summary of zed.dev/docs/ai/rules; the page itself returned 404 to the fetcher). External agents read their own files. [4]

## Prompt format

- No vendor prompting guide. By agent/model.

## Pitfalls

- ACP agents inside Zed (e.g. Grok Build, Kimi) should be profiled as that agent, which Sotto cannot see from the bundle id.

## Unknowns

- Focused agent identity.

## Sources

1. https://formulae.brew.sh/cask/zed (read 2026-12-16)
2. https://zed.dev/acp/agent/grok-build (search result, 2026-12-16)
3. https://raw.githubusercontent.com/MoonshotAI/kimi-code/HEAD/README.md (read 2026-12-16)
4. https://zed.dev/docs/ai/rules (search summary, 2026-12-16)
