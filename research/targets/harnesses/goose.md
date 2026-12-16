# Goose (terminal and desktop)

Read 2026-12-16.

## Detection

- Process `goose` (existing match). Desktop `Goose.app`, prefs id `com.electron.goose` (cask `block-goose`). The repo moved from block/goose to aaif-goose/goose. [1][2][3]

## Models

- Any configured provider. Z.ai's Coding Plan names Goose as an Anthropic-endpoint client. [4]

## Context files

- `CONTEXT_FILE_NAMES` defaults to `["AGENTS.md", ".goosehints"]`, loaded at each directory level; global `~/.config/goose/.goosehints`. (Docs mirror via search, not the primary repo.) [3]

## Prompt format

- No vendor guide. By model.

## Pitfalls

- None specific.

## Unknowns

- Global AGENTS.md location.

## Sources

1. apps/mac/Sources/SottoKit/Detection/AppDetection.swift (repo)
2. https://formulae.brew.sh/cask/block-goose (read 2026-12-16)
3. https://goose-docs.ai/docs/guides/context-engineering/using-goosehints (search result, 2026-12-16)
4. https://docs.z.ai/devpack/faq (read 2026-12-16)
