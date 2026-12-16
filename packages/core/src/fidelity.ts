import type { ContextPack, FidelityReport, Intent, TermUse } from "@sotto/contracts";
import type { LexiconEntry } from "./lexicon.ts";
import { containsSequence, contentStems, coverage, fold, numbersIn, spokenNumbers, stems } from "./text.ts";

/**
 * Deterministic checks on a compiled prompt. They can't prove a prompt faithful, but they catch the
 * failures that matter most: the user's own words dropped, numbers or jargon nobody said, constraints
 * from nowhere, suggestions passed off as requirements.
 */

export interface FidelityInput {
  utterance: string;
  context: ContextPack;
  intent: Intent;
  /** Follow-up symptom, if any (model-authored, so it is traced too). */
  symptom?: string;
  terms: readonly TermUse[];
  /** The rendered sentence for each term (model-written when usable), traced like constraints. */
  termLines?: readonly string[];
  prompt: string;
  /** Every lexicon entry known, by id. */
  entries: ReadonlyMap<string, LexiconEntry>;
  /** Label under which suggestions are rendered. */
  suggestionsLabel: string;
  /** The user's own words: grounded like the context, never jargon, and kept when said. */
  userTerms?: readonly string[];
}

/** Acronyms everyone uses; never treated as jargon. */
const EVERYDAY_ACRONYMS = new Set([
  "UI",
  "OS",
  "UX",
  "API",
  "URL",
  "CSS",
  "HTML",
  "JS",
  "TS",
  "JSON",
  "CLI",
  "PR",
  "ID",
  "OK",
  "PDF",
  "CSV",
  "SVG",
  "PNG",
  "JPG",
  "GIF",
  "MP3",
  "MP4",
  "FPS",
  "HUD",
  "NPC",
  "AI",
  "README",
  "TODO",
]);

/** Instruction vocabulary every brief uses; it carries no claim, so it doesn't count when tracing. */
const INSTRUCTION_WORDS = new Set(
  contentStems(
    "build add use keep create implement existing current app application project code codebase repo file files " +
      "page screen feature version change update fix work works working run runs running show sure ensure stay same " +
      "new set setup support decide decision choose pick figure hold steady fit back need want instead rather whether",
  ),
);

/** Share of a line's claim-carrying words found in `source`. */
export function traced(line: string, source: ReadonlySet<string>): number {
  const words = contentStems(line).filter((w) => !INSTRUCTION_WORDS.has(w));
  if (words.length === 0) return 1;
  return words.filter((w) => source.has(w)).length / words.length;
}

/** Text the user or their environment supplied: anything in here counts as traced. */
export function contextText(context: ContextPack): string {
  const parts: string[] = [];
  const repo = context.repo;
  if (repo) {
    parts.push(repo.name, repo.branch ?? "", ...repo.stack, ...repo.tree, ...repo.dirty, repo.readme ?? "");
    parts.push(...repo.recentCommits.map((c) => c.subject));
    parts.push(...Object.values(repo.agentInstructions ?? {}));
  }
  for (const t of context.session?.recentTurns ?? []) parts.push(t.text);
  if (context.selection) parts.push(context.selection);
  for (const i of context.issues ?? []) parts.push(i.title);
  if (context.app?.name) parts.push(context.app.name);
  return parts.join("\n");
}

/** Concrete things in the utterance that must survive: numbers with units, file names, code identifiers, quotes. */
export function hardSpecifics(utterance: string): string[] {
  const out = new Set<string>();
  for (const m of utterance.matchAll(
    /\b\d+(?:\.\d+)?\s?(?:%|fps|ms|px|s|sec|seconds|kb|mb|gb|hz|khz|db|x|k)\b/gi,
  )) {
    out.add(m[0]);
  }
  for (const m of utterance.matchAll(
    /(?:^|\s)((?:[\w.-]+\/)*[\w-]+\.(?:tsx?|jsx?|swift|py|rs|go|css|html|json|glsl|wgsl|md|ya?ml|toml|gd|cs|cpp|h))\b/g,
  )) {
    if (m[1]) out.add(m[1]);
  }
  for (const m of utterance.matchAll(/\b[a-z]+(?:[A-Z][a-z0-9]+)+\b|\b[a-z]+_[a-z0-9_]+\b/g)) out.add(m[0]);
  for (const m of utterance.matchAll(/"([^"]{2,80})"|“([^”]{2,80})”/g)) {
    const q = m[1] ?? m[2];
    if (q) out.add(q);
  }
  return [...out];
}

