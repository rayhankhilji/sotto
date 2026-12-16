# Mistral Vibe (terminal and desktop)

Read 2026-12-16.

## Detection

- Binaries `vibe`, `vibe-acp`. Desktop `Vibe.app`, prefs id `ai.mistral.lechat.desktop` (cask `mistral-vibe-app`). [1][2]

## Models

- Mistral-hosted after sign-in, or any compatible key. No default named. [1]

## Context files

- Not stated; only `~/.vibe/config.toml` is named. [1]

## Prompt format

- Generic Markdown (providers/mistral.md).

## Pitfalls

- The process name `vibe` is generic; match only with argv or a known install path.

## Unknowns

- Context files, default model.

## Sources

1. https://docs.mistral.ai/mistral-vibe/introduction (read 2026-12-16)
2. https://formulae.brew.sh/cask/mistral-vibe-app (read 2026-12-16)
