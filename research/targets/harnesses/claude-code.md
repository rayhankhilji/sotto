# Claude Code (terminal)

Read 2026-12-16 unless marked (mp) = 2026-12-14/15 via `research/model-profiles.md`.

## Detection

- Process `claude`; Node installs show `node …/@anthropic-ai/claude-code/cli.js` in argv (existing `AgentProcess`, verified by the mac agent). Homebrew cask `claude-code` installs the `claude` binary. [1][2]

## Models

- Anthropic: Opus 5.5 is Anthropic's recommended default; Fable 5.2, Sonnet 5.5, Haiku 5.5 selectable. [3] Users can point Claude Code at other providers' Anthropic-compatible endpoints (Z.ai GLM, MiniMax) by remapping model slots. [4][5]

## Context files

- `CLAUDE.md` (keep under 200 lines), `CLAUDE.local.md`, `.claude/rules/`; reads `AGENTS.md` when no CLAUDE.md exists. (mp) [6]

## Prompt format

- XML tags around pasted context; name the file, the symptom and what "fixed" looks like; give a check to run and ask for its output as evidence. (mp) [7]

## Pitfalls

- "think step by step" and "be thorough" are ordinary text; `ultrathink` is the one keyword. Caps and IMPORTANT cause over-application. (mp) [7]

## Unknowns

- None for detection. When slots are remapped, only the session's model id reveals a non-Claude model.

## Sources

1. apps/mac/Sources/SottoKit/Detection/AppDetection.swift (repo, 2026-12-16)
2. https://formulae.brew.sh/cask/claude-code (cask metadata, read 2026-12-16)
3. https://platform.claude.com/docs/en/about-claude/models/overview (read 2026-12-16)
4. https://docs.z.ai/devpack/faq (read 2026-12-16)
5. https://platform.minimax.io/docs/guides/text-m3-function-call (read 2026-12-16)
6. https://code.claude.com/docs/en/memory (read 2026-12-14/15)
7. https://code.claude.com/docs/en/best-practices (read 2026-12-14/15)