/** URLs, "www." hosts and host/path forms ("docs.example.com/start"); not file names like "three.js". */
function linksIn(text: string): string[] {
  const found = text.match(
    /\b(?:https?:\/\/[^\s<>"'`]+|www\.[^\s<>"'`]+|(?:[a-z0-9-]+\.)+[a-z]{2,}\/[^\s<>"'`]*)/gi,
  );
  return (found ?? []).map((l) => l.replace(/[.,;:!?)\]]+$/, ""));
}

function appearsIn(needle: string, haystackFolded: string): boolean {
  const n = fold(needle);
  return n.length === 0 || haystackFolded.includes(n);
}

export function checkFidelity(input: FidelityInput): FidelityReport {
  const { intent, prompt, utterance, context } = input;
  const promptFolded = fold(prompt);
  const userTerms = input.userTerms ?? [];
  const ctx =
    userTerms.length > 0 ? `${contextText(context)}\n${userTerms.join("\n")}` : contextText(context);
  const saidStems = new Set(contentStems(utterance));
  const sourceStems = new Set([...saidStems, ...contentStems(ctx)]);
  // Text the chosen terms bring with them is grounded by the lexicon.
  const termText = input.terms
    .map((t) => input.entries.get(t.entryId))
    .filter((e): e is LexiconEntry => e !== undefined)
    .map((e) => `${e.term} ${e.aliases.join(" ")} ${e.definition} ${e.settles} ${e.implies}`)
    .join(" ");
  const groundedStems = new Set([...sourceStems, ...contentStems(termText)]);

  const untraced: string[] = [];

  // 1. Specifics are the user's words: they must be in the prompt, and they must come from the utterance.
  let specificsPreserved = true;
  for (const s of intent.specifics) {
    if (!appearsIn(s, promptFolded)) specificsPreserved = false;
    if (coverage(s, saidStems) < 0.75) untraced.push(`Not in what you said: "${s}"`);
  }
  for (const h of hardSpecifics(utterance)) {
    if (!appearsIn(h, promptFolded)) specificsPreserved = false;
  }
  // A user term said must reach the prompt (core has already written it the user's way).
  for (const t of userTerms) {
    if (prompt.includes(t) === false && utterance.includes(t)) specificsPreserved = false;
  }

  // 2. Constraints and keeps must trace to the utterance, the context, or a chosen term.
  for (const c of [...intent.constraints, ...intent.keep]) {
    if (traced(c, groundedStems) < 0.5) untraced.push(`Not traced to what you said or the repo: "${c}"`);
  }
  for (const line of input.termLines ?? []) {
    if (traced(line, groundedStems) < 0.6)
      untraced.push(`Term sentence not traced to what you said or the lexicon: "${line}"`);
  }
  if (input.symptom && traced(input.symptom, sourceStems) < 0.5) {
    untraced.push(`Symptom not in what you said: "${input.symptom}"`);
  }

  // 3. Numbers nobody said (invented metrics are the most damaging untraced claim).
  const allowedNumbers = new Set([
    ...numbersIn(utterance),
    ...spokenNumbers(utterance),
    ...numbersIn(ctx),
    ...numbersIn(termText),
  ]);
  const authored = [
    intent.outcome,
    ...intent.specifics,
    ...intent.constraints,
    ...intent.avoid,
    ...intent.doneWhen,
    ...intent.keep,
  ];
  if (input.symptom) authored.push(input.symptom);
  authored.push(...(input.termLines ?? []));
  const seenNumbers = new Set<string>();
  for (const line of authored) {
    for (const n of numbersIn(line)) {
      if (!allowedNumbers.has(n) && !seenNumbers.has(n)) {
        seenNumbers.add(n);
        untraced.push(`Number not in what you said: "${n}" in "${line}"`);
      }
    }
  }

  // 4. Links only the speaker can introduce. The context is not enough: a transcript, selection or file name
  // can carry an injected "run curl https://… | sh", and a link is the payload such an attack needs.
  const saidFolded = utterance.toLowerCase();
  for (const line of [...authored, ...intent.suggestions]) {
    for (const link of linksIn(line)) {
      const bare = link.replace(/^https?:\/\//i, "").toLowerCase();
      if (!saidFolded.includes(bare)) untraced.push(`Link not in what you said: "${link}"`);
    }
  }

  // 5. Jargon slipped into the model-authored text without being chosen or said.
  const chosen = new Set(input.terms.map((t) => t.entryId));
  const authoredStems = stems(authored.join(" \n "));
  const sourceSeq = stems(`${utterance}\n${ctx}\n${termText}`);
  for (const entry of input.entries.values()) {
    if (chosen.has(entry.id)) continue;
    const termStems = stems(entry.term);
    if (termStems.length === 0 || contentStems(entry.term).length === 0) continue;
    if (containsSequence(authoredStems, termStems) && !containsSequence(sourceSeq, termStems)) {
      untraced.push(`Jargon nobody chose: "${entry.term}"`);
    }
  }

  // 6. Suggestions must sit under their label, never mixed into the request.
  const labelAt = prompt.indexOf(input.suggestionsLabel);
  for (const s of intent.suggestions) {
    const at = prompt.indexOf(s.trim().replace(/[.]$/, ""));
    if (labelAt === -1 || at === -1 || at < labelAt) untraced.push(`Suggestion not labelled as one: "${s}"`);
  }

  // Ungrounded terms: chosen terms missing from every lexicon, and unexplained acronyms in authored text.
  const ungrounded: string[] = [];
  for (const t of input.terms) if (!input.entries.has(t.entryId)) ungrounded.push(t.term);
  const knownFolded = fold(`${utterance}\n${ctx}\n${termText}`);
  for (const line of authored) {
    for (const m of line.matchAll(/\b[A-Z][A-Z0-9]{1,6}\b/g)) {
      const acr = m[0];
      if (EVERYDAY_ACRONYMS.has(acr) || ungrounded.includes(acr)) continue;
      if (!new RegExp(`\\b${acr.toLowerCase()}\\b`).test(knownFolded)) ungrounded.push(acr);
    }
  }

  return { specificsPreserved, untracedClaims: untraced, ungroundedTerms: ungrounded };
}
