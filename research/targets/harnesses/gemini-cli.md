# Gemini CLI (terminal)

Read 2026-12-16.

## Detection

- Process `gemini`; npm installs show `@google/gemini-cli` in argv. [1][2]

## Models

- `/model` offers Auto (Gemini 3: picks gemini-3-pro-preview or gemini-3-flash-preview by difficulty), Auto (Gemini 2.5), or Manual. Not optimised for Gemini 4 Neon. [3]
- For unpaid and Google One users, Gemini CLI "was replaced by Antigravity CLI on June 18th, 2026". Paid users still run it. [2]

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
