# Codex CLI (terminal)

Read 2026-12-16 unless marked (mp).

## Detection

- Process `codex` (or `codex-cli`); npm installs show `@openai/codex` in argv. Cask `codex` installs `bin/codex`. [1][2]

## Models

- GPT-6.x: `gpt-6.2-sol` is the config example and picker default ("6.2 Sol Medium"); `gpt-6.3-astra` for the hardest work; others listed in providers/openai.md. [3]

## Model aliases

- None documented: `model` in config.toml (or a profile's `model`) and `--model` take model ids; profiles are named presets, not model aliases. [8]

## Context files

- `AGENTS.md` layered global → repo root → cwd, one per directory, 32 KiB combined cap by default; `AGENTS.override.md`. (mp) [4]

## Prompt format

- Markdown Goal / Context / Constraints / Done when; outcome first, then "what I'll look for when I review it"; say which decisions are the model's call. (mp) [5][6]

## Pitfalls

- GPT-6 Astra stops to ask and over-tests small changes (see providers/openai.md). (mp) [7]

## Unknowns

- None.

## Sources

1. apps/mac/Sources/SottoKit/Detection/AppDetection.swift (repo)
2. https://formulae.brew.sh/cask/codex (read 2026-12-16)
3. https://learn.chatgpt.com/docs/models (read 2026-12-16)
4. https://learn.chatgpt.com/docs/agent-configuration/agents-md (read 2026-12-14/15)
5. https://learn.chatgpt.com/guides/best-practices (read 2026-12-14/15)
6. https://learn.chatgpt.com/guides/prompting-gpt-6-2-astra (read 2026-12-14/15)
7. https://developers.openai.com/api/docs/guides/latest-model/gpt-6-astra (read 2026-12-14/15)
8. https://developers.openai.com/codex/config-reference (search result, 2026-12-17)
