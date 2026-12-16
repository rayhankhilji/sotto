# profiles status

## Now

- Stage 3: matrix eval over work types × harness/model combos (`packages/core/evals`), then stage 4: the Rust
  compiler reads the catalog for target resolution and work-type clauses.

## Done (verified)

- Stage 1 (2026-12-16): cited notes in `research/targets/` (52 harnesses, 12 providers) and
  `research/work-types.md` (22 work types, 52 sources). Claims carry URL and date read; unknowns are listed per note.
- Stage 2 (2026-12-16): `catalog/` (targets, providers, models, work types) with JSON Schemas and
  `catalog/catalog.test.ts` (schema, source anchors, cross-references, model self-resolution, legacy parity).
  `bun catalog/build.ts` generates `apps/mac/Sources/SottoKit/Detection/Catalog.generated.swift`;
  `CatalogSyncTests` (swift test) keeps it in agreement with AppCatalog, AgentProcess and AIWebTargets.

## Decisions

- Guidance has two layers: harness (repo access, file references, plan modes) and model (structure, scope clauses).
- Old `AgentKind` ids stay on the wire; catalog harness ids go in a new optional field old Swift ignores.
- Model ids resolve by ordered regex over a normalised id (provider prefix and `[..]` suffix stripped); each family
  has a fallback entry so an unseen version still gets its family's guidance.
- Work-type clauses state no numbers: what the user didn't say becomes one question or a "match the project" clause.

## Asks

- mac: read detection from `TargetCatalog` (bundle ids, processes, web sites, title names) instead of the
  hand-kept lists; `com.openai.chat` is now ChatGPT Classic and `com.openai.codex` is the ChatGPT/Codex app;
  `com.exafunction.windsurf` is Devin Desktop; the Cursor bundle id is the Grok Build app.

## Risks

- Several vendors publish no prompting guidance (SpaceXAI coding guide 404, Mistral, Cognition SWE models); those
  entries fall back to generic Markdown and say so.
