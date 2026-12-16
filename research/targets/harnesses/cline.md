# Cline (VS Code extension, CLI and desktop)

Read 2026-12-16.

## Detection

- Desktop `Cline.app`, bundle id `bot.cline.app` (cask `cline-app`). As a VS Code extension it is indistinguishable from other chat panes by bundle id. [1]

## Models

- Any provider (BYOK). Qwen3-Coder's card names Cline as a target harness. [2]

## Context files

- `.clinerules/` or `.cline/rules/`, global rules dirs, `.cursorrules`, `.windsurfrules`, `AGENTS.md` and `~/.agents/AGENTS.md`; workspace beats global. [3]

## Prompt format

- No prompting guide read. By model.

## Pitfalls

- None specific.

## Unknowns

- None for files.

## Sources

1. https://formulae.brew.sh/cask/cline-app (read 2026-12-16)
2. https://huggingface.co/Qwen/Qwen3-Coder-480B-A35B-Instruct (read 2026-12-16)
3. https://docs.cline.bot/customization/cline-rules (read 2026-12-16)
