# Grok Build app, formerly Cursor (editor)

Read 2026-12-16.

## Detection

- `Grok Build.app` (cask `grok-build-app`, old token `cursor`); the bundle id is unchanged: `com.todesktop.230313mzl4w4u92`. Its `bin/code` shim installs as `cursor`. [1]
- SpaceX completed the Anysphere acquisition on 2026-08-14 and renamed Cursor to Grok Build on 2026-11-30 (press). The cask still lists both names. [2]
- The chat input placeholder "Plan, search, build anything" is how the existing `EditorFocus` recognises the agent pane. [3]

## Models

- Model picker (Cmd/Ctrl+/), default set in Settings > Models; the prompting page names no default. Press reports Cursor's agent harness and third-party models continue under Grok Build, with OpenAI models "on a countdown" (press headline, unverified). [4][5]

## Context files

- Agents Window: `.cursor/rules/*.mdc` with `description`/`globs`/`alwaysApply` front matter ("A plain `.md` file in `.cursor/rules` is ignored"); `AGENTS.md` in root and subdirectories. CLAUDE.md is not mentioned. [6]

## Prompt format

- @-mention files only when you know they matter; otherwise the agent searches. For voice: include file and function names and review the transcription. [4]

## Pitfalls

- Name collision with the Grok Build TUI (harnesses/grok-build-cli.md); detect the app by bundle id.

## Unknowns

- Default model after the rename.

## Model in use (local, read 2026-12-17)

- The app keeps its data in `~/Library/Application Support/Cursor` even after the rename (the `grok-build-app` cask's zap list), so its VS Code-style global store is `~/Library/Application Support/Cursor/User/globalStorage/state.vscdb` (`~/.config/Cursor/...` on Linux). [7]
- `state.vscdb` is VS Code's SQLite store, `ItemTable(key TEXT UNIQUE, value BLOB)`, in WAL mode when VS Code enables it. [8]
- The Agent's model is in the JSON value under the key `src.vs.platform.reactivestorage.browser.reactiveStorageServiceImpl.persistentStorage.applicationUser`: `aiSettings.modelConfig.composer.modelName` (per mode: `composer`, `cmd-k`, `background-composer`, `plan-execution`), with `aiSettings.composerModel` beside it. Not documented by the vendor; confirmed by an open-source tool that reads and writes exactly these fields (third party). [9]
- The same file holds chats (`cursorDiskKV`) and auth keys (`cursorAuth/*`); Sotto reads only the one settings value. "Auto" is stored as `auto…` ids and names no model.
- Sotto: `context/model.rs` (`cursor`), via the read-only reader in `context/sqlite.rs`.

## Sources

1. https://formulae.brew.sh/cask/grok-build-app (read 2026-12-16)
2. https://thenextweb.com/news/grok-build-cursor-rename-spacexsi-agents-window (search result; press)
3. apps/mac/Sources/SottoKit/Detection/AppDetection.swift (repo)
4. https://docs.grok.com/build/agents-window/agent/prompting (read 2026-12-16)
5. https://letsdatascience.com/blog/cursor-is-now-grok-build-openai-models-on-a-countdown (search result; press)
6. https://docs.grok.com/build/agents-window/rules (read 2026-12-16)
7. https://formulae.brew.sh/api/cask/grok-build-app.json (zap stanza, read 2026-12-17)
8. https://raw.githubusercontent.com/microsoft/vscode/main/src/vs/base/parts/storage/node/storage.ts (read 2026-12-17: `CREATE TABLE IF NOT EXISTS ItemTable (key TEXT UNIQUE ON CONFLICT REPLACE, value BLOB)`, `PRAGMA journal_mode=WAL` when `useWAL`)
9. https://raw.githubusercontent.com/Lolner95/use-kimi-on-cursor/main/src-tauri/src/cursor_settings.rs (read 2026-12-17; third party: `APPLICATION_USER_KEY`, `aiSettings.composerModel`, `modelConfig.<mode>.modelName`)
