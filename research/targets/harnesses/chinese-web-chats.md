# DeepSeek, Qwen, Kimi, Z.ai, MiniMax, Doubao, Yuanbao chats (web)

Read 2026-12-16. Host checks by HTTP request on 2026-12-16 (403 = bot wall, the site exists).

## Detection

- `chat.deepseek.com` (403 bot wall) → DeepSeek. [1]
- `chat.qwen.ai` (200; `chat.qwenlm.ai` 301s to it) → Qwen. `www.qianwen.com` (200) → Qwen consumer app. [1]
- `www.kimi.com` (200; `kimi.com` and `kimi.moonshot.cn` 302 to it) → Kimi. [1]
- `chat.z.ai` (200) → GLM; `chatglm.cn` (200) → GLM consumer. [1]
- `agent.minimax.io` (200; `chat.minimax.io` 307s to `agent.minimaxi.com`) → MiniMax. [1]
- `www.doubao.com/chat/` → Doubao (ByteDance); `yuanbao.tencent.com` → Tencent Yuanbao (models not verified). [1]

## Models

- First-party model of each vendor (see providers/). The default model in each chat UI was not verified.

## Context files

- None.

## Prompt format

- Provider profile, chat layout. Write the prompt in the language the user spoke; Sotto does not translate.

## Pitfalls

- Doubao and Yuanbao models are unverified; generic profile.

## Unknowns

- Default chat models.

## Sources

1. HTTP status checks with curl, 2026-12-16 (see research/targets/README.md, "Method")
