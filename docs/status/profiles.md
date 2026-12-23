# profiles status

## Now

- First-prompt eval, outcome-led (2026-12-23, branch `claude/firstprompt-evals-*`).
  - The eval is in `packages/core/evals/firstprompt`: 31 first requests (20 dev, 11 held-out) plus 5 stage cases
    run in greenfield, early and established packs, each typed and spoken.
  - The headline metric is the built result. `build.ts` builds one self-contained HTML file from the raw words and
    from each writer's prompt, with the same model, settings and single turn. It then plays each build in headless
    Chrome, checks every element the person asked for, and ranks the screenshots blind.
  - `report.ts` adds deterministic guards: facts kept, scope limits (plan first, slices, stop), numbers and stack
    names nobody gave, and length against what was said. Expert-concept coverage is now only a diagnostic.
  - The writer keeps the speaker's words as the brief and asks for the whole scope in one go. It adds the technique
    for each quality, after their words, plus what only the context shows. It never adds a plan, milestones, a
    stop, a stack or numbers. `core/stage.rs` still reads the stage: established prompts carry real paths and gates.
  - The OpenRouter default is `openai/gpt-6.2-sol`.
- Authored prompts (2026-12-22, branch `claude/polymath-engine-*`): the model writes the prompt; the template is the
  fallback. Built and tested offline; the live model comparison, the full live eval and the blind judge are
  not run yet (the shared OpenRouter key reported $111.88 against the $20 cap, so live calls stopped).
  Ready to run: `bun packages/core/evals/polymath/live.ts --bin <sotto> --model <id> --out <file>` then
  `bun packages/core/evals/polymath/judge.ts --pair <before> <after>` (or `--rank a b c` across models).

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

