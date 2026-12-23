# OpenCode (terminal and desktop)

Read 2026-12-16.

## Detection

- Process `opencode` (existing match). Desktop app `OpenCode.app`, bundle id `ai.opencode.desktop` (cask `opencode-desktop`). [1][2]

## Models

- Any provider (Anthropic, OpenAI, Gemini, local…); no fixed default. [3]

## Context files

- Global `~/.config/opencode/AGENTS.md`; project `AGENTS.md` nearest-first up to the project root; `CLAUDE.md` read in any directory without an AGENTS.md (and `~/.claude/CLAUDE.md` as global fallback); nested files on read; configured `instructions` paths/URLs. [3]

## Prompt format

- No vendor prompting guide. Profile by model.

## Pitfalls

- Model varies per session: format by model id, not by harness.

## Unknowns

- None for files.

## Sources

1. apps/mac/Sources/SottoKit/Detection/AppDetection.swift (repo)
2. https://formulae.brew.sh/cask/opencode-desktop (read 2026-12-16)
3. https://opencode.ai/docs/rules/ (read 2026-12-16)
