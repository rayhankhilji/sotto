<!--
Exemplar kickoff brief (redacted: session links removed). It is the shape a "kickoff" prompt aims for:
frame with real paths, the user's words quoted once, a diagnosis with file evidence to confirm, numbered
work with exact interfaces, measurable acceptance, constraints, process with the real gates, report back.
The engine's writer guidance is derived from these principles; this text is never sent to a model.
The Mac agent's companion brief was not available to this branch and is not included.
-->

You are rebuilding the quality of Sotto's prompt compiler. Sotto is a macOS voice tool: the user holds fn, rambles, and Sotto turns that into the prompt they hand their coding agent or AI tool (Claude Code, Codex, Cursor, Devin, ChatGPT, DeepSeek/Qwen, Grok Build, T3 Code, paradev and ~70 others in catalog/targets.json). The engine is Rust in apps/engine, with TS contracts in packages/contracts and evals in packages/core/evals.

## The user's verdict (verbatim, the owner of the product)

"the way our prompt refactors are terrible and shitty bro it has to be a lot better please. I feel like its terrible quality its like u doesn't really understand what I want form this. it should make everyone using ai into a 180IQ polymath who knows everything and every perfect technical term from any and all fields of knowledge and slots that in to replace what u did already. … build it to a 100x standard"

## Why it's bad today (my diagnosis; confirm it yourself)

- apps/engine/src/core/intent.rs `INTENT_SYSTEM`: the model never writes the prompt. It fills a JSON form (outcome, specifics, constraints, doneWhen, specialist…), and apps/engine/src/core/render.rs assembles fixed sections. Output reads like a form, e.g. from packages/core/evals/matrix/outputs.json:
  "Make the platformer's jump feel snappier… In my words: "feels floaty…" … Use the engine and target frame rate this project already uses. Match the controls… Follow the patterns this codebase already uses… Specialist suggestions, not my requirements (use what fits and say which you used): - … Make the change in the repo and check that it works before you report back."
- The model is told to keep the speaker's vivid phrases "word for word, without tidying their wording", and expert terms are capped at two, chosen only from a 275-entry lexicon (lexicons/*.json). The vocabulary-upgrade work (now merged into this base) bolted an `upgrades` list on top, but the template and caps remain.
- The default model is a cheap fast tier.

## What to build

1. **Expert rewrite.** The model authors the prompt itself, as a world-class practitioner of every field the request touches would write it to their agent:
   - First identify the fields involved (could be game feel + audio DSP, or contract law + UX writing, or color science + typography, or ML evaluation, CAD tolerancing, video editing, finance, biology, anything).
   - Then rewrite in the speaker's first person, replacing every lay phrase with the canonical term of the right field ("floaty jump, hangs at the top" → apex hang time, asymmetric gravity / fall multiplier, variable jump height, coyote time, jump buffering), stating the request with the precision and mental model of that expert, so it reads like a 180-IQ polymath wrote it.
   - Dense, confident, imperative, no filler, no "In my words", no hedged "suggestions, not my requirements" blocks, no generic boilerplate lines ("follow the patterns this codebase uses"). Only include a done-when / verification ask when it adds real value, phrased specifically.
   - Fidelity stays absolute: every name, number, path, file, identifier, quoted string and stated constraint is kept, the intent is not changed, and no new product decisions are invented. Expert technique the request obviously implies is welcome; a genuinely new choice should be framed as a choice for the agent ("pick X or Y based on …"), briefly.
   - No unlimited cap on terms: use as many precise terms as the content warrants. The lexicon becomes grounding/hints, not a whitelist.
