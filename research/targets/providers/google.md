# Google: Gemini 4 (Carbon, Neon, Hydrogen) and Gemini 3.x Flash

Read 2026-12-16 unless marked (mp) = read 2026-12-14/15, recorded in `research/model-profiles.md` §3.

## Models

- `gemini-4-carbon` ("strongest reasoning model", complex software engineering), `gemini-4-neon` (frontier intelligence, fast end-to-end task completion), `gemini-4-hydrogen` (speed for everyday coding and agents); all 1M context. `gemini-3.8-flash`, `gemini-3.6-flash`, `gemini-3.5-flash-lite` remain. `gemini-4-argon` is deprecated and routes to Carbon after 2026-12-15. [1]
- Gemini CLI says it "has not been optimized for Gemini 4 Neon", which requires Antigravity. [2]

## Structure

- XML-style tags or Markdown headings, but "Choose one format and use it consistently within a single prompt." [3]
- Essential constraints, role and output format go in the system instruction or at the very beginning of the user prompt. [3]

## Scope and constraints

- Define ambiguous terms explicitly; be precise and direct, avoid persuasive language. (mp) [3]
- Before long runs, have Carbon surface clarifying questions on edge cases and success criteria, then run to completion, pausing only before irreversible steps. (mp) [4]

## Verbosity

- "By default, Gemini 3 models provide direct and efficient answers"; ask explicitly for detail. The page states this for Gemini 3 only. [3]

## Reasoning

- Gemini 3 and 4 think internally; asking for written-out reasoning is unnecessary. `thinking_level` is the control. Gemini 4 and 3.6+ ignore temperature, top_p and top_k. [3]

## Tool use

- Agent prompts should steer decomposition, diagnosis depth, exhaustiveness, adaptability, persistence, risk assessment, ambiguity/permission handling, verbosity and precision. [3]

## Done when

- Give the model a way to verify its work: test suite, logs, screenshots, or a baseline script it re-runs. (mp) [4]

## Context budget

- With large inputs, supply all the context first and put the instructions or question "at the very end". [3]

## Pitfalls

- Mixed delimiter styles in one prompt (XML and Markdown headings together). [3]
- Few-shot is recommended "always" for API prompts; Sotto's task prompts carry no examples, which is fine for agent tasks (see model-profiles.md §5). (mp) [3]

## Sources

1. https://aistudio.google.com/docs/models (read 2026-12-16)
2. https://geminicli.com/docs/cli/model/ (read 2026-12-16)
3. https://aistudio.google.com/docs/prompting-strategies (read 2026-12-16)
4. https://aistudio.google.com/learn/gemini-4-carbon-developer-guide (read 2026-12-14/15)
