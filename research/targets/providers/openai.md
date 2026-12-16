# OpenAI: GPT-6.x (Astra, Sol, Terra, Luna) and Codex

Read 2026-12-16 unless marked (mp) = read 2026-12-14/15, recorded in `research/model-profiles.md` §2.

## Models

- Codex lists `gpt-6.3-astra` (hardest work, sustained reasoning), `gpt-6.2-sol` (everyday; the config example and picker default), `gpt-6.2-astra`, `gpt-6-astra`, `gpt-6.1-sol`, `gpt-6.1-terra` (fast: writing, screens, computer use), `gpt-6-luna` (high-volume extraction and classification). Context in Codex: 272K for Astra, 500K for Sol. [1]
- GPT-5.6 Sol and Terra are being replaced; GPT-5.5 is retired from Codex with ChatGPT sign-in. [1]
- There is no separate "-codex" model in the current Codex list; Codex runs the GPT-6.x family. [1]

## Structure

- Markdown headers and lists for sections, XML tags to delimit content such as reference docs. (mp) [2]
- Codex's default prompt shape is Goal / Context / Constraints / Done when. (mp) [3]

## Scope and constraints

- "Describe the result you need, how to verify it, and which decisions the model can make on its own." (mp) [2]
- Start with the result, not a list of steps; add the one or two boundaries that matter most. (mp) [4]
- GPT-6 Astra over-tests small changes; GPT-6.2's coding-style guidance: reuse existing logic, skip new tests unless asked, avoid new abstraction. (mp) [5][6]
- GPT-6 Astra is more likely to stop and ask; treat "can you / I want" as instructions to act and ask for approval only with a reviewable result. (mp) [5]

## Verbosity

- GPT-6.2 is more concise by default; GPT-6 Astra leans to lists and tables. (mp) [5][6]

## Reasoning

- `reasoning.effort` is the control; treat it as a knob, not the way to recover quality. Reasoning models do best with a clear goal, strong constraints and an output contract, without every intermediate step prescribed. (mp) [7]

## Tool use

- GPT-6 Astra is more sensitive to instructions in AGENTS.md and skills; audit them. (mp) [5]
- Named tools like WebGL or Blender read as requirements unless marked as examples (GPT-6.3 animation section). (mp) [8]

## Done when

- Codex can run the test-and-review loop "only if it knows what 'good' looks like"; put "Done when" in the prompt. (mp) [3]
- Unsupervised GPT-6.3 runs: define verification, allow different approaches, and finish the unblocked part when something blocks. (mp) [8]

## Context budget

- 272K (Astra) to 500K (Sol) in Codex. [1]

## Pitfalls

- Long tasks can leak reasoning shorthand into the final answer; ask for a self-contained final answer (GPT-6.2). (mp) [6]

## Sources

1. https://learn.chatgpt.com/docs/models (read 2026-12-16)
2. https://developers.openai.com/api/docs/guides/prompt-engineering (read 2026-12-14/15)
3. https://learn.chatgpt.com/guides/best-practices (read 2026-12-14/15)
4. https://learn.chatgpt.com/docs/prompting (read 2026-12-14/15)
5. https://developers.openai.com/api/docs/guides/latest-model/gpt-6-astra (read 2026-12-14/15)
6. https://developers.openai.com/api/docs/guides/latest-model/gpt-6.2-astra (read 2026-12-14/15)
7. https://developers.openai.com/api/docs/guides/reasoning (read 2026-12-14/15)
8. https://developers.openai.com/api/docs/guides/latest-model/gpt-6.3-astra (read 2026-12-14/15)
