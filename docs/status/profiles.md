# profiles status

## Now

- Nothing in flight; next ideas under Risks.

## Done (verified)

- Stage 1 (2026-12-16): cited notes in `research/targets/` (52 harnesses, 12 providers) and
  `research/work-types.md` (22 work types, 52 sources). Claims carry URL and date read; unknowns are listed per note.
- Stage 2 (2026-12-16): `catalog/` (targets, providers, models, work types) with JSON Schemas and
  `catalog/catalog.test.ts` (schema, source anchors, cross-references, model self-resolution, legacy parity).
  `bun catalog/build.ts` generates `apps/mac/Sources/SottoKit/Detection/Catalog.generated.swift`;
  `CatalogSyncTests` (swift test) keeps it in agreement with AppCatalog, AgentProcess and AIWebTargets.

- Stage 3 (2026-12-16): matrix eval in `packages/core/evals/matrix`: 40 rambles across 22 work types, 137
  harness/model targets (55 harnesses, 10 providers). The Rust engine compiles every case with a fake model
  (`cargo test matrix`, pinned in `outputs.json`); `score.ts` checks layout, file references, kept wording, invented
  numbers, work-type specifics, chat fit and model clauses (`bun test`, floor 0.78); `report.ts` prints the table;
  `live.ts` compiles through the daemon with a real model and has a second model judge. Baseline: deterministic
  78.8% (fake) / 77.5% (live extraction); judge 3.82/5 (specialist 1.75, model 3.67, harness 4.11). Spend $0.08.

- Stage 4 (2026-12-16): the Rust compiler reads the embedded catalog (`apps/engine/src/core/catalog.rs`) for
  target resolution (harness + provider + model + work type), layout, file references, model clauses and
  work-type clauses and done-when lines. `Target` gains optional `harness` and `workType`; `CompiledPrompt` gains
  `workType`. Catalog cost ~37 µs per compile (parse ~21 ms once, in `warm()`). Scores, same 40 cases:
  deterministic 78.8% -> 94.2% (floor now 0.93); judge on fixed extractions 3.44 -> 3.71 (specialist 1.26 -> 1.93,
  model 2.85 -> 3.18, harness 3.58 -> 3.75, web 3.44 -> 3.82); live end to end 3.82 -> 3.87. Total live spend
  about $0.42.

## Decisions

- Guidance has two layers: harness (repo access, file references, plan modes) and model (structure, scope clauses).
- Old `AgentKind` ids stay on the wire; catalog harness ids go in a new optional field old Swift ignores.
- Model ids resolve by ordered regex over a normalised id (provider prefix and `[..]` suffix stripped); each family
  has a fallback entry so an unseen version still gets its family's guidance.
- Work-type clauses state no numbers: what the user didn't say becomes one question or a "match the project" clause.

## Asks

- mac: `Target.harness` is already sent (thanks); optionally send `workType` when the user pins one.
- mac: read detection from `TargetCatalog` (bundle ids, processes, web sites, title names) instead of the
  hand-kept lists; `com.openai.chat` is now ChatGPT Classic and `com.openai.codex` is the ChatGPT/Codex app;
  `com.exafunction.windsurf` is Devin Desktop; the Cursor bundle id is the Grok Build app.

## Risks

- Several vendors publish no prompting guidance (SpaceXAI coding guide 404, Mistral, Cognition SWE models); those
  entries fall back to generic Markdown and say so.
- The classifier cues and thresholds were tuned on the eval rambles (top-two 67.5% -> 100%), so expect lower
  accuracy on real speech; the deterministic score partly uses catalog text, so the judge score is the fairer one.
- Paradev and several bundle ids come from reports rather than vendor docs (see each note's unknowns).
