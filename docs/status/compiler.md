# compiler status

## Now

- Writing the remaining lexicons (web, audio, 3d, motion, dataviz, backend, mobile) with confirmed sources.
- Then: eval fixtures (≥ 30), deterministic eval suite, live runner.

## Done

- `@sotto/core` v0 API (stable; see "API" below). Pipeline: retrieve → intent (one structured LLM call, validated, one repair) → gate → deterministic render per target → fidelity.
  Verified: `bun run check` green at the root (70 tests: every stage unit-tested with a fake LLM; perf test asserts retrieve + render + fidelity < 20 ms).
- `lexicons/graphics.json` (38 entries) + `lexicons/lexicon.schema.json`; all 64 sources confirmed by `bun run lexicons:verify` (HTTP 200 and the page mentions the term).

## API (for runtime)

```ts
import { compile, retarget, builtinLexicons, loadLexicons, validateLexicon, CompileError } from "@sotto/core";
const lexicons = builtinLexicons();            // bundled JSON, validated once; works inside a compiled binary
const res = await compile(req, { llm, lexicons, signal?, onStage?, now? });   // CompileResult
const other = retarget(res, { ...req, target }, { lexicons });                 // CompiledPrompt, zero model calls
```

- `retarget` takes the original request with the new target (it reuses utterance + context for fidelity and mode). Keep the request next to the result per requestId.
- `onStage` reports "lexicon" | "intent" | "question" | "render" | "fidelity" for `compile.progress`.
- Errors: `CompileError { code: "empty_utterance" | "model_failed" | "intent_invalid" | "cancelled", message, hint }` — show message + hint.
- Mode inference when `req.mode` is unset: `verbatim` when target.agent is "other" and there is no repo, session or agent app; `followup` when the session's last turn is the agent's and the utterance reacts to it; else `compile`.
- Profile ids: `claude-code/xml@1`, `codex/md@1`, `cursor/md@1`, `gemini-cli/md@1`, `other/md@1`, `<agent>/verbatim@1`.
- The intent object carries an extra `symptom` field on follow-ups (see Asks).

## Decisions

- **Short briefs are compact prose for every target**; target-native structure (XML for Claude, Goal/Context/Constraints/Done when for Codex, constraints-first for Gemini) kicks in at 3+ sections or with pasted context. From research/model-profiles.md §5 ("Prose for short briefs; target-native structure once a brief has 3+ sections or pasted context").
- **Follow-ups always render as prose**: symptom → change → keep → show me (prompt-patterns.md §3; median follow-up is 35–40 words).
- **Term lines use the lexicon's `implies`**, not model text, so every word a term brings is grounded. `TermUse.settles` is the lexicon's `settles`.
- **Suggestions are rendered under "Ideas I haven't decided on (ask before building them)"** — the prompt speaks as the user, and "ask before" is the phrasing Fable 5.2's doc recommends over prohibitions.
- **Context sent to the model is minimal**: repo name + stack, uncommitted file names, the agent's last turn and the user's previous request (follow-ups only), selection, candidate terms. No README, no CLAUDE.md, no tree: the agent already has them, and it keeps remote calls small (privacy by default).
- **Verbatim mode** = one plain model call with the old app's polish rules, guarded: if the edit drops > 30% or adds > 20% of content words, fall back to a deterministic clean-up and say so in fidelity.
- **Lexicons ship inside core** via static JSON imports (`builtinLexicons()`), so `bun build --compile` carries them; `loadLexicons(dir)` stays for dev/user lexicons.
- Stack hints match loosely (`three.js` = `threejs` = `three`; `@react-three/fiber` = `react-three-fiber`).

## Asks

- **contracts (orchestrator)**: add the follow-up symptom to `Intent` so it survives typed storage:

  ```diff
   export interface Intent {
     /** One sentence: the artifact or change, and where it runs. */
     outcome: string;
  +  /** For follow-ups: what is wrong now, in the user's words ("the light is still flat"). */
  +  symptom?: string;
  ```

  Until then core returns it as an extra property (`CoreIntent = Intent & { symptom?: string }`).
- **runtime**: please emit `RepoContext.stack` ids in lowercase common names (`three.js`, `react-three-fiber`, `vite`, `react`, `next`, `phaser`, `pixi.js`, `godot`, `unity`, `swiftui`, `react-native`, `expo`, `flutter`, `tone.js`, `d3`, `hono`, `postgres`, …). Matching is punctuation-insensitive.

## Risks

- No model access yet (no `OPENROUTER_API_KEY`, no proxy credential for openrouter.ai: a dummy bearer returns 401). Live evals blocked until one exists; deterministic evals use fakes.
