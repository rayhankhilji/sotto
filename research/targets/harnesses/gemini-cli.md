# Gemini CLI (terminal)

Read 2026-12-16.

## Detection

- Process `gemini`; npm installs show `@google/gemini-cli` in argv. [1][2]

## Models

- `/model` offers Auto (Gemini 3: picks gemini-3-pro-preview or gemini-3-flash-preview by difficulty), Auto (Gemini 2.5), or Manual. Not optimised for Gemini 4 Neon. [3]
- For unpaid and Google One users, Gemini CLI "was replaced by Antigravity CLI on June 18th, 2026". Paid users still run it. [2]

## Model aliases

- `modelIdResolutions` in the settings reference (read 2026-12-17): `auto` and `pro` resolve to the current Pro preview (gemini-3-pro-preview, or 3.1 Pro when enabled, or gemini-2.5-pro without preview access); `flash` to gemini-3-flash-preview (or 3.5/3.8 Flash); `flash-lite` to 3.1 or 3.5 Flash-Lite. [6]
- None of those Pro or Flash previews has its own catalog entry, so `pro`, `flash` and `flash-lite` map to the Gemini family entry (Gemini guidance, no model-specific lines); `auto` resolves to the harness default, which is the same family entry.

## Context files

- `GEMINI.md` hierarchical (global, workspace and parents, just-in-time); `context.fileName` can be set to `AGENTS.md`. (2026-12-14/15) [4]

## Prompt format

- One delimiter style per prompt; constraints first, the task last; say how much detail you want (providers/google.md). [5]

## Pitfalls

- Being superseded by Antigravity CLI; expect `agy` more often than `gemini` on new machines.

## Unknowns

- Exact Auto routing models after the Gemini 4 launch are not stated on the model page.

## Sources

1. apps/mac/Sources/SottoKit/Detection/AppDetection.swift (repo)
2. https://geminicli.com/docs/get-started/ (read 2026-12-16)
3. https://geminicli.com/docs/cli/model/ (read 2026-12-16)
4. https://geminicli.com/docs/cli/gemini-md/ (read 2026-12-14/15)
5. https://aistudio.google.com/docs/prompting-strategies (read 2026-12-16)
6. https://geminicli.com/docs/reference/configuration/ (modelIdResolutions, read 2026-12-17)
