# Kimi Code CLI, `kimi` (terminal)

Read 2026-12-16.

## Detection

- Binary `kimi`; `kimi acp` for editors (Zed, JetBrains). Kimi CLI is being succeeded by Kimi Code CLI (MoonshotAI/kimi-code). [1][2]

## Models

- Kimi models by default; K2.7 Code is the default in Kimi Code; other compatible providers configurable. [1][3]

## Model aliases

- `default_model` names an entry in `[models."<alias>"]`; the docs' example alias is `kimi-code/kimi-for-coding` with `model = "kimi-for-coding"`, and `/login` adds the `kimi-code/*` aliases. The older Kimi CLI uses the bare `kimi-for-coding`. Both resolve to K2.7 Code: the catalog reads the last path segment. [4]

## Context files

- `/init` generates `AGENTS.md` with project background, build steps and conventions (Kimi help pages, via search). [2]

## Prompt format

- No vendor guide. Kimi profile (providers/moonshot.md): Markdown, no reasoning requests.

## Pitfalls

- None specific.

## Unknowns

- Whether CLAUDE.md is read.

## Sources

1. https://raw.githubusercontent.com/MoonshotAI/kimi-code/HEAD/README.md (read 2026-12-16)
2. https://www.kimi.com/ja/help/kimi-code/cli-getting-started (search result, 2026-12-16)
3. https://www.kimi.com/resources/kimi-k2-7-code (read 2026-12-16)
4. https://www.kimi.com/code/docs/en/kimi-code-cli/configuration/config-files.html (read 2026-12-17)
