import type {
  ClarifyingQuestion,
  CompiledPrompt,
  CompileMode,
  CompileRequest,
  CompileResult,
  ContextPack,
  Intent,
  LLM,
  TermUse,
} from "@sotto/contracts";
import { CompileError } from "./errors.ts";
import { checkFidelity, hardSpecifics } from "./fidelity.ts";
import { extractIntent, type RawIntent } from "./intent.ts";
import { indexEntries, type Lexicon, type LexiconEntry } from "./lexicon.ts";
import { inferMode } from "./mode.ts";
import { resolveProfile } from "./profiles.ts";
import { type Brief, render, SUGGESTIONS_LABEL } from "./render.ts";
import { type Candidate, retrieve } from "./retrieve.ts";
import { contentStems, fold, hash } from "./text.ts";
import { cleanDictation, polishDictation } from "./verbatim.ts";

export interface CompileOptions {
  llm: LLM;
  lexicons: readonly Lexicon[];
  /** Clock for timings, in ms. Default performance.now. */
  now?: () => number;
  signal?: AbortSignal;
  /** Called as each stage starts, for progress UI. */
  onStage?: (stage: "lexicon" | "intent" | "question" | "render" | "fidelity") => void;
}

/** The intent as core produces it: the contract's Intent plus the follow-up symptom. */
export type CoreIntent = Intent & { symptom?: string };

const MAX_TERMS = 3;

/** Stable across calls for the same utterance, so an answer on the next call finds its question. */
export function questionId(utterance: string): string {
  return `q-${hash(fold(utterance))}`;
}

/** Keep only what the model was allowed to choose, and only the user's exact words as `replaces`. */
function groundTerms(
  raw: RawIntent,
  candidates: readonly Candidate[],
  utterance: string,
  learn: boolean,
): TermUse[] {
  const allowed = new Map(candidates.map((c) => [c.entry.id, c.entry]));
  const said = fold(utterance);
  const out: TermUse[] = [];
  for (const t of raw.terms) {
    const entry = allowed.get(t.id);
    if (!entry || out.some((u) => u.entryId === entry.id)) continue;
    const use: TermUse = { term: entry.term, entryId: entry.id, settles: entry.settles };
    const replaces = t.replaces.trim();
    if (replaces && said.includes(fold(replaces))) use.replaces = replaces;
    if (learn) use.gloss = entry.definition;
    out.push(use);
    if (out.length === MAX_TERMS) break;
  }
  return out;
}

function toIntent(raw: RawIntent, mode: "compile" | "followup"): CoreIntent {
  const followup = mode === "followup";
  const intent: CoreIntent = {
    outcome: raw.outcome,
    specifics: raw.specifics,
    constraints: raw.constraints,
    avoid: raw.avoid,
    doneWhen: raw.doneWhen,
    keep: followup ? raw.keep : [],
    suggestions: raw.suggestions.slice(0, 3),
    scope: raw.scope,
  };
  if (followup && raw.symptom) intent.symptom = raw.symptom;
  return intent;
}

