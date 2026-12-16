# Other web AI surfaces

Read 2026-12-16. Host checks with curl on 2026-12-16.

## Detection

- `app.t3.codes` → T3 Code web client (harnesses/t3-code.md). `chat.mistral.ai` (403 bot wall) → Mistral Le Chat. `copilot.microsoft.com` → 301 to `copilot.com` (Microsoft Copilot). `github.com/copilot` → GitHub Copilot chat. `poe.com`, `openrouter.ai/chat`, `huggingface.co/chat/` → multi-model chats. `antigravity.google` → Antigravity web. `zcode.z.ai` → ZCode web. [1]

## Models

- Multi-model sites: unknown per tab.

## Context files

- None, except Antigravity web and T3 Code web (the inner agent's).

## Prompt format

- Generic chat layout unless the model is known.

## Pitfalls

- github.com/copilot shares a host with all of GitHub; match the path.

## Unknowns

- Models.

## Sources

1. curl status checks, 2026-12-16
