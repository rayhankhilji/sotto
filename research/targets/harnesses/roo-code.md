# Roo Code (VS Code extension)

Read 2026-12-16.

## Detection

- VS Code extension; no bundle id of its own. Inside VS Code's chat area. [1]

## Models

- BYOK, any provider.

## Context files

- `.roo/rules/`, mode-specific `.roo/rules-{modeSlug}/` with `.roorules-{modeSlug}` fallback; `AGENTS.md` (fallback `AGENT.md`) from the workspace root, disable-able in settings (docs PR and official page via search). [1]

## Prompt format

- Mode-based (Architect, Code, Ask, Debug). By model.

## Pitfalls

- Subdirectory scanning behaviour disputed between sources.

## Unknowns

- Detection inside VS Code.

## Sources

1. https://docs.roocode.com/features/custom-instructions (search result, 2026-12-16)
