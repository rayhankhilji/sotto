import type { AgentKind, ContextPack } from "./context.ts";

/** Who will receive the compiled prompt. Drives the render profile (format, scope clauses, length). */
export interface Target {
  agent: AgentKind;
  /** Model id as the user's agent names it, e.g. "claude-opus-5-5", "gpt-6.3-astra". Optional: the harness's default applies. */
  model?: string;
  /**
   * Catalog harness id (catalog/targets.json), e.g. "grok-build-cli", "deepseek-web", "t3-code". Wins over `agent`
   * when the engine knows it; `agent` stays one of the five original ids so older clients keep decoding targets.
   */
  harness?: string;
  /** Catalog work type (catalog/work-types.json), e.g. "cad", to use instead of the one inferred from the request. */
  workType?: string;
}

/**
 * How the user wants prompts for one agent (the app's Agents page). Every field is optional and the defaults
 * reproduce Sotto's standard output exactly.
 */
export interface AgentPrefs {
  /** Ask one clarifying question when two readings would build different things. Default true. */
  askQuestion?: boolean;
  /** Add the "Done when" checks. Default true. */
  doneWhen?: boolean;
  /**
   * Keep the user's own phrasing where possible (quoted phrases, their words in the outcome). Default true.
   * Off: the brief is written in clean words of Sotto's own; names, numbers and file names are still kept.
   */
  keepVerbatim?: boolean;
  /** The model this agent runs, e.g. "claude-opus-5-5"; the render is tuned for it. Overrides Target.model. */
  model?: string;
}

/**
 * "upgrade" (the default): the prompt says the speaker's lay wording in the field's precise terms ("make it not jump
 * around when it loads" → "eliminate layout shift (CLS) on load") and records each replacement in
 * `CompiledPrompt.upgrades`. "keep": keep the speaker's wording where possible.
 */
export type Vocabulary = "upgrade" | "keep";

/** A word of the user's own (a name, a project word). Its spelling is never changed; it is not jargon. */
export interface UserTerm {
  term: string;
  /** One plain line, optional. Given to the model so it reads the word right. */
  definition?: string;
}

export type CompileMode =
  /** A fresh build or change request. */
  | "compile"
  /** Reacting to what the agent just did ("no, the light is still flat"). */
  | "followup"
  /** Clean the words only; no restructuring. Escape hatch. */
  | "verbatim";

export interface CompileRequest {
  /** Raw speech-to-text, exactly as transcribed. */
  utterance: string;
  target: Target;
  context: ContextPack;
  /** Default: inferred ("followup" when the session shows a recent agent turn the utterance reacts to). */
  mode?: CompileMode;
  /** Include glosses for added terms (opt-in learn mode). */
  learn?: boolean;
  /** Answer to a clarifying question from a previous result, keyed by question id. */
  answers?: Record<string, string>;
}

export type CompileResult = CompiledPrompt | ClarifyingQuestion;

export interface CompiledPrompt {
  kind: "prompt";
  /** The final text to hand to the agent, already formatted for the target. */
  prompt: string;
  /** The structured intent the prompt was rendered from (useful for UI and for re-rendering to another target). */
  intent: Intent;
  /** Terms added from a lexicon, each tied to the decision it settles. */
  terms: TermUse[];
  fidelity: FidelityReport;
  /** Render profile id used: harness and layout, e.g. "claude-code/xml@1" or "grok-build-cli/md@1". */
  profile: string;
  timings: Timings;
  /** The catalog work type the prompt was written for, when one was recognised. */
  workType?: string;
  /**
   * Each place the prompt says the speaker's lay wording in the field's precise term ("you said X → Y"), so the user
   * can learn the term. Absent when the vocabulary setting is "keep" or nothing was replaced.
   */
  upgrades?: VocabularyUpgrade[];
  /**
   * How much prompt the request got, as the model judged it: "quick" (a follow-up or fix, a few lines), "task" (an
   * ordinary change, compact) or "kickoff" (a new project or multi-part ask, the full brief). Absent for verbatim
   * prompts and prompts rendered from a structured brief.
   */
  depth?: "quick" | "task" | "kickoff";
}