- Round 2 (2026-12-17): what the tool can see and do now decides the prompt. Every work clause has a no-repo
  phrasing (defaults marked "for example", never "the project") and an optional known-stack phrasing; targets
  carry a `capability` (tools, deliverable: repo, pull-request, reply, builder; `research/targets/deliverables.md`)
  that picks the closing line. Every work type has a specialist checklist; the intent call gets the matched type's
  checklist, what is not stated and what the tool can do, and returns 2-4 suggestions rendered under "Specialist
  suggestions, not my requirements"; with no cue match it picks the type. Read-only cues drop change-making lines.
  Model clauses can depend on work type and read-only work; clauses that say "skip new tests" drop suggestions to
  add one. Model regexes match raw ids and picker labels; `modelAliases` per harness (Claude Code, Gemini CLI);
  `default`/`auto` mean the harness default; model precedence prefs > `Target.model` > `pack.model` (the context
  agent's `ModelPick`, used only for its harness) > harness default.
  Scores, same 40 cases and 137 targets:
  deterministic 92.9% (stage-4 outputs, new scorer) -> 98.4%; judge (qwen3.7-plus) on fixed extractions overall
  3.70 -> 4.20, faithful 4.70 -> 5.00, specialist 1.90 -> 3.50, harness 3.78 -> 3.51, model 3.15 -> 4.01;
  live end to end (DeepSeek V4.1 Flash extraction) 3.87 -> 4.21 (faithful 4.57, specialist 3.70; 2 of 137 ran out
  of room). Specialist per work type (fixed extraction): llm-app 5.0, data-ml 4.67, web 4.55, audio 4.5, docs 4.2,
  apple 4.14, cad 4.0, gfx 4.0, game 3.83, 3d 3.8, research 3.67, data-viz 3.5, refactor 3.25, swe-feature 3.21,
  backend 3.14, brand 3.0, video 3.0, bug-fix 2.87, prod 2.75, security 2.67, infra 2.43, android 2.0.
  Classifier on held-out rambles, cues only: `heldout.json` (30) top-1 70% / top-2 73% before fixes, 97% / 100%
  after (fixes were made on it); `heldout2.json` (20, written after and never tuned on) top-1 50% / top-2 50%, the
  misses mostly finding no type. With the model's pick when cues find none (live): heldout 29/30, heldout2 17/20.
  Round-2 live spend about $0.55 (OpenRouter $4.77 -> $5.27 including other agents' runs).

- Round 3 (2026-12-17): the five weakest work types got cited best practice (research/work-types.md sources
  55-61, read 2026-12-17). Bug fix: the clause asks for steps and expected versus actual, and to say what is
  needed instead of guessing; the checklist adds shrinking the repro and `git bisect`. Android: check the build
  files for toolkit and SDK levels and say what was found; the checklist adds offline-first (Room as source of
  truth, WorkManager sync with a network constraint), ViewModel versus SavedStateHandle, permissions and background
  limits. Infra: names the dry-run tools and applying the reviewed plan. Security: opens with a short threat
  model (entry points, trust boundaries) and severity, STRIDE per boundary, broken access control first. Production:
  expand-migrate-contract and the rollback metric, one staged canary at a time. Classifier: a strong cue in the
  repo's stack now counts 2 (was 1); general cues for frameworks (Django, Rails...), refactor phrasing ("without
  changing what it does"), viz phrasing ("over time", percentiles), security (CORS, exposure), YouTube, type
  scales; research trade-offs became strong. Lexicon: `backend/crdt-sync` no longer fires on "work offline and
  sync" (term renamed, alias replaced, negative tests in Rust and TS). Grok 4.5 and 4.6 added (release notes);
  Grok 5 has no xAI release, model page or API id as of 2026-12-17, so "Grok 5" resolves to the Grok family.
  Scores: judge on fixed extraction specialist 3.50 -> 3.72 (android 2.0 -> 3.33, infra 2.43 -> 3.43, security
  2.67 -> 3.33, production 2.75 -> 5.0, bug-fix 2.87 -> 4.47), faithful 4.99, overall 4.20 -> 4.23; live end to end
  4.21 -> 4.27 (faithful 4.57 -> 4.76, android faithful 3.0 -> 5.0, specialist 3.75). Deterministic 98.2%.
  Classifier, cues only: heldout2 10/20 -> 19/20 top-1 (tuned on, now a regression check); heldout3 (25 rambles
  written before any round-3 change, never tuned on) 12/25 -> 17/25 top-1 and top-2; heldout 29/30 unchanged;
  matrix top-two 100%. Spend $0.15 (OpenRouter $5.33 -> $5.48).
- Vocabulary upgrades (2026-12-17): by default (`vocabulary: "upgrade"`, global setting, `config.set`) the intent
  call writes the brief in the field's precise terms instead of the speaker's lay wording and reports each
  replacement; `CompiledPrompt.upgrades: [{ said, term, why, entryId? }]` (Rust, TS and Swift contracts) feeds the
  card's "you said X -> Y" and Home's lexicon. Core keeps one only if `said` is in the utterance, every name and
  number in it survives into `term`, and the prompt says `term`; the chosen lexicon terms' `replaces` count too,
  terms are matched to lexicon entries for `entryId`, and fidelity treats a declared term as chosen. "keep" is the
  old behaviour. The preference rides in the user message with its own worked example, so the cached system
  prompt is shared. `vocabulary.json`: 16 lay-wording cases (deterministic test with upgrade-mode replies; live
  with `live.ts --cases vocabulary.json`). The judge's "faithful" now means intent kept (`--rubric wording` gives
  the old definition). Live, deepseek-v4.1-flash extraction, qwen3.7-plus judge, keep -> upgrade:
  vocabulary.json lay phrase gone 7/16 -> 14/16, upgrades recorded 0 -> 11/16, names kept 16/16 both, faithful
  4.81 -> 4.50 (4.80 and 5.00 with two earlier wordings; 16 cases, one score moves it 0.2), specialist 3.56 ->
  3.81, overall 4.21 -> 4.22; matrix (132 paired prompts) faithful
  4.86 -> 4.72, specialist 4.26 -> 4.08, overall 4.54 -> 4.47, all of the faithful drop from clarifying questions
  (2 -> 12 of 137); on the 119 pairs both compiled, faithful 4.85 -> 4.91, overall 4.51 -> 4.54. Fixed extraction
  is byte-identical (outputs.json unchanged); re-judged with the intent rubric: faithful 4.89, specialist 4.02,
  overall 4.42. Upgrade mode thinks about 40% longer without the worked example (14% with it); the intent call's
  max_tokens went 3000 -> 4000 after 28/137 replies ran out of room. Spend $1.10 (OpenRouter $5.50 -> $6.59).

## Per-model differences

Rendered closing lines for one request (a game change, done-when given, in a model-led coding agent that edits
and runs; `cargo test print_family_table -- --ignored --nocapture`). Every row also gets the harness's deliverable
line ("Make the change in the repo and check that it works before you report back."), except where a model
clause covers it. Layout: Claude XML tags; GPT Markdown; Gemini Markdown with constraints first; others Markdown.

| Model                                                                       | Added at minimal / normal / ambitious scope                                                                                                                          | Why (cited)                                                                                                                                                                                                                                        |
| --------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Opus 5.5                                                                    | evidence line; ambitious: "Be ambitious...", done-when checklist                                                                                                     | Anthropic: state scope explicitly; long runs keep a checklist (`providers/anthropic.md#scope-and-constraints`, `#done-when`)                                                                                                                       |
| Sonnet 5.5                                                                  | minimal: "stop and report, don't add features, tests, files..."; evidence line                                                                                       | Sonnet adds unrequested tests and files (`anthropic.md#scope-and-constraints`)                                                                                                                                                                     |
| Haiku 5.5                                                                   | normal and ambitious: "Keep going until everything I asked for is done", "Before you call a code change done, run a real check"; research: "The current date is ..." | more explicit scaffolding than Opus: stops early and reports unchecked changes (`anthropic.md#done-when`, `#tool-use`)                                                                                                                             |
| Fable 5.2                                                                   | ambitious: "You are the owner and long-term maintainer"; constraints phrased "ask before", never "never"                                                             | reads "never" as absolute; widens scope when told it owns the code (`anthropic.md#scope-and-constraints`)                                                                                                                                          |
| GPT-6.3                                                                     | normal: "Implementation details I haven't specified are your call"; ambitious: + "If something blocks part of this, finish the rest..."                              | describe result and decisions, not steps; unsupervised runs finish the unblocked part (`providers/openai.md#scope-and-constraints`, `#done-when`)                                                                                                  |
| GPT-6.2                                                                     | minimal: "Reuse the existing logic, skip new tests unless I asked..." (and suggestions to add tests are dropped); normal: decisions line                             | GPT-6.2 coding-style guidance (`openai.md#scope-and-constraints`)                                                                                                                                                                                  |
| Gemini 4                                                                    | ambitious: "list any questions about edge cases ... then run to completion"; read-only: "Give the full detail rather than a short summary"                           | constraints first, align before long runs, terse by default (`providers/google.md`)                                                                                                                                                                |
| Grok 4.7, DeepSeek R series, Llama/local                                    | "When you finish, tell me what you changed and how you checked it."                                                                                                  | reasoning models: describe the result's shape, not steps; R1 paper: zero-shot, state the output format (`providers/xai.md`, `deepseek.md#models`, `meta-local.md`)                                                                                 |
| DeepSeek V4 Pro/Flash, Qwen3 Max/Coder, Kimi K2.7 Code, GLM 5.x, MiniMax M4 | nothing beyond the deliverable                                                                                                                                       | their docs give no prompt-text guidance, only harness settings (thinking mode, effort, sampling); none says to ask for written reasoning, and no model gets "think step by step" (`deepseek.md`, `qwen.md`, `moonshot.md`, `zai.md`, `minimax.md`) |

No model is asked to reason step by step or show its reasoning (test `the_closing_differs_by_model_where_the_guidance_does`).

## Decisions

- **Writer: the person's words are the brief, plus technique, never limits (2026-12-23).**
  - The owner built `game-desert-worms` from three prompts, one run each:
    - the raw words built everything;
    - the old writer's prompt lost "Dune", "worms" and the feel;
    - a hand-written expert brief said "write PLAN.md, build milestone 1 and stop", so most of the game was never
      built.
  - Built-result test (`build.ts`). Builder: Sonnet 5.6, effort low, one turn, one file. Writer: GPT-6.2 Sol.
    Cases: `game-desert-worms` and `web3d-hero-blob`, 2 repeats each, 12 builds per case.
  - Blind rankings by an Opus 5.6 judge, over 4 rankings:
    - raw words: first 0/4, mean rank 2.5;
    - light touch (tidied words, nothing added): first 2/4, mean rank 2.0;
    - words plus expert technique, no milestones or stop: first 2/4, mean rank 1.5. It ranked above raw 4/4;
      light touch did 2/4.
  - Element checks (Sonnet 5.6 reads screenshots and source):

    | case                      | raw   | light | expert |
    | ------------------------- | ----- | ----- | ------ |
    | worms (yes/partial of 52) | 42/10 | 46/6  | 46/6   |
    | blob (of 12)              | 12    | 12    | 12     |

  - Every build ran; one raw build logged shader errors.
  - Too small to call between light and expert; both Sotto arms were at least as good as raw, and raw never won.
    The shipped writer is the expert arm without its stack and starting-value suggestions.
- **OpenRouter default stays `openai/gpt-6.2-sol`, rechecked on the outcome-led checks (2026-12-23).**
  - Comparison: the shipped writer on GPT-6.2 Sol vs Haiku 5.5, all 84 prompts.
  - Facts kept: 99.3% vs 99.3% (same).
  - Prompts adding numbers nobody gave: 8 vs 28.
  - Inventions: 1 vs 3.
  - Stage-appropriate: 21/22 vs 20/22.
  - First preview p50: 1.29 s vs 0.77 s, both inside the ~1.8 s bar.
  - The earlier choice rested on an Opus judge comparing prompt text. That judge preferred longer, more technical
    prompts and is no longer used to pick writers.
- **Recommended, not built: route kickoffs to a stronger model.** Measure it by built results first.
- Guidance has two layers: harness (repo access, file references, plan modes) and model (structure, scope clauses).
- Old `AgentKind` ids stay on the wire; catalog harness ids go in a new optional field old Swift ignores.
- Model ids resolve by ordered regex over a normalised id (provider prefix and `[..]` suffix stripped); each family
  has a fallback entry so an unseen version still gets its family's guidance.
- Work-type clauses state no numbers: what the user didn't say becomes one question or a "match the project" clause.
  With no repo the clause picks a default and says "for example"; specialist suggestions may carry typical values
  because they are labelled as suggestions.
- What to hand back follows the harness capability, not the model: chats reply with complete code, repo agents
  change and check, cloud agents open a pull request, builders work in their own project.

## Asks

- mac: `Target.harness` is already sent (thanks); optionally send `workType` when the user pins one.
- mac: read detection from `TargetCatalog` (bundle ids, processes, web sites, title names) instead of the
  hand-kept lists; `com.openai.chat` is now ChatGPT Classic and `com.openai.codex` is the ChatGPT/Codex app;
  `com.exafunction.windsurf` is Devin Desktop; the Cursor bundle id is the Grok Build app.

## Risks

- First-prompt eval: the built-result sample is small (2 cases, 2 repeats, 4 blind rankings). The builds were
  one-turn, single-file builds, not agent sessions. Screenshots come from software GL with a fixed input script,
  so a game whose loop isn't reached by that script looks worse than it is. Treat the light-vs-expert result as
  undecided, and grow the sample before changing the writer's balance again.
- The stage thresholds (`core/stage.rs`: 25 code files, or 8 commits with 3+ files, or tests plus CI or gates)
  were set by reasoning, not fitted to data. A large monorepo trimmed to 40 tree entries still reads as
  established, and a docs-only repo reads as greenfield.
- Authored prompts, from three live pairs: a kickoff may come back as depth `task` with the kickoff anatomy unlabelled
  (the writer guidance was tightened after); an upgrade can pair a lay phrase with the fix rather than the thing's
  name ("double charge" -> "idempotency key") or with a description ("the padding thing is hacky" -> "fixed 300pt
  bottom padding"). Upgrades are filtered to what was said and written, but not judged for being the right name.
- The polymath eval set (`packages/core/evals/polymath`: 30 rambles in three tiers, 10 drafts, four rich packs) has
  only a shape test offline; its metrics and judge need a live run.

- Vocabulary upgrades raise the clarifying-question rate (2 -> 12 of 137 matrix prompts live), which the judge scores
  as unfaithful; three prompt wordings tried, the calmest kept. Upgrade mode also costs reasoning tokens (latency).
  A model's term can still go past what was said ("tap the wrong button" -> "touch target size" beside layout
  shift); the recorded upgrade makes that visible to the user.

- The judge objects to repo agents being told to check their work on infra, Android and video (no emulator,
  no cluster), and to both assuming and asking about missing specifics; harness 3.51 is partly that.
- Weakest specialist depth now: backend (2.86), refactor (2.75-3.0), 3D (2.8-3.4), brand (3.0). Live
  faithfulness still drops on cases that end in a clarifying question (CAD, video: the judge scores a question as
  not doing the task).
- heldout3 misses (cues alone; the model's pick covers them live): grass and night-sky shader effects with no
  shader words, a per-PR preview environment, a captioned teaser, naming a product, a "write up", an account
  takeover check, and a performance regression.
- Fixed-extraction pins are per case, so a chat target can see a suggestion naming a repo file (cad-enclosure in
  chatgpt-web); live compiles extract per target and are told what the tool can do.
- Claude Code aliases assume the Anthropic API mapping; on Bedrock or Vertex, or with `ANTHROPIC_DEFAULT_*_MODEL`
  remaps, `sonnet`/`haiku` can be older or other models. The session transcript's model id, which the context
  gatherer prefers, is right.

- Several vendors publish no prompting guidance (SpaceXAI coding guide 404, Mistral, Cognition SWE models); those
  entries fall back to generic Markdown and say so.
- The classifier cues and thresholds were tuned on the eval rambles (top-two 67.5% -> 100%), so expect lower
  accuracy on real speech; the deterministic score partly uses catalog text, so the judge score is the fairer one.
- Paradev and several bundle ids come from reports rather than vendor docs (see each note's unknowns).
