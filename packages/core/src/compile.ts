import type {
  AgentPrefs,
  ClarifyingQuestion,
  CompiledPrompt,
  CompileMode,
  CompileRequest,
  CompileResult,
  ContextPack,
  Intent,
  LLM,
  TermUse,
  UserTerm,
} from "@sotto/contracts";
import { CompileError } from "./errors.ts";
import { checkFidelity, contextText, hardSpecifics, traced } from "./fidelity.ts";
import { extractIntent, type RawIntent } from "./intent.ts";
import { indexEntries, type Lexicon, type LexiconEntry } from "./lexicon.ts";
import { inferMode } from "./mode.ts";
import { heardTerms, protectSpellings } from "./names.ts";
import { resolveProfile } from "./profiles.ts";
import { type Brief, render, SUGGESTIONS_LABEL } from "./render.ts";
import { type Candidate, retrieve } from "./retrieve.ts";
import { contentStems, coverage, fold, hash, isStopword, numbersIn, stem, tokens } from "./text.ts";
import { cleanDictation, polishDictation } from "./verbatim.ts";

export interface CompileOptions {
  llm: LLM;
  lexicons: readonly Lexicon[];
  /** Clock for timings, in ms. Default performance.now. */
  now?: () => number;
  signal?: AbortSignal;
  /** The target agent's prompt preferences. Absent: Sotto's defaults. */
  prefs?: AgentPrefs;
  /** The user's own words: given to the model when heard, spelled their way everywhere, never jargon. */
  userTerms?: readonly UserTerm[];
  /** Called as each stage starts, for progress UI. `detail` is a short human line where a stage has one. */
  onStage?: (stage: "lexicon" | "intent" | "question" | "render" | "fidelity", detail?: string) => void;
}

/** The intent as core produces it: the contract's Intent plus the follow-up symptom. */
export type CoreIntent = Intent & { symptom?: string };

/** A term as core produces it: plus `use`, the model's sentence applying the term to this request. */
export type CoreTermUse = TermUse & { use?: string };

/** Stable across calls for the same utterance, so an answer on the next call finds its question. */
export function questionId(utterance: string): string {
  return `q-${hash(fold(utterance))}`;
}

/**
 * Keep only what the model was allowed to choose, and only the user's exact words as `replaces`.
 * Research: a median of one technical term per brief (prompt-patterns.md P3), so two at most, one for a fix.
 */
function groundTerms(
  raw: RawIntent,
  candidates: readonly Candidate[],
  req: CompileRequest,
  max: number,
): CoreTermUse[] {
  const allowed = new Map(candidates.map((c) => [c.entry.id, c.entry]));
  const said = fold(req.utterance);
  const source = new Set(contentStems(`${req.utterance}\n${contextText(req.context)}`));
  const out: CoreTermUse[] = [];
  for (const t of raw.terms) {
    if (out.length === max) break;
    const entry = allowed.get(t.id);
    if (!entry || out.some((u) => u.entryId === entry.id)) continue;
    const use: CoreTermUse = { term: entry.term, entryId: entry.id, settles: entry.settles };
    const replaces = t.replaces.trim();
    if (replaces && said.includes(fold(replaces))) use.replaces = replaces;
    if (req.learn) use.gloss = entry.definition;
    const written = t.use.trim().replace(/\s+/g, " ");
    // Traced on the model's own words, before the term's name is added.
    if (usableTermLine(written, entry, source)) {
      use.use = shapeTermLine(written, entry.term, `${raw.outcome}\n${raw.symptom}`);
    }
    out.push(use);
  }
  return out;
}

/** "beat (onset) detection" is named by "beat detection" or "onset detection". */
function termForms(term: string): string[] {
  const m = term.match(/^(.*?)\s*\((.+)\)\s*(.*)$/);
  if (!m) return [fold(term)];
  const [, before = "", inner = "", after = ""] = m;
  return [`${before} ${after}`, inner, `${inner} ${after}`, before]
    .map((f) => fold(f))
    .filter((f) => f.length > 2);
}

