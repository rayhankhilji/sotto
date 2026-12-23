# Grok Build TUI, `grok` (terminal)

Read 2026-12-16.

## Detection

- Binary `grok` (cask `grok-build` installs `agent-host-…` as `grok`). [1][2]

## Models

- Configurable; settings example default `"grok-build"`; `grok-4.7` is the API model behind it; Grok 4.7 Fast is Grok Build-only. BYOK models allowed. After the Cursor rename (2026-11-30) the TUI carries Cursor's agent harness and third-party models. [2][3][4]

## Model aliases

- `[models] default` in `~/.grok/config.toml` names either a model id (the docs' example is `grok-build`) or the key of a `[model.<key>]` block whose `model` field is the id; `GROK_DEFAULT_MODEL` and `-m` override it. The keys are the user's own names, not documented aliases, so the context gatherer reads through them to the id; `grok-build` already resolves. [6]

## Context files

- Per directory: `AGENTS.md`/`Agents.md`/`AGENT.md`, `CLAUDE.md`/`Claude.md`/`CLAUDE.local.md`, `.grok/rules/*.md`; plain `*.md` in `.claude/rules/` and `.cursor/rules/` (not `.mdc`); global `~/.grok/`; root → cwd, deeper wins; no size cap, but "short, specific instructions are followed more reliably". [5]

## Prompt format

- `@path` file references; Plan mode edits only Markdown until approved. [2]

## Pitfalls

- Name collision: "Grok Build" is both this TUI and the renamed Cursor desktop app. Detect by process (`grok`) vs bundle id.

## Unknowns

- Default model in the built-in catalog.

## Sources

1. https://formulae.brew.sh/cask/grok-build (read 2026-12-16)
2. https://docs.grok.com/build/overview (read 2026-12-16)
3. https://docs.grok.com/developers/grok-4-7 (read 2026-12-16)
4. https://thenextweb.com/news/grok-build-cursor-rename-spacexsi-agents-window (search result; press)
5. https://docs.grok.com/build/features/project-rules (read 2026-12-16)
6. https://docs.x.ai/build/settings (read 2026-12-17)
