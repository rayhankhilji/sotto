# Meta (Llama, Muse) and local models (Ollama, LM Studio)

Read 2026-12-16.

## Models

- Meta's prompting page now lists the Muse family (Muse Spark, Muse Ember) rather than Llama releases. [1]
- Local runtimes (Ollama, LM Studio, Jan, Msty) serve whatever open-weight model the user pulled: Qwen, Llama, gpt-oss, Gemma, DeepSeek distills. The model id is the only signal. [2]

## Structure

- Meta: "Detailed, explicit instructions produce better results than open-ended prompts"; ask for a specific output shape. [1] Sotto adds one line on what to report when an agent running a Llama or local model finishes.

## Scope and constraints

- Explicit limits on task, style and length. [1]

## Verbosity

- Meta suggests combining role, rules and an example to cut preamble. Sotto's no-persona law wins for task prompts; rules and an output shape are kept. [1]

## Reasoning

- Meta lists chain-of-thought (ordered steps) as a technique for non-reasoning models. Sotto does not add it: the research corpus (0/238 prompts) and the frontier vendors advise against it for agents. Recorded as a disagreement. [1]

## Tool use

- Not covered.

## Done when

- Not covered.

## Context budget

- Small local models often run with 8K–32K context by default (runtime setting). Keep prompts short and avoid pasting long context. This is an engineering assumption, not a vendor claim.

## Pitfalls

- Local models vary too much for model-specific clauses; use the generic profile.

## Sources

1. https://dev.meta.ai/llama/docs/how-to-guides/prompting/ (read 2026-12-16; redirected from llama.com)
2. https://formulae.brew.sh/cask/ollama-app, https://formulae.brew.sh/cask/lm-studio (Homebrew cask metadata, read 2026-12-16)