/** Issues the user referred to by number ("issue 12", "#12", "PR 7"). */
function referencedIssues(utterance: string, context: ContextPack): string[] {
  const nums = new Set<number>();
  for (const m of utterance.matchAll(
    /(?:#|\b(?:issue|pr|pull request|ticket)\s*(?:number\s*)?#?)(\d+)\b/gi,
  )) {
    nums.add(Number(m[1]));
  }
  return (context.issues ?? [])
    .filter((i) => nums.has(i.number))
    .map((i) => `${i.kind === "pr" ? "PR" : "Issue"} #${i.number}: ${i.title}${i.url ? ` (${i.url})` : ""}`);
}

/** Repo files the user named, matched against the tree and uncommitted files by basename. */
function referencedFiles(utterance: string, context: ContextPack): string[] {
  const repo = context.repo;
  if (!repo) return [];
  const known = [...repo.dirty, ...repo.tree.map((t) => t.split(" ")[0] ?? "")].filter((p) =>
    /\.\w+$/.test(p),
  );
  const out: string[] = [];
  for (const name of hardSpecifics(utterance)) {
    if (!/\.\w+$/.test(name)) continue;
    const hit = known.find((p) => p === name || p.endsWith(`/${name}`));
    if (hit && !out.includes(hit)) out.push(hit);
  }
  return out;
}

export function buildBrief(
  intent: CoreIntent,
  terms: readonly TermUse[],
  mode: "compile" | "followup",
  utterance: string,
  context: ContextPack,
  entries: ReadonlyMap<string, LexiconEntry>,
): Brief {
  const brief: Brief = {
    mode,
    intent,
    symptom: intent.symptom ?? "",
    terms: terms.map((t) => ({ term: t.term, implies: entries.get(t.entryId)?.implies ?? t.settles })),
    references: referencedIssues(utterance, context),
    files: referencedFiles(utterance, context),
  };
  if (context.selection?.trim()) brief.selection = context.selection;
  return brief;
}

/** A question is worth asking only if it offers at least two genuinely different readings. */
function gate(
  raw: RawIntent,
  id: string,
  answered: boolean,
): Omit<ClarifyingQuestion, "timings"> | undefined {
  if (answered || !raw.question) return undefined;
  const options = raw.options.filter(
    (o, i, all) => all.findIndex((p) => contentStems(p).join(" ") === contentStems(o).join(" ")) === i,
  );
  if (options.length < 2) return undefined;
  return {
    kind: "question",
    id,
    question: raw.question,
    options: options.slice(0, 3),
    why: raw.why || "Each reading leads to a different build.",
  };
}

function finish(
  req: CompileRequest,
  mode: "compile" | "followup",
  intent: CoreIntent,
  terms: TermUse[],
  entries: ReadonlyMap<string, LexiconEntry>,
  onStage: CompileOptions["onStage"],
): Pick<CompiledPrompt, "prompt" | "fidelity" | "profile"> {
  const profile = resolveProfile(req.target);
  onStage?.("render");
  const brief = buildBrief(intent, terms, mode, req.utterance, req.context, entries);
  const prompt = render(brief, profile);
  onStage?.("fidelity");
  const fidelity = checkFidelity({
    utterance: req.utterance,
    context: req.context,
    intent,
    ...(intent.symptom ? { symptom: intent.symptom } : {}),
    terms,
    prompt,
    entries,
    suggestionsLabel: SUGGESTIONS_LABEL,
  });
  return { prompt, fidelity, profile: profile.id };
}

async function compileVerbatim(
  req: CompileRequest,
  options: CompileOptions,
  start: number,
): Promise<CompiledPrompt> {
  const now = options.now ?? (() => performance.now());
  const polished = await polishDictation(options.llm, req.utterance, options.signal);
  const intent: Intent = {
    outcome: polished.text,
    specifics: [],
    constraints: [],
    avoid: [],
    doneWhen: [],
    keep: [],
    suggestions: [],
    scope: "normal",
  };
  const missing = hardSpecifics(req.utterance).filter((h) => !fold(polished.text).includes(fold(h)));
  return {
    kind: "prompt",
    prompt: polished.text,
    intent,
    terms: [],
    fidelity: {
      specificsPreserved: missing.length === 0,
      untracedClaims: polished.fellBack
        ? ["The model changed your words; used a plain clean-up instead."]
        : [],
      ungroundedTerms: [],
    },
    profile: `${req.target.agent}/verbatim@1`,
    timings: { totalMs: Math.round(now() - start), llmMs: Math.round(polished.llmMs) },
  };
}

/**
 * Compile a rambled utterance into the prompt a specialist would write for the target agent.
 * One model call (intent); everything else is deterministic. Returns a question instead when two
 * readings would produce different builds; pass the answer back in `answers[question.id]`.
 */
export async function compile(req: CompileRequest, options: CompileOptions): Promise<CompileResult> {
  const now = options.now ?? (() => performance.now());
  const start = now();
  if (cleanDictation(req.utterance).replace(/[.!?\s]/g, "").length === 0) {
    throw new CompileError(
      "empty_utterance",
      "Nothing to compile: no words were heard.",
      "Hold the key and speak again.",
    );
  }
  const mode: CompileMode = req.mode ?? inferMode(req);
  if (mode === "verbatim") return compileVerbatim(req, options, start);

  const entries = indexEntries(options.lexicons);
  options.onStage?.("lexicon");
  const candidates = retrieve(req.utterance, req.context, options.lexicons);
  const id = questionId(req.utterance);
  const answer = req.answers?.[id]?.trim();

  options.onStage?.("intent");
  const { intent: raw, llmMs } = await extractIntent(
    options.llm,
    {
      utterance: req.utterance,
      mode,
      context: req.context,
      candidates,
      ...(answer ? { answered: { answer } } : {}),
    },
    options.signal,
  );

  const question = gate(raw, id, Boolean(answer));
  if (question) {
    options.onStage?.("question");
    return { ...question, timings: { totalMs: Math.round(now() - start), llmMs: Math.round(llmMs) } };
  }

  const intent = toIntent(raw, mode);
  const terms = groundTerms(raw, candidates, req.utterance, req.learn ?? false);
  const done = finish(req, mode, intent, terms, entries, options.onStage);
  return {
    kind: "prompt",
    ...done,
    intent,
    terms,
    timings: { totalMs: Math.round(now() - start), llmMs: Math.round(llmMs) },
  };
}

export interface RetargetOptions {
  lexicons: readonly Lexicon[];
  now?: () => number;
}

/**
 * Re-render a compiled prompt for another target (or with learn mode toggled): zero model calls.
 * `request` is the original request with the new target; its utterance and context are reused for fidelity.
 */
export function retarget(
  previous: CompiledPrompt,
  request: CompileRequest,
  options: RetargetOptions,
): CompiledPrompt {
  const now = options.now ?? (() => performance.now());
  const start = now();
  const mode = request.mode ?? inferMode(request);
  if (mode === "verbatim" || previous.profile.endsWith("/verbatim@1")) {
    return {
      ...previous,
      profile: `${request.target.agent}/verbatim@1`,
      timings: { totalMs: Math.round(now() - start) },
    };
  }
  const entries = indexEntries(options.lexicons);
  const learn = request.learn ?? false;
  const terms: TermUse[] = previous.terms.map((t) => {
    const { gloss: _gloss, ...rest } = t;
    const definition = entries.get(t.entryId)?.definition;
    return learn && definition ? { ...rest, gloss: definition } : rest;
  });
  const intent: CoreIntent = previous.intent;
  const done = finish(request, mode, intent, terms, entries, undefined);
  return { kind: "prompt", ...done, intent, terms, timings: { totalMs: Math.round(now() - start) } };
}
