# Moonshot AI: Kimi K2.x

Read 2026-12-16.

## Models

- `kimi-k2.7-code` (API): 262,144-token context; thinking is always on ("does not support non-thinking mode"); in Kimi Code a request with thinking off is served by K2.6; it is the default model in Kimi Code. Moonshot recommends K2.6 over K2.7 Code for writing, analysis and chat. [1]
- On the Kimi Code subscription the model id is `kimi-for-coding` (third-party guide). [3]

## Structure

- No vendor guidance on prompt format. Default: Markdown.

## Scope and constraints

- No vendor guidance. The page claims K2.7 Code follows instructions more reliably in long contexts. [1]

## Verbosity

- K2.7 Code uses about 30% fewer thinking tokens than K2.6 (vendor claim). [1]

## Reasoning

- Always-on thinking with preserved thinking across turns (Together AI's model page). Do not ask for written reasoning. [1][2]

## Tool use

- Not covered.

## Done when

- Not covered.

## Context budget

- 256K. [1]

## Pitfalls

- Benchmarks are vendor-run; press reports practitioners disputing them. [4]

## Sources

1. https://www.kimi.com/resources/kimi-k2-7-code (read 2026-12-16)
2. https://www.together.ai/models/kimi-k27-code (search result, 2026-12-16; third party)
3. https://dev.to/hassann/kimi-code-cli-how-to-install-and-run-moonshots-agentic-coding-agent-3f9k (search result; third party)
4. https://venturebeat.com/technology/kimi-k2-7-code-cuts-thinking-tokens-30-practitioners-say-benchmarks-dont-check-out (search result; press)
