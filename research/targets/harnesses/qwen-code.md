# Qwen Code (terminal)

Read 2026-12-16.

## Detection

- Process `qwen` (existing `AgentProcess` match); npm package `@qwen-code/qwen-code`. [1][2]

## Models

- No built-in default named; examples use `qwen3-coder-plus`; Coding Plan offers qwen3.5–3.7-plus, qwen3-coder-plus/next, plus GLM, Kimi, MiniMax; QwenCloud `qwen3.8-max`. Qwen OAuth needs a chat.qwen.ai Plus or Pro subscription. [3]

## Context files

- `~/.qwen/QWEN.md`, project `QWEN.md`, `.qwen/QWEN.local.md`; "If your repository already has an `AGENTS.md` … Qwen reads that too." [4]

## Prompt format

- Fork of Gemini CLI; Markdown. Qwen3-Coder is non-thinking, so no reasoning instructions apply (providers/qwen.md). [5]

## Pitfalls

- Third-party model slots mean the model may not be Qwen at all.

## Unknowns

- Default model with no config.

## Sources

1. apps/mac/Sources/SottoKit/Detection/AppDetection.swift (repo)
2. https://cdn.jsdelivr.net/npm/@qwen-code/qwen-code@0.17.0/README.md (search result, 2026-12-16)
3. https://qwenlm.github.io/qwen-code-docs/en/users/configuration/auth/ (read 2026-12-16)
4. https://qwenlm.github.io/qwen-code-docs/en/users/features/memory/ (read 2026-12-16)
5. https://huggingface.co/Qwen/Qwen3-Coder-480B-A35B-Instruct (read 2026-12-16)
