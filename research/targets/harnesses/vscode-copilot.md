# VS Code + GitHub Copilot (editor)

Read 2026-12-16.

## Detection

- `com.microsoft.VSCode`, `com.microsoft.VSCodeInsiders` (casks `visual-studio-code`, `visual-studio-code@insiders`); VSCodium `com.vscodium` (existing catalog). The chat pane is told apart from the editor by accessibility labels ("Chat input"). [1][2]
- The chat pane may host Copilot, Claude, Codex, Cline, Roo or Kilo; Sotto cannot tell which from the bundle id.

## Models

- Copilot's model picker (GitHub-hosted models or BYOK). No default assumed.

## Context files

- `.github/copilot-instructions.md` or `AGENTS.md` for Copilot; `CLAUDE.md` for the Claude harness; `.github/instructions/*.instructions.md` with `applyTo` globs. [3]

## Prompt format

- Name the exact command, directory, library or example to use; keep rules short. (Instruction-file advice, applies to prompts too.) [3]

## Pitfalls

- Agent in the chat pane is ambiguous; default to the generic profile unless the user sets one.

## Unknowns

- Which extension owns the focused chat input.

## Sources

1. https://formulae.brew.sh/cask/visual-studio-code (read 2026-12-16)
2. apps/mac/Sources/SottoKit/Detection/AppDetection.swift (repo)
3. https://code.visualstudio.com/docs/copilot/customization/custom-instructions (read 2026-12-16)