/**
 * The type-ahead prompt coach (`prompt.suggest`): an expert rewrite of a draft the user is typing into an agent's
 * input box, for the app to offer as a one-key swap.
 */
export interface PromptSuggestion {
  kind: "suggestion";
  /** false: nothing worth offering; `prompt` is "" and `upgrades` is [], and the app shows nothing. */
  worth: boolean;
  /** The optimised prompt, ready to swap into the field. */
  prompt: string;
  upgrades: VocabularyUpgrade[];
  /** What changes, at most 70 characters, e.g. "Names it: asymmetric gravity, coyote time, jump buffer". */
  gist: string;
  timings: Timings;
}

/** One lay phrase from the utterance and the precise term the prompt uses instead. */
export interface VocabularyUpgrade {
  /** The speaker's words, exactly as they appear in the utterance. */
  said: string;
  /** The term the prompt uses instead, as written in the prompt. */
  term: string;
  /** One plain line on what the term means. */
  why: string;
  /** The lexicon entry the term comes from, when it is in one. */
  entryId?: string;
}

export interface ClarifyingQuestion {
  kind: "question";
  id: string;
  /** One short question, in plain words. */
  question: string;
  /** Two or three concrete readings; each would produce a different build. */
  options: string[];
  /** Why it matters, one line. */
  why: string;
  timings: Timings;
}

/** The structured meaning of what the user said. Words the user used for sensory or concrete detail are kept verbatim. */
export interface Intent {
  /** One sentence: the artifact or change, and where it runs. */
  outcome: string;
  /** The user's own concrete phrases worth preserving verbatim ("light up a wall the sun never touches"). */
  specifics: string[];
  constraints: string[];
  /** Named things to avoid ("not a scientific dashboard"). */
  avoid: string[];
  /** How to tell it's done, in terms of this product's real flows. */
  doneWhen: string[];
  /** For follow-ups: what is wrong now, in the user's terms. */
  symptom?: string;
  /** For follow-ups: what to keep unchanged. */
  keep: string[];
  /** Additions Sotto proposes that the user did not say. Rendered clearly labelled, never merged silently. */
  suggestions: string[];
  /**
   * Suggestions a specialist in the request's kind of work would make (separate rise and fall gravity for a floaty
   * jump; units and tolerances for a part). Rendered under their own label, never as the user's requirements.
   * Absent when there are none.
   */
  specialist?: string[];
  scope: "minimal" | "normal" | "ambitious";
}

export interface TermUse {
  term: string;
  /** Lexicon entry id, e.g. "graphics/global-illumination". Terms not in a lexicon are not allowed. */
  entryId: string;
  /** The user's words it stands in for, if any. */
  replaces?: string;
  /** The architectural decision this term settles. */
  settles: string;
  /** The sentence that applies the term to this request, built from the user's own details. */
  use?: string;
  /** Only present when learn mode is on. */
  gloss?: string;
}

export interface FidelityReport {
  /** Every specific from the utterance appears in the prompt. */
  specificsPreserved: boolean;
  /** Ideas in the prompt not traceable to the utterance or context, excluding labelled suggestions. Should be empty. */
  untracedClaims: string[];
  /** Terms used that are not in any lexicon. Must be empty. */
  ungroundedTerms: string[];
}

export interface Timings {
  totalMs: number;
  llmMs?: number;
  /** Where a compile's time went (the Rust engine; absent on retarget). Each stage lasts until the next starts. */
  stages?: {
    /** Choosing the model, focusing the context pack, reading the user's terms. */
    prepareMs: number;
    lexiconMs: number;
    /** The model call: retries, a repair turn and a fallback provider included. */
    intentMs: number;
    renderMs: number;
    fidelityMs: number;
    /** One per HTTP exchange. connectMs is 0 when a kept-alive (warmed) connection served it. */
    calls: { connectMs: number; ttfbMs: number; ms: number; status: number }[];
  };
}