const names = (text: string, term: string) =>
  termForms(term).some((f) => fold(text).replace(/-/g, " ").includes(f.replace(/-/g, " ")));

function capitalise(s: string): string {
  return s.charAt(0).toUpperCase() + s.slice(1);
}

/**
 * Shape the model's term sentence. A head before a colon that only restates the outcome or symptom
 * ("The tab bar hides behind the home bar: apply insets…") is dropped. A sentence that applies the term
 * without naming it is led by the term, because the name is the point.
 */
function shapeTermLine(written: string, term: string, stated: string): string {
  let line = written;
  const colon = line.indexOf(": ");
  if (colon > 0 && colon < line.length * 0.7) {
    const head = line.slice(0, colon);
    if (!names(head, term) && coverage(head, new Set(contentStems(stated))) >= 0.6)
      line = line.slice(colon + 2);
  }
  if (names(line, term)) return capitalise(line);
  const first = line.split(" ")[0] ?? "";
  const lowered =
    first !== "I" && /^[A-Z][a-z']*$/.test(first) ? line.charAt(0).toLowerCase() + line.slice(1) : line;
  return `${capitalise(term)}: ${lowered}`;
}

/**
 * The model's sentence is used only if it stays one short sentence and every idea
 * in it traces to what the user said, the repo, or the lexicon entry. Otherwise the term's own words are used.
 */
function usableTermLine(line: string, entry: LexiconEntry, source: ReadonlySet<string>): boolean {
  if (!line || line.length > 280 || /\n/.test(line)) return false;
  const grounded = new Set([
    ...source,
    ...contentStems(
      `${entry.term} ${entry.aliases.join(" ")} ${entry.definition} ${entry.settles} ${entry.implies}`,
    ),
  ]);
  return traced(line, grounded) >= 0.6;
}

/** Words a model pads a stack restatement with ("Use Next.js and Stripe as currently configured"). */
const RESTATING = new Set(
  "use using uses stack current currently configured existing already set built build with for app project framework library libraries rendering render 3d 2d frontend backend database styling must keep stay".split(
    " ",
  ),
);

/**
 * True when a constraint only repeats the repo's stack, which the agent can already see.
 * Small models do this constantly; it adds words and claims nothing the user said.
 */
export function restatesStack(line: string, stack: readonly string[], utterance: string): boolean {
  let rest = ` ${fold(line)} `;
  let mentioned = false;
  // Longest first, so "react-native" is removed before "react" can split it.
  for (const name of [...stack].sort((a, b) => b.length - a.length)) {
    const parts = fold(name)
      .split(/[^a-z0-9]+/)
      .filter(Boolean);
    if (parts.length === 0) continue;
    const source = `\\b${parts.join("[\\s.\\-]*")}(?:[\\s.]*js)?\\b`;
    const re = new RegExp(source);
    if (re.test(rest)) {
      if (re.test(` ${fold(utterance)} `)) return false; // the speaker named it: their constraint
      mentioned = true;
      rest = rest.replace(new RegExp(source, "g"), " ");
    }
  }
  return mentioned && tokens(rest).every((w) => isStopword(w) || RESTATING.has(w));
}

/** What the user said, including any answer to Sotto's question. */
function spoken(req: CompileRequest): string {
  const answers = Object.values(req.answers ?? {}).join("\n");
  return answers ? `${req.utterance}\n${answers}` : req.utterance;
}

/** Opens like the tail of a sentence, not a phrase worth quoting ("so we can…", "which ones…"). */
const FRAGMENT_OPENER = /^(so|which|because|and|but|or|like|then|plus|since)\b/i;
/** Reads as a limit, which belongs in constraints, not in the user's quoted words. */
const LIMIT_WORDS =
  /\b(can'?t|cannot|mustn'?t|shouldn'?t|don'?t|doesn'?t|without|never|no more than|at most)\b/i;

function stemSet(lines: readonly string[]): Set<string> {
  return new Set(lines.flatMap((l) => contentStems(l)));
}

/** Drop lines another line already says (normalised wording, earlier lines, wins). */
function dedupe(lines: readonly string[], against: readonly string[] = []): string[] {
  const out: string[] = [];
  for (const line of lines) {
    const others = [...against, ...out];
    if (others.some((o) => coverage(line, new Set(contentStems(o))) >= 0.8)) continue;
    out.push(line);
  }
  return out;
}

/**
 * Specifics are the user's vivid phrases, said once. Vague adjectives go; limits move to constraints
 * unless a normalised constraint already exists; fragments go when another field already carries them;
 * anything the outcome or another field already says goes.
 */
function tidySpecifics(
  raw: RawIntent,
  followup: boolean,
  constraints: string[],
  terms: string[],
  utterance: string,
): string[] {
  const said = new Set(contentStems(utterance));
  const elsewhere = [raw.outcome, ...constraints, ...raw.doneWhen, ...raw.avoid, ...terms];
  if (followup) elsewhere.push(raw.symptom, ...raw.keep);
  const covered = stemSet(elsewhere);
  const out: string[] = [];
  for (const spec of raw.specifics) {
    // Specifics are quoted as the user's words: words they didn't say can't be quoted as theirs.
    if (coverage(spec, said) < 0.75) continue;
    const hard = hardSpecifics(spec).length > 0 || numbersIn(spec).length > 0;
    if (!hard && contentStems(spec).length < 2) continue; // "realistic"
    const share = coverage(spec, covered);
    // A limit the constraints already state, in the user's raw words: the normalised one wins.
    if (LIMIT_WORDS.test(spec) && coverage(spec, stemSet(constraints)) > 0) continue;
    if (share >= 0.9) continue;
    if (FRAGMENT_OPENER.test(spec.trim()) && !hard && share >= 0.5) continue;
    out.push(spec);
  }
  return dedupe(out);
}

function toIntent(
  raw: RawIntent,
  mode: "compile" | "followup",
  req: CompileRequest,
  terms: readonly CoreTermUse[],
): CoreIntent {
  const followup = mode === "followup";
  const stack = req.context.repo?.stack ?? [];
  const lines = termLines(terms);
  const stated = [raw.outcome, raw.symptom, ...raw.doneWhen, ...lines];
  const constraints = dedupe(
    raw.constraints.filter(
      (c) =>
        !restatesStack(c, stack, req.utterance) &&
        // Said already by the outcome (small models echo the ramble into both).
        coverage(c, new Set(contentStems(raw.outcome))) < 0.8 &&
        // "Target iPhone.": a two-word label the outcome already carries.
        !(c.trim().split(/\s+/).length <= 2 && coverage(c, stemSet(stated)) >= 0.8),
    ),
    lines,
  );
  const intent: CoreIntent = {
    outcome: raw.outcome,
    specifics: tidySpecifics(raw, followup, constraints, lines, spoken(req)),
    constraints,
    avoid: dedupe(raw.avoid, [...lines, ...constraints]),
    doneWhen: dedupe(raw.doneWhen),
    keep: followup ? dedupe(raw.keep, constraints) : [],
    suggestions: dedupe(raw.suggestions).slice(0, 3),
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

/** Folders too generic to point at from a word ("the source"). */
const GENERIC_DIRS = new Set([
  "src",
  "lib",
  "packages",
  "apps",
  "dist",
  "build",
  "node_modules",
  "public",
  "vendor",
]);

/**
 * Repo paths the user referred to: files named by basename, and folders whose name they said
 * ("the lexicons" → lexicons/). Matched against the tree and uncommitted files only, never guessed.
 */
function referencedFiles(utterance: string, context: ContextPack): string[] {
  const repo = context.repo;
  if (!repo) return [];
  const paths = [...repo.dirty, ...repo.tree.map((t) => t.split(" ")[0] ?? "")].filter(Boolean);
  const out: string[] = [];
  for (const name of hardSpecifics(utterance)) {
    if (!/\.\w+$/.test(name)) continue;
    const hit = paths.find((p) => p === name || p.endsWith(`/${name}`));
    if (hit && !out.includes(hit)) out.push(hit);
  }
  const said = new Set(contentStems(utterance));
  for (const p of paths) {
    if (!p.endsWith("/")) continue;
    const last = p.slice(0, -1).split("/").pop() ?? "";
    if (last.length < 4 || GENERIC_DIRS.has(last.toLowerCase())) continue;
    if (said.has(stem(fold(last))) && !out.includes(p)) out.push(p);
    if (out.length >= 4) break;
  }
  return out;
}

/** "Global illumination" + its `settles` when the model gave no usable sentence. */
function termFallback(t: TermUse): string {
  const settles = t.settles.trim().replace(/\.$/, "");
  const lowered = /^[A-Z][a-z]/.test(settles) ? settles.charAt(0).toLowerCase() + settles.slice(1) : settles;
  return `${t.term.charAt(0).toUpperCase()}${t.term.slice(1)}: ${lowered}.`;
}

export function termLines(terms: readonly CoreTermUse[]): string[] {
  return terms.map((t) => t.use ?? termFallback(t));
}

export function buildBrief(
  intent: CoreIntent,
  terms: readonly CoreTermUse[],
  mode: "compile" | "followup",
  utterance: string,
  context: ContextPack,
): Brief {
  const written = fold([intent.outcome, ...intent.constraints, ...intent.doneWhen].join(" "));
  const brief: Brief = {
    mode,
    intent,
    symptom: intent.symptom ?? "",
    terms: termLines(terms),
    references: referencedIssues(utterance, context),
    // A path the outcome already names isn't repeated on a Files line.
    files: referencedFiles(utterance, context).filter((f) => !written.includes(fold(f).replace(/\/$/, ""))),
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

/** The user's spelling of their own words, in every field the model wrote. */
function spellIntent(intent: CoreIntent, userTerms: readonly UserTerm[]): CoreIntent {
  if (userTerms.length === 0) return intent;
  const fix = (s: string) => protectSpellings(s, userTerms);
  const out: CoreIntent = {
    ...intent,
    outcome: fix(intent.outcome),
    specifics: intent.specifics.map(fix),
    constraints: intent.constraints.map(fix),
    avoid: intent.avoid.map(fix),
    doneWhen: intent.doneWhen.map(fix),
    keep: intent.keep.map(fix),
    suggestions: intent.suggestions.map(fix),
  };
  if (intent.symptom) out.symptom = fix(intent.symptom);
  return out;
}

function spellTerms(terms: CoreTermUse[], userTerms: readonly UserTerm[]): CoreTermUse[] {
  if (userTerms.length === 0) return terms;
  return terms.map((t) => (t.use ? { ...t, use: protectSpellings(t.use, userTerms) } : t));
}

/**
 * What the preferences leave in the rendered prompt. The intent itself keeps everything, so a retarget to
 * an agent with other preferences can show it. Names, numbers and file names survive keepVerbatim: false.
 */
function shown(intent: CoreIntent, prefs: AgentPrefs): CoreIntent {
  let out = intent;
  if (prefs.doneWhen === false) out = { ...out, doneWhen: [] };
  if (prefs.keepVerbatim === false) {
    out = {
      ...out,
      specifics: out.specifics.filter((s) => hardSpecifics(s).length + numbersIn(s).length > 0),
    };
  }
  return out;
}

function finish(
  req: CompileRequest,
  mode: "compile" | "followup",
  intent: CoreIntent,
  terms: CoreTermUse[],
  entries: ReadonlyMap<string, LexiconEntry>,
  onStage: CompileOptions["onStage"],
  prefs: AgentPrefs,
  userTerms: readonly UserTerm[],
): Pick<CompiledPrompt, "prompt" | "fidelity" | "profile"> {
  const profile = resolveProfile(prefs.model ? { ...req.target, model: prefs.model } : req.target);
  onStage?.("render");
  const visible = shown(intent, prefs);
  const brief = buildBrief(visible, terms, mode, req.utterance, req.context);
  const prompt = render(brief, profile);
  onStage?.("fidelity");
  const fidelity = checkFidelity({
    utterance: userTerms.length > 0 ? protectSpellings(spoken(req), userTerms) : spoken(req),
    termLines: brief.terms,
    context: req.context,
    intent: visible,
    ...(visible.symptom ? { symptom: visible.symptom } : {}),
    terms,
    prompt,
    entries,
    suggestionsLabel: SUGGESTIONS_LABEL,
    ...(userTerms.length > 0 ? { userTerms: userTerms.map((t) => t.term) } : {}),
  });
  return { prompt, fidelity, profile: profile.id };
}

async function compileVerbatim(
  req: CompileRequest,
  options: CompileOptions,
  start: number,
): Promise<CompiledPrompt> {
  const now = options.now ?? (() => performance.now());
  const raw = await polishDictation(options.llm, req.utterance, options.signal);
  const polished = { ...raw, text: protectSpellings(raw.text, options.userTerms ?? []) };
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
  const candidates = retrieve(req.utterance, req.context, options.lexicons);
  options.onStage?.("lexicon", termCount(candidates.length));
  const id = questionId(req.utterance);
  const answer = req.answers?.[id]?.trim();

  const prefs = options.prefs ?? {};
  const userTerms = options.userTerms ?? [];
  const names = heardTerms(spoken(req), userTerms);

  options.onStage?.("intent");
  const { intent: raw, llmMs } = await extractIntent(
    options.llm,
    {
      utterance: req.utterance,
      mode,
      context: req.context,
      candidates,
      ...(answer ? { answered: { answer } } : {}),
      ...(names.length > 0 ? { names } : {}),
      ...(prefs.keepVerbatim === false ? { keepVerbatim: false } : {}),
      ...(prefs.askQuestion === false ? { askQuestion: false } : {}),
    },
    options.signal,
  );

  const question = gate(raw, id, Boolean(answer) || prefs.askQuestion === false);
  if (question) {
    options.onStage?.("question");
    return { ...question, timings: { totalMs: Math.round(now() - start), llmMs: Math.round(llmMs) } };
  }

  const maxTerms = raw.scope === "minimal" || mode === "followup" ? 1 : 2;
  const terms = spellTerms(groundTerms(raw, candidates, req, maxTerms), userTerms);
  const intent = spellIntent(toIntent(raw, mode, req, terms), userTerms);
  const done = finish(req, mode, intent, terms, entries, options.onStage, prefs, userTerms);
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
  /** The new target agent's preferences. */
  prefs?: AgentPrefs;
  userTerms?: readonly UserTerm[];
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
  const terms: CoreTermUse[] = previous.terms.map((t) => {
    const { gloss: _gloss, ...rest } = t;
    const definition = entries.get(t.entryId)?.definition;
    return learn && definition ? { ...rest, gloss: definition } : rest;
  });
  const userTerms = options.userTerms ?? [];
  const intent = spellIntent(previous.intent, userTerms);
  const spelled = spellTerms(terms, userTerms);
  const done = finish(request, mode, intent, spelled, entries, undefined, options.prefs ?? {}, userTerms);
  return { kind: "prompt", ...done, intent, terms: spelled, timings: { totalMs: Math.round(now() - start) } };
}

function termCount(n: number): string {
  return n === 1 ? "1 term found" : `${n} terms found`;
}
