# Amp (terminal, editor extension, desktop)

Read 2026-12-16.

## Detection

- Process `amp` (existing match). Desktop `Amp.app`, bundle id `com.ampcode.amp.macos` (cask `amp-app`). [1][2]

## Models

- Multi-model, routed by Amp: the manual names GPT-5.6, Claude Fable 5.2 and "fast models". The user does not pick a single model. [3]

## Context files

- `AGENTS.md` primary; `AGENT.md` or `CLAUDE.md` only where no AGENTS.md; global `~/.config/amp/AGENTS.md`, `~/.config/AGENTS.md`, `/etc/ampcode/AGENTS.md`; `.claude/rules/`; subtree files on read; `globs` front matter. [4]

## Prompt format

- State the action directly, one task per thread, include the files to read and the commands to run, say how to check the work; say explicitly "no edits" for research-only. [5]

## Pitfalls

- Model unknown to Sotto (routed); use the generic Markdown profile with Amp's harness rules.

## Unknowns

- Which model handles a given turn.

## Sources

1. apps/mac/Sources/SottoKit/Detection/AppDetection.swift (repo)
2. https://formulae.brew.sh/cask/amp-app (read 2026-12-16)
3. https://ampcode.com/manual (read 2026-12-16)
4. https://ampcode.com/docs/customize/agents-md (read 2026-12-16)
5. https://ampcode.com/docs/prompting (read 2026-12-16)
