# GitHub Copilot CLI, `copilot` (terminal)

Read 2026-12-16.

## Detection

- Binary `copilot` (cask `copilot-cli`). [1][2]

## Models

- GitHub-hosted models (some with 1M context and reasoning levels), or the user's own OpenAI-compatible, Azure or Anthropic endpoint; `/model` or `--model`. No default named. [2]

## Context files

- "All custom instruction files now combine instead of using priority-based fallbacks"; file names on a separate page (not read). VS Code Copilot uses `.github/copilot-instructions.md` or `AGENTS.md`. [2][3]

## Prompt format

- Name the repo (OWNER/REPO) for issue/PR questions; name the MCP server when you know it; Plan mode (Shift+Tab) for complex work; be specific when correcting. [2]

## Pitfalls

- None specific.

## Unknowns

- Exact instruction-file list for the CLI.

## Sources

1. https://formulae.brew.sh/cask/copilot-cli (read 2026-12-16)
2. https://docs.github.com/en/copilot/concepts/agents/about-copilot-cli (read 2026-12-16)
3. https://code.visualstudio.com/docs/copilot/customization/custom-instructions (read 2026-12-16)
