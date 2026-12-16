# Devin Desktop, formerly Windsurf (editor)

Read 2026-12-16.

## Detection

- `Devin.app`, bundle id still `com.exafunction.windsurf` (cask `devin-desktop`, old token `windsurf`); Next channel `com.exafunction.windsurfNext` (`Devin - Next.app`). Terminal command `devin-desktop` replaces `surf`. [1][2][3]

## Models

- Devin Local (local agent, same architecture as Devin CLI); SWE-1.6; frontier models via "Devin Fusion" lead/sidekick pairing; other agents over ACP. Sessions can move to Devin Cloud. [3][4]

## Context files

- `.devin/rules/` (preferred), `.windsurf/rules/` fallback, legacy `.windsurfrules`, `AGENTS.md`/`agents.md`; `.cursor/rules` can be imported. [3]

## Prompt format

- Devin's guide (harnesses/devin-web.md): be specific, give success criteria and existing patterns, set checkpoints. [5]

## Pitfalls

- The existing AppCatalog maps this bundle id to `.other`; it should map to a Devin profile.

## Unknowns

- Which model a given session runs.

## Sources

1. https://formulae.brew.sh/cask/devin-desktop (read 2026-12-16)
2. https://formulae.brew.sh/cask/devin-desktop@next (read 2026-12-16)
3. https://docs.devin.ai/desktop/devin-desktop-faq (read 2026-12-16)
4. https://devin.ai/desktop (read 2026-12-16)
5. https://docs.devin.ai/essential-guidelines/instructing-devin-effectively (read 2026-12-16)
