# Targets: harnesses, providers and models

One short, cited file per harness (`harnesses/`) and per provider family (`providers/`), plus `../work-types.md`. `catalog/` at the repo root is built from these files, and every guidance line there cites one of them.

## Method

- Read 2026-12-16 unless a line says otherwise. Claims carried over from `research/model-profiles.md` (read 2026-12-14/15) are marked "(mp)" and keep their original URL.
- Primary sources first: vendor docs, model cards, official repos. Search-engine summaries and press are labelled "search result", "third party" or "press" and are never the only basis for a guidance line in the catalog.
- **Bundle ids** come from Homebrew cask metadata (`https://formulae.brew.sh/api/cask.json`, the `uninstall quit:` and `zap` stanzas), which lists the ids the apps actually register, and from the apps' own build configs where open source (T3 Code, Paradev). Ids already in `AppDetection.swift` were checked against the casks.
- **Web hosts** were checked with an HTTP request on 2026-12-16. A 403 is a bot wall, so the site exists; redirects are recorded.
- Proprietary system prompts were not copied. Vendor guidance is paraphrased.

## What changed since the compiler's five profiles were written

1. **Cursor is now Grok Build.** SpaceX closed its Anysphere purchase on 2026-08-14 and renamed the Cursor app "Grok Build" on 2026-11-30 (press). The Homebrew cask `grok-build-app` (old token `cursor`) installs `Grok Build.app` with the unchanged bundle id `com.todesktop.230313mzl4w4u92`. The Grok Build TUI (`grok`) is a separate binary. Cursor's docs redirect to docs.grok.com. [harnesses/cursor.md, harnesses/grok-build-cli.md]
2. **Windsurf is now Devin Desktop** (2026-06-02). `Devin.app` keeps bundle id `com.exafunction.windsurf`. [harnesses/devin-desktop.md]
3. **The ChatGPT desktop app is the Codex app.** Casks `chatgpt` and `codex-app` both quit `com.openai.codex`; the old `com.openai.chat` is "ChatGPT Classic". [harnesses/codex-app.md]
4. **Gemini CLI gave way to Antigravity CLI (`agy`)** for unpaid users on 2026-06-18. [harnesses/antigravity-cli.md]
5. **xAI is SpaceXAI**; Grok docs moved to docs.grok.com. [providers/xai.md]
6. **Model generations moved on:** Claude Fable 5.2 / Opus 5.5 / Sonnet 5.5 / Haiku 5.5; GPT-6.3 Astra / 6.2 Sol; Gemini 4 Carbon / Neon / Hydrogen; Grok 4.7; DeepSeek V4.1 Flash / V4 Pro; Qwen 3.8 Max and Qwen3-Coder; Kimi K2.7 Code; GLM-5.4; MiniMax M4.

## Two layers, not one

Prompt advice splits cleanly:

- **Harness layer** (where the prompt lands): whether it can read the repo, run commands and edit files; how files are referenced (`@path` in Cursor, Grok Build and Amp; backticks elsewhere); which context files it already loads (so the prompt shouldn't repeat them); one-task-per-thread rules (Amp), plan-first modes (Copilot, Grok Build, Replit), app builders that rebuild whole pages from vague asks (Lovable, Bolt, v0).
- **Model layer** (who reads it): structure (Claude XML; GPT Markdown sections; Gemini one style, constraints first), scope and continuation clauses, and what never to write (requests for visible chain of thought, which Haiku 5.5 may refuse outright).

Many harnesses (OpenCode, Crush, Goose, Cline, Zed, T3 Code, Paradev, Conductor) run any model, so the model layer must come from the session's model id, not the harness.

## Unknowns, stated plainly

- **paradev**: verified. Paradev (formerly Superset), `paradevai/paradev`, MIT, a macOS desktop workspace (plus CLI and mobile) that runs other CLI agents in worktrees; bundle id `com.superset.desktop`. The $11.5M seed is press-only.
- **T3 Code**: verified. Ping Labs' open-source GUI that wraps Codex, Claude Code, Cursor, Grok, OpenCode and others; Electron, bundle id `com.t3tools.t3code`, web client `app.t3.codes`. It is not T3 Chat (`t3.chat`).
- Default models for Grok Build, Antigravity CLI, Qwen Code, Copilot CLI and Kimi Code are not stated on their official pages.
- Context-file names for Antigravity, Trae, Qoder, Kilo Code and Mistral Vibe are unverified.
- Whether the focused tab of Claude desktop (Chat vs Code) or the Codex app (chat vs task) can be read through Accessibility.
- Which agent owns the chat pane in VS Code, Zed or an orchestrator (T3 Code, Paradev, Conductor).
- Grok 4.7, DeepSeek V4, Qwen, Kimi, GLM, MiniMax and Mistral publish little or no prompt-format guidance. The catalog gives them a generic Markdown profile and says why.

## Files

Providers: anthropic, openai, google, xai, deepseek, qwen, moonshot, zai, minimax, meta-local, mistral, cognition.

Harnesses, terminal: claude-code, codex, gemini-cli, antigravity-cli, qwen-code, grok-build-cli, cursor-cli, opencode, aider, amp, factory-droid, crush, goose, kimi-code, copilot-cli, devin-cli, kiro-cli, mistral-vibe, deepseek-harness.

Harnesses, editor and desktop: cursor (Grok Build app), devin-desktop, vscode-copilot, zed, cline, roo-code, kilo-code, t3-code, paradev, claude-desktop, codex-app, kiro, warp, antigravity, trae, qoder, zcode, github-copilot-app, jetbrains-air, orchestrators, chat-desktop-apps.

Harnesses, web: devin-web, claude-web, chatgpt-web, codex-cloud, gemini-web, chinese-web-chats, grok-web, t3-chat, perplexity-web, app-builders, jules, other-web.
