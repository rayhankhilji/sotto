# App builders: Lovable, Bolt, v0, Replit (web)

Read 2026-12-16.

## Detection

- `lovable.dev`, `bolt.new`, `v0.app` (and legacy `v0.dev`), `replit.com` (existing `AIWebTargets`); Replit desktop prefs `com.electron.replit`. [1][2]

## Models

- Not disclosed by any of the four pages read. Replit exposes tiers (Free, Auto, Power, Max). [3]

## Context files

- Lovable: project Knowledge. Bolt: Knowledge at account, project and team level. v0: project instructions. Replit: Skills. [3][4][5][6]

## Prompt format

- Lovable: plan first, ask for clarifying questions, set design direction early (tone words, fonts, patterns), build one component at a time, real copy, name concrete UI parts, state what to change and what to leave untouched, cover empty/loading/error states. [4]
- Bolt: define the architecture first, one feature at a time, small specific requests, say what changes and what stays. [5]
- v0: name the stack, design and UX preferences, require error, empty and loading states, build incrementally. [6]
- Replit: plain language, plan first for complex work, fix by describing what went wrong. [3]

## Pitfalls

- These tools rebuild whole pages from vague asks; scope each prompt to one change.

## Unknowns

- Models.

## Sources

1. apps/mac/Sources/SottoKit/Detection/WebTargets.swift (repo)
2. https://formulae.brew.sh/cask/replit (read 2026-12-16)
3. https://docs.replit.com/replitai/agent (read 2026-12-16)
4. https://docs.lovable.dev/prompting/prompting-one (read 2026-12-16)
5. https://support.bolt.new/best-practices/prompting-effectively (read 2026-12-16)
6. https://v0.app/docs/text-prompting (read 2026-12-16)
