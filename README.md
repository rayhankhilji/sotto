# Sotto

The intent layer between you and your coding agent. Ramble at your Mac while you work in Claude Code,
Codex, Cursor or Gemini CLI; Sotto reads your repo and session, works out what you want, and compiles it
into the prompt a specialist would write, tuned for the model on the other end.

Start with [SOTTO.md](SOTTO.md): product, rules, architecture, ownership and status.

```
packages/contracts   shared types (compile API, context pack, LLM interface, daemon RPC)
packages/core        the compiler
packages/providers   any model: hosted, BYOK or local
packages/context     repo, agent instructions, git and session context
apps/cli             `sotto` CLI, `sotto daemon`, `sotto mcp`
apps/mac             the macOS app
apps/cloud           Sotto Cloud
            (the site lives in rayhankhilji/sotto-app)
design/              brand and design tokens
lexicons/            curated field vocabularies
research/            prompt corpus and model profiles
```

```bash
bun install
bun run check
```
