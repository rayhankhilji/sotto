# claude.ai (web)

Read 2026-12-16.

## Detection

- Host `claude.ai` (existing `AIWebTargets`); title ends "Claude". [1]

## Models

- Claude models (providers/anthropic.md). The web Code surface (claude.ai/code) runs Claude Code in the cloud with repo access. [2]

## Context files

- Chat: project instructions in the app. claude.ai/code: the repo's CLAUDE.md. [3]

## Prompt format

- Claude profile. Chat: say what to return; Code path: as Claude Code.

## Pitfalls

- Path `/code` is a coding agent; everything else is chat.

## Unknowns

- None.

## Sources

1. apps/mac/Sources/SottoKit/Detection/WebTargets.swift (repo)
2. https://code.claude.com/docs/en/best-practices (read 2026-12-14/15)
3. https://code.claude.com/docs/en/memory (read 2026-12-14/15)