2. **Structured side-channel kept.** The reply still carries what the app needs: the prompt text, `upgrades` [{said, term, why, entryId?}] listing every lay→expert substitution (this is how the user learns the words, so `why` must be a crisp one-line definition), the clarifying-question gate (rare: only when two readings give different builds), workType, and fidelity checking (names/numbers/paths preserved; flag anything ungrounded). Keep the existing `CompiledPrompt` contract fields working so the Mac app and CLI don't break; change `profile` versions as needed. Retarget (`compile.retarget`) must still work without a model call: adapt the existing prompt's surface formatting per harness rather than re-templating.
3. **Per-harness / provider / model / work-type adaptation stays**, but as writer guidance and light post-processing (file mention syntax like @path for some CLIs, XML sections for long Claude prompts, terse markdown for Codex, chat tools can't run tests, etc.), driven by the existing profiles/catalog, not by templates. Keep `vocabulary: "keep"` working (rewrite for clarity but keep the speaker's wording).
4. **Streaming preview still works**: `compile.partial` should show the prompt text as it is written (order the JSON so the prompt streams early, or stream the prompt as plain text followed by a JSON trailer: your call, measured). First preview p50 must not regress versus today (~1.4 s live).
5. **Default model.** Pick the default by measurement, not by name: compare 3–5 candidates available on OpenRouter (strong-but-fast tiers from Anthropic, OpenAI, Google, DeepSeek/Qwen, xAI) on blind quality and latency; choose the best quality whose first-preview p50 stays ≤ ~1.5 s and total p50 ≤ ~4 s. The user also complained it's slow, so latency matters.
6. **New RPC for the type-ahead prompt coach** (the Mac agent is building the UI against this exact contract in parallel; keep these names):

   ```ts
   "prompt.suggest": {
     params: { requestId: string; text: string; target: Target; context: ContextPack };
     result: PromptSuggestion;
   }
   interface PromptSuggestion {
     kind: "suggestion";
     worth: boolean;          // false → prompt "" and upgrades []: the app shows nothing
     prompt: string;          // the optimised prompt, ready to swap into the field
     upgrades: VocabularyUpgrade[];
     gist: string;            // ≤ 70 chars, what changes, e.g. "Names it: asymmetric gravity, coyote time, jump buffer"
     timings: Timings;
   }
   ```

   - Input is text the user is typing into an agent's input box: already a prompt draft, not a ramble. Rewrite it with the same expert-rewrite engine; never ask a question; `worth` is false when the text is too short or not a request, or the rewrite would not be a clear improvement (decide with a cheap local pre-check before any model call where possible, plus the model's own judgement).
   - It streams `compile.partial` with its requestId, and `compile.cancel` cancels it.
   - Add it to packages/contracts/src/rpc.ts, the Rust contracts and daemon, apps/cli/README.md, and a CLI subcommand (e.g. `sotto suggest "<text>"`). Do NOT edit apps/mac (the Mac agent owns it and writes the Swift mirror).
7. **Evals that prove it (this is the bar):**
   - A new case set of ≥ 24 realistic rambles in the user's style (lowercase, run-on, slang, typos, "like", "bro") spanning many fields, not just software: games, audio, 3D, brand/design, typography, video, research/science, ML, data/finance, legal/compliance, CAD/hardware, iOS, backend, writing. Plus ≥ 8 typed-draft cases for prompt.suggest, including 2 that should come back worth=false.
   - Blind pairwise judging, old vs new, randomized order, a strong judge model, rubric: understood what I meant, expert precision/terminology, would get a better result from the agent, fidelity (nothing lost, nothing invented). Report win rate with counts.
   - Deterministic metrics: names/numbers/paths kept (must be 100%), lay phrases remaining, terms per prompt, invented-requirement flags, latency p50/p95 (first preview and total).
   - Put 5 full before/after pairs, verbatim, in the PR body.
   - Keep the existing deterministic eval tests green, updating expectations that encoded the old template where the new behaviour is intended (say which).

## Constraints

- OpenRouter budget: run `bash scripts/openrouter-budget.sh` before every live batch. Current spend is about $6.59. The hard stop is $18 total; your allowance this round is $6.00, so stop live calls by $12.60. Prefer short case sets for model comparison, then the full set for the final.
- Don't copy any vendor's proprietary system prompt verbatim. Write your own.
- No model names in commit messages, code comments or the PR text beyond what is needed to name the chosen default model in config/docs.
- Never log prompt text.
- Files you own: apps/engine, apps/cli, packages/contracts, packages/core (evals), lexicons, catalog only if strictly needed (then run `bun catalog/build.ts` and commit the generated Swift), docs/status/profiles.md, SOTTO.md decisions log. Don't edit apps/mac, apps/cloud, design/ or the sotto-app repo.

## Git

- Work in a new worktree: `cd /home/user/sotto && git fetch origin && git worktree add -b claude/polymath-engine-$(date +%s) /home/user/wt/polymath origin/claude/v6-polymath-1797613722`. That base already has every open PR merged (Chrome repo resolution, fast-compile streaming, vocabulary upgrades, corner icon, Willow pill), and all gates pass on it.
- Use `CARGO_TARGET_DIR=/home/user/wt/polymath-target` to avoid clobbering other builds.
- Commit with these exact trailer lines at the end of each message:
  Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
  Claude-Session: <session-url>
- Push only your branch, never force-push. Open a PR into `claude/v6-polymath-1797613722` with `gh api repos/rayhankhilji/sotto/pulls -f title=... -f head=<branch> -f base=claude/v6-polymath-1797613722 -F body=@file`. The body says what changed, why, the evals, the 5 before/after pairs and the checks, and ends exactly with:

🤖 Generated with [Claude Code](https://claude.com/claude-code)

<session-url>

## Gates (run all, report literal tails)

- in apps/engine: `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, `cargo test`, `cargo build --release`
- `SOTTO_BIN=<target>/release/sotto bun test apps/cli/test` and `SOTTO_BIN=… bash scripts/e2e.sh`
- `bun run check`, `bun catalog/build.ts --check`
- in apps/mac: `PATH=/opt/swift/usr/bin:$PATH swift test`, with and without `SOTTO_DAEMON_BIN=<release binary>` (the Swift contract tests must still pass against your daemon).

## Report back

PR link; the diagnosis you confirmed; the design; the chosen default model with the comparison table; eval results with counts; the 5 before/after pairs; latency before/after; spend; every gate with its literal output; anything not done and why.
