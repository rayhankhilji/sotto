# Z.ai (Zhipu): GLM-5.x

Read 2026-12-16.

## Models

- GLM Coding Plan: "All plans support GLM-5.4, GLM-5.3 and GLM-5.3-Flash." [1]
- Thinking is on by default for GLM-5.4 / 5.3 / 5.3-Flash / 5.2 / 5.1 / 5 / 4.7; GLM-5.4, 5.3 and 5.3-Flash use forced thinking. [2]
- The Coding Plan serves Claude Code and Goose through an Anthropic-compatible endpoint (`api.z.ai/api/anthropic`) and other tools through `api.z.ai/api/coding/paas/v4`. So a "Claude Code" session may be running GLM under a Claude model slot. [1]

## Structure

- No vendor guidance on prompt format. Default: follow the harness (XML in Claude Code, Markdown elsewhere).

## Scope and constraints

- Not covered.

## Verbosity

- Not covered.

## Reasoning

- Preserved and interleaved thinking are recommended for coding agents; deeper thinking on turns that decide from tool results. Harness settings, not prompt text. [2]

## Tool use

- Return thinking blocks unmodified with tool results (harness concern). [2]

## Done when

- Not covered.

## Context budget

- Third-party coverage reports GLM 5.2 at 1M context. [3] Not confirmed on docs.z.ai.

## Pitfalls

- Detection cannot tell GLM from Claude inside Claude Code when the user remaps model slots; the model id in the session (e.g. `glm-5.4`) is the only signal.

## Sources

1. https://docs.z.ai/devpack/faq (read 2026-12-16)
2. https://docs.z.ai/guides/capabilities/thinking-mode (read 2026-12-16)
3. https://codersera.com/blog/glm-5-2-release-1m-context-coding-2026/ (search result; third party)
