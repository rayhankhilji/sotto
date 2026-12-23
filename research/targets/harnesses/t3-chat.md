# T3 Chat (web, t3.chat)

Read 2026-12-16.

## Detection

- Host `t3.chat` (HTTP 429 to the checker: rate-limited, exists). Owned by the same team as T3 Code (Ping Labs); a multi-model chat app. [1]

## Models

- Multi-model; the user picks per chat (Claude, GPT, Gemini, DeepSeek, Qwen and others). Not verified in detail today.

## Context files

- None.

## Prompt format

- Generic Markdown unless the model is known; chat layout.

## Pitfalls

- Not T3 Code; do not route to an agent profile.

## Unknowns

- Model selected in the tab (may appear in the page title; unverified).

## Model in use (local, read 2026-12-17)

- None: a web app keeps its choice in the browser. Sotto reads nothing locally; the Mac app reads the page's model picker and sends it as `Target.model`.

## Sources

1. curl https://t3.chat (2026-12-16)
