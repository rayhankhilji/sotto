# compiler status

## Now

- Done with the brief. Open: the contracts Asks below.

## Done

- `@sotto/core` (API unchanged since v0, one addition: `CoreTermUse`). Pipeline: retrieve → intent (one structured LLM call, validated, one repair) → gate → tidy → deterministic render per target → fidelity.
  Verified: root `bun run check` green (117 core tests incl. the fixture suite; perf test asserts retrieve + render + fidelity < 20 ms).
- Lexicons: 8 fields, 276 entries (graphics 38, web 36, audio 35, motion 35, dataviz 34, backend 34, 3d 32, mobile 31) + `lexicon.schema.json`. Every source fetched and confirmed by `bun run --cwd packages/core lexicons:verify` (HTTP 200 and the page mentions the term or an alias); unconfirmable entries were cut.
- Evals (`packages/core/evals/`): 36 fixtures (fresh 13, minimal 9, follow-up 6, ambiguous 4, verbatim 3, plus the two orchestrator QA cases) with realistic context packs.
  - Deterministic suite (`deterministic.test.ts`, part of `bun test`): fake model reply per fixture; checks mode, retrieval, kind, the user's words, fidelity, hygiene, fragments, duplicates, term prose, chosen terms, real paths, scope; answers the question for ambiguous cases; retargets every prompt to all five agents.
  - Live runner: `scripts/openrouter-budget.sh && OPENROUTER_API_KEY=proxy-injected bun run eval -- --model openrouter/<model> [--judge openrouter/<model>] [--only a,b] [--show]`. Uses `@sotto/providers`; retries rate limits; exits 1 if any deterministic check fails.
- Live results (36 fixtures; "pass" = every deterministic check passes). Haiku and Qwen on the final code; Sonnet once, on the code one commit before the final tidy threshold change:

  | model                       | pass  | words kept | untraced-free | fragments | dupes | median model ms |
  | --------------------------- | ----- | ---------- | ------------- | --------- | ----- | --------------- |
  | anthropic/claude-haiku-5.5  | 27/36 | 30/33      | 30/33         | 29/30     | 26/30 | 2094            |
  | qwen/qwen3.5-9b             | 25/36 | 31/33      | 31/33         | 30/30     | 28/30 | 1125            |
  | anthropic/claude-sonnet-5.5 | 26/36 | 26/32      | 29/32         | 29/29     | 26/29 | 6663            |

  Mode and retrieval 36/36 on every model. Opus 5.5 judging Sonnet's 29 compiled prompts (re-judged with the judge fixed to see the repo's file list): faithful 20/29, specific 26/29, outcome 27/29, sized 18/29, checkable 29/29, clean 27/29. The first Sonnet run, before this round's fixes, scored faithful 1/25, sized 6/25, clean 22/25; Qwen then passed 20/36 and Haiku 19/36.

## API (for runtime)

```ts
import { compile, retarget, builtinLexicons, loadLexicons, validateLexicon, CompileError } from "@sotto/core";
const lexicons = builtinLexicons();            // bundled JSON, validated once; works inside a compiled binary
const res = await compile(req, { llm, lexicons, signal?, onStage?, now? });   // CompileResult
const other = retarget(res, { ...req, target }, { lexicons });                 // CompiledPrompt, zero model calls
```

- `retarget` takes the original request with the new target. Keep the request next to the result per requestId, and keep the result object whole: terms carry an extra `use` sentence (see Asks) that retarget re-renders.
- `onStage` reports "lexicon" | "intent" | "question" | "render" | "fidelity" for `compile.progress`.
- Errors: `CompileError { code: "empty_utterance" | "model_failed" | "intent_invalid" | "cancelled", message, hint }`; `model_failed` carries the provider error as `cause`.
- Mode inference when `req.mode` is unset: `verbatim` when target.agent is "other" and there is no repo, session or agent app; `followup` when the session's last turn is the agent's and the utterance reacts to it (reaction openers incl. pronouns, "looks like", shared words); else `compile`.
- Profile ids: `claude-code/xml@1`, `codex/md@1`, `cursor/md@1`, `gemini-cli/md@1`, `other/md@1`, `<agent>/verbatim@1`.

## Decisions

- **Briefs read like the research's best starters.** Short and minimal briefs are a paragraph of first-person prose (outcome, the term applied, the limits), then "In my words", then the check. Target-native structure only at 3+ sections or with pasted context; a minimal-scope fix never gets headings. Follow-ups: symptom → change → keep → show me.
- **Terms are applied, not pasted.** The model writes one sentence per term (`use`) with the user's details; core leads it with the term name if missing, drops a head that only restates the request, and traces it (≥ 60% of its claim words must come from the utterance, repo or the entry). Otherwise the term and what it `settles` render. At most two terms, one for a fix (prompt-patterns.md P3: median one).
- **Tidy before render** (deterministic): constraints that restate the stack or the outcome go; specifics must trace to what the user said, vague one-word adjectives go, a limit the constraints already state goes, a phrase another field says near-verbatim (≥ 90%) goes; avoid/keep deduped against constraints and term lines.
- **Context sent to the model**: repo name + stack, tree paths (no counts, no contents), uncommitted file names, previous request + agent's last turn (follow-ups), selection, candidate terms. Folders the user names are matched to real tree paths deterministically.
- **Retrieval** adds a rarity-weighted bag-of-words fallback, and reads the previous request so a follow-up inherits its field.
- Verbatim mode: guarded polish; accepts "scratch that" edits and digits for spoken numbers.
- Lexicons ship inside core via static JSON imports; `loadLexicons(dir)` stays for user lexicons.

## Asks

- **contracts (orchestrator)**: two optional fields core already returns as extras:

  ```diff
   export interface Intent {
     outcome: string;
  +  /** For follow-ups: what is wrong now, in the user's words. */
  +  symptom?: string;
   export interface TermUse {
     settles: string;
  +  /** The term applied to this request, in one sentence. Re-rendered by retarget. */
  +  use?: string;
  ```

  Until then: `CoreIntent = Intent & { symptom?: string }`, `CoreTermUse = TermUse & { use?: string }`. If runtime strips unknown keys before calling `retarget`, retargeted prompts fall back to the generic term line.
- **runtime**: emit `RepoContext.stack` ids in lowercase common names (`three.js`, `react-native`, `next`, `postgres`, …) and tree entries as paths ending in `/` for folders (counts after a space are fine).

## Risks

- The judge and the deterministic checks disagree at the edges: "dupes" flags paraphrase overlap a reader might accept, and "words kept" fails when a model paraphrases a minor phrase. Both are deliberately strict.
- Small models rarely ask clarifying questions unprompted; the gate depends on the model choosing to ask (on the final runs Haiku asked 4/4, Qwen 3/4 and asked once where it should not have).
- Lexicon `use` sentences are model-written; tracing catches invented ideas but not a wrong-but-grounded emphasis.
- The judge's remaining "faithful" and "sized" failures are mostly the term itself (it reads "global illumination", "Gerstner waves" or "clamp()" as a decision the speaker didn't make). That's the tension at the heart of Sotto: the term is the vocabulary the user lacked. Prompting already asks for the term as a decision to make; a stricter option is rendering terms under the suggestions label for minimal-scope fixes.
