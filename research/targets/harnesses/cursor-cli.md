# Cursor CLI, `cursor-agent` (terminal)

Read 2026-12-16.

## Detection

- Binary `cursor-agent` (cask `cursor-cli`, version 2026.12.15 at read time). [1][2]

## Models

- Same picker as the Grok Build (formerly Cursor) app; see harnesses/cursor.md.

## Context files

- `.cursor/rules/*.mdc` and `AGENTS.md` (shared with the app). [3]

## Prompt format

- Cursor profile: plain Markdown, `@file` mentions only when files are known. [4]

## Pitfalls

- After the rename the TUI `grok` carries Cursor's harness; `cursor-agent` may be phased out. Unverified.

## Unknowns

- Whether `cursor-agent` remains a separate product after 2026-11-30.

## Model in use (local, read 2026-12-17)

- `~/.cursor/cli-config.json` (`CURSOR_CONFIG_DIR` overrides the dir) keeps the saved default as `model.modelId` and `model.displayModelId`; `--model` launches rewrite it, and Auto is kept as `auto`/`auto-smart`. Three independent open-source tools read these fields (third party; not in vendor docs). [5][6][7]
- The file also holds `authInfo` (the login); Sotto looks only at `model`. The cask's zap list adds `~/.config/cursor-agent` and `~/.local/share/cursor-agent`, whose contents no source describes, so they are not read. [8]
- Sotto: `context/model.rs` (`cursor-cli`).

## Sources

1. https://formulae.brew.sh/cask/cursor-cli (read 2026-12-16)
2. apps/mac/Sources/SottoKit/Detection/AppDetection.swift (repo)
3. https://docs.grok.com/build/agents-window/rules (read 2026-12-16)
4. https://docs.grok.com/build/agents-window/agent/prompting (read 2026-12-16)
5. https://raw.githubusercontent.com/alphaXiv/OpenResearch/main/crates/agents/src/cursor.rs (read 2026-12-17; third party: `config["model"]["displayModelId"]`, then `["modelId"]`) and `crates/agents/src/native_store.rs` (`CURSOR_CONFIG_DIR`, else `~/.cursor`)
6. https://raw.githubusercontent.com/open-mercato/cezar/main/packages/cezar/src/agent-config/model-settings/cursor.ts (read 2026-12-17; third party: "keeps the selected model in `~/.cursor/cli-config.json` (`model.displayModelId` / `model.modelId`)")
7. https://raw.githubusercontent.com/maddada/Ghostex/main/server/src/agent_model_pins.rs (read 2026-12-17; third party: `auto-smart` for Auto Balance; `--model` rewrites `cli-config.json` `model`)
8. https://formulae.brew.sh/api/cask/cursor-cli.json (zap stanza, read 2026-12-17)
