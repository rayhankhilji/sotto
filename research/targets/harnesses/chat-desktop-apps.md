# Other AI chat desktop apps

Read 2026-12-16. Chat surfaces: no repo access, the reply comes back as text.

## Detection

- Gemini: `com.google.GeminiMacOS` (cask `google-gemini`). Perplexity: `ai.perplexity.macv3` (cask `perplexity`). Kimi: prefs `com.moonshot.kimichat` (cask `kimi`). Qianwen (Qwen): `com.alibaba.tongyi` (cask `qianwen`). ChatGLM: `com.zhipu.chatglm` (cask `chatglm`). Doubao: `com.bot.pc.doubao` (cask `doubao`). Yuanbao: `com.tencent.yuanbao` (cask `yuanbao`). Poe: `com.quora.poe.electron` (cask `poe`). Microsoft Copilot: `com.microsoft.m365copilot` prefs (cask `microsoft-copilot`). [1]
- Local model apps: LM Studio `ai.elementlabs.lmstudio`, Ollama `com.electron.ollama`, Msty `app.msty.app`, Jan `jan.ai.app`, Chatbox `xyz.chatboxapp.app`, Cherry Studio `com.kangfenmao.CherryStudio`. [1]
- AI browsers (treat as browsers; read the tab URL): ChatGPT Atlas `com.openai.atlas`, Comet `ai.perplexity.comet`, Dia `company.thebrowser.dia`, Zen `app.zen-browser.zen`, Orion `com.kagi.kagimacOS`. [1]

## Models

- The vendor's own model family for first-party apps; whatever the user loaded for local apps.

## Context files

- None (app-level custom instructions only).

## Prompt format

- Provider profile, chat layout: outcome, constraints, what to return. No "run the tests".

## Pitfalls

- Perplexity routes across models; generic profile.

## Unknowns

- Model in use inside multi-model apps.

## Sources

1. https://formulae.brew.sh/api/cask.json (Homebrew cask index, uninstall/zap stanzas, read 2026-12-16)
