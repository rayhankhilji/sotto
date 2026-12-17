# Alibaba: Qwen (Qwen3-Coder, Qwen3.x Plus/Max)

Read 2026-12-16.

## Models

- Qwen Code's auth docs list `qwen3.8-max` (QwenCloud), and on the ModelStudio Coding Plan `qwen3.5-plus`, `qwen3.6-plus`, `qwen3.7-plus`, `qwen3-coder-plus`, `qwen3-coder-next`, `qwen3-max-2026-01-23`, plus third-party GLM, Kimi and MiniMax ids. Examples use `qwen3-coder-plus`. No built-in default is named. [1]
- Qwen Chat's picker shows "Qwen3-Max" for the current Max model; the catalog reads it as `qwen3.8-max`, the Max id Qwen Code's docs list. [1]
- Qwen3-Coder-480B-A35B-Instruct: non-thinking only (no think blocks); 262,144 native context, up to 1M with YaRN; recommended output length 65,536. [2]

## Structure

- No vendor guidance on XML vs Markdown. Qwen Code is a Gemini CLI fork [3], so Markdown is the native format of its system prompt. Default: Markdown.

## Scope and constraints

- No vendor guidance. Generic.

## Verbosity

- Not covered.

## Reasoning

- Qwen3-Coder never thinks; there is no reasoning to request or suppress. [2]

## Tool use

- Qwen3-Coder "excels in tool calling" and is positioned for Qwen Code and Cline. [2]

## Done when

- No vendor guidance.

## Context budget

- 256K native for Qwen3-Coder. [2]

## Pitfalls

- Sampling recommendations (temperature 0.7, top_p 0.8, top_k 20, repetition_penalty 1.05) are harness settings; a prompt cannot set them. [2]

## Sources

1. https://qwenlm.github.io/qwen-code-docs/en/users/configuration/auth/ (read 2026-12-16)
2. https://huggingface.co/Qwen/Qwen3-Coder-480B-A35B-Instruct (read 2026-12-16)
3. https://qwenlm.github.io/blog/qwen3-coder/ (search result, 2026-12-16: "adapted from Gemini CLI")
