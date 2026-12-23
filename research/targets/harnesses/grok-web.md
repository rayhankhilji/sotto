# grok.com and Grok Build web agents (web)

Read 2026-12-16.

## Detection

- `grok.com` (200) → Grok chat. `grok.com/build` 307-redirects to `grok.com/build/agents` → Grok Build cloud agents (successor surface to Cursor's web agents). `cursor.com/agents` still exists (redirects to login). [1][2]

## Models

- Grok 4.7 for chat; Grok Build's picker for agents (harnesses/cursor.md). [3]

## Context files

- Agents: the repo's AGENTS.md and `.cursor/rules` (Grok Build). Chat: none. [4]

## Prompt format

- Grok chat: generic Markdown (providers/xai.md). Agents: Cursor profile.

## Pitfalls

- Path decides chat vs agent.

## Unknowns

- Whether `cursor.com/agents` will redirect to grok.com.

## Model in use (local, read 2026-12-17)

- None for `grok.com` and Grok Build web agents: the choice lives in the browser. The Mac app's picker read sends it as `Target.model`.

## Sources

1. curl https://grok.com/build → 307 https://grok.com/build/agents (2026-12-16)
2. curl https://cursor.com/agents → 307 login (2026-12-16)
3. https://docs.grok.com/developers/grok-4-7 (read 2026-12-16)
4. https://docs.grok.com/build/agents-window/rules (read 2026-12-16)
