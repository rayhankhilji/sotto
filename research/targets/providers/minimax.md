# MiniMax: M4 and M3.x

Read 2026-12-16.

## Models

- `MiniMax-M4` (flagship, multimodal), `MiniMax-M4-Highspeed`, `MiniMax-M3.1-Flash`, `MiniMax-M3`; all 1M context. Thinking is on by default on M4 and cannot be disabled. [1]

## Structure

- No guidance on system prompts or output formatting. [1] Default: Markdown.

## Scope and constraints

- Not covered.

## Verbosity

- Not covered.

## Reasoning

- Lower `effort` rather than trying to disable thinking. A harness setting. [1]

## Tool use

- Interleaved thinking: append the full response, thinking included, with every tool result (harness concern). [1]

## Done when

- Not covered.

## Context budget

- 1M. [1]

## Pitfalls

- The vendor recommends its Anthropic-compatible path, so MiniMax often runs inside Claude Code-style harnesses under a remapped model slot. [1]

## Sources

1. https://platform.minimax.io/docs/guides/text-m3-function-call (read 2026-12-16)
