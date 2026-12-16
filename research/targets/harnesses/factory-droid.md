# Factory Droid (terminal and desktop)

Read 2026-12-16.

## Detection

- Binary `droid` (cask `droid`). Desktop `Factory.app`, bundle id `ai.factory.desktop` (cask `factory`; prefs also list `com.electron.factory`). [1][2]

## Models

- Not stated on the context page; Droid is multi-provider. Unknown default.

## Context files

- `AGENTS.md` plus `agents.md`, `Agents.md`, `CLAUDE.md`, `Claude.md`; `DESIGN.md` always-on design guidance; `SKILL.md`; searched cwd → git root including `.factory/`, `.agents/`, `.agent/`; personal `~/.factory/`; 80,000-character initial load. "The current user request outranks standing instructions." [3]

## Prompt format

- No prompting guide found. Generic, by model.

## Pitfalls

- A DESIGN.md is loaded for every turn; brand/design prompts can point to it instead of restating it.

## Unknowns

- Default model.

## Sources

1. https://formulae.brew.sh/cask/droid (read 2026-12-16)
2. https://formulae.brew.sh/cask/factory (read 2026-12-16)
3. https://docs.factory.com/cli/configuration/agents-md (read 2026-12-16)
