# Agent orchestrators: Conductor, Emdash, Sculptor

Read 2026-12-16. Same shape as T3 Code and Paradev: a desktop shell that runs CLI agents in worktrees.

## Detection

- Conductor: `com.conductor.app` (cask `conductor`). Emdash: `com.emdash.stable` (cask `emdash`). Sculptor (Imbue): prefs `com.electron.sculptor` (cask `sculptor`). [1][2][3]

## Models

- The wrapped agent's.

## Context files

- The wrapped agent's.

## Prompt format

- Profile by the inner agent; generic Markdown when unknown.

## Pitfalls

- Bundle id alone cannot tell which agent a thread runs.

## Unknowns

- Inner agent identity.

## Sources

1. https://formulae.brew.sh/cask/conductor (read 2026-12-16)
2. https://formulae.brew.sh/cask/emdash (read 2026-12-16)
3. https://formulae.brew.sh/cask/sculptor (read 2026-12-16)
