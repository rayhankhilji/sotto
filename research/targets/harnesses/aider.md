# Aider (terminal)

Read 2026-12-16.

## Detection

- Process `aider` (a Python entry point; argv may show `python …/aider`). AiderDesk GUI: bundle id `com.hotovo.aider-desk`. [1][2]

## Models

- Any model the user configures; no default assumed.

## Context files

- No automatic AGENTS.md (not mentioned); conventions go in a file loaded read-only with `/read CONVENTIONS.md` or `read:` in `.aider.conf.yml`. [3]

## Prompt format

- Add only the files that need changes; work in small steps; `/ask` to agree an approach first; paste error output. [4]

## Pitfalls

- Files must be added to the chat to be edited; a prompt that names files helps the user `/add` them. Sotto should name files exactly.

## Unknowns

- Whether current Aider reads AGENTS.md automatically.

## Sources

1. apps/mac/Sources/SottoKit/Detection/AppDetection.swift (repo)
2. https://formulae.brew.sh/cask/hotovo-aider-desk (read 2026-12-16)
3. https://aider.chat/docs/usage/conventions.html (read 2026-12-16)
4. https://aider.chat/docs/usage/tips.html (read 2026-12-16)
