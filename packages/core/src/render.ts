import type { Intent } from "@sotto/contracts";
import { askBefore, modelClauses } from "./clauses.ts";
import type { Profile } from "./profiles.ts";
import { contentStems, coverage, isStopword, truncate } from "./text.ts";

/** Everything the deterministic renderer needs. Built from the intent plus the trimmed context. */
export interface Brief {
  mode: "compile" | "followup";
  intent: Intent;
  /** Follow-ups: what is wrong now, in the user's words. */
  symptom: string;
  /** One sentence per chosen term, applied to this request (or the term and what it settles). */
  terms: string[];
  /** Text the user had selected; pasted context, so it is delimited. */
  selection?: string;
  /** Issues or PRs the user referred to, as one line each. */
  references: string[];
  /** Repo files the user named that exist in the tree. */
  files: string[];
}

const SELECTION_MAX = 3000;

/** "light up a wall" → "Light up a wall." Leaves existing end punctuation and inner text alone. */
export function sentence(text: string): string {
  const t = text.trim().replace(/\s+/g, " ");
  if (!t) return "";
  const first = t.charAt(0).toUpperCase() + t.slice(1);
  return /[.!?…:)"'”]$/.test(first) ? first : `${first}.`;
}

function bullet(text: string): string {
  return `- ${sentence(text)}`;
}

/** The user's phrases as they said them: no capital forced, no full stop added. */
function phrase(text: string): string {
  return text
    .trim()
    .replace(/\s+/g, " ")
    .replace(/[.;,]+$/, "");
}

/** One phrase sits inline; several get a short list. Either way they read as quotes, not sentences. */
function inMyWords(specifics: readonly string[]): string {
  if (specifics.length === 0) return "";
  if (specifics.length === 1) return `In my words: "${phrase(specifics[0] ?? "")}".`;
  return `In my words:\n${specifics.map((s) => `- ${phrase(s)}`).join("\n")}`;
}

/** ["a","b","c"] → "a, b and c". */
function joinList(items: readonly string[]): string {
  const clean = items.map((i) => i.trim().replace(/[.;]+$/, "")).filter(Boolean);
  if (clean.length <= 1) return clean.join("");
  return `${clean.slice(0, -1).join(", ")} and ${clean[clean.length - 1]}`;
}

const isShortPhrase = (s: string) => s.trim().split(/\s+/).length <= 8 && !/[.;]\s/.test(s.trim());

/** Lowercase a leading function word ("The lighting" → "the lighting"); leave names and acronyms alone. */
function lowerFirst(s: string): string {
  const t = s.trim();
  const first = t.split(/\s/)[0] ?? "";
  return isStopword(first.toLowerCase()) ? first.toLowerCase() + t.slice(first.length) : t;
}

function stripLeading(s: string, words: RegExp): string {
  return s.trim().replace(words, "").trim();
}

function avoidLine(items: readonly string[]): string[] {
  if (items.length === 0) return [];
  const clean = items.map((a) => stripLeading(a, /^(avoid|no|not|never|don't|do not)\s+/i));
  if (clean.every(isShortPhrase)) return [sentence(`Avoid ${joinList(clean.map(lowerFirst))}`)];
  return clean.map((a) => sentence(`Avoid ${lowerFirst(a)}`));
}

function keepLine(items: readonly string[]): string[] {
  if (items.length === 0) return [];
  const clean = items.map((k) => stripLeading(k, /^(keep|preserve|leave)\s+/i));
  if (clean.every(isShortPhrase)) return [sentence(`Keep ${joinList(clean.map(lowerFirst))}`)];
  return clean.map((k) => sentence(`Keep ${lowerFirst(k)}`));
}

function constraintLines(brief: Brief, profile: Profile): string[] {
  const soften = profile.model === "claude-fable-5.2";
  return brief.intent.constraints.map((c) => sentence(soften ? askBefore(c) : c));
}

function suggestionLines(brief: Brief): string[] {
  return brief.intent.suggestions.map(sentence);
}

export const SUGGESTIONS_LABEL = "Ideas I haven't decided on (ask before building them)";

/** A brief earns structure once it has three or more sections or carries pasted context. */
function needsStructure(brief: Brief): boolean {
  const i = brief.intent;
  const pasted = Boolean(brief.selection) || brief.references.length > 0;
  // A small fix stays a few sentences whatever it carries (research: follow-ups median 35-40 words).
  if (i.scope === "minimal") return pasted;
  const sections = [
    i.specifics.length > 1,
    brief.terms.length > 0,
    i.constraints.length + i.avoid.length > 0,
    i.doneWhen.length > 0,
    i.suggestions.length > 0,
  ].filter(Boolean).length;
  return sections >= 3 || pasted;
}

function fencedSelection(selection: string, profile: Profile): string {
  const body = truncate(selection.trim(), SELECTION_MAX);
  if (profile.layout === "claude-xml") return `<selection>\n${body}\n</selection>`;
  const fence = body.includes("```") ? "~~~~" : "```";
  return `Selected text:\n${fence}\n${body}\n${fence}`;
}

function filesLine(brief: Brief, profile: Profile): string {
  if (brief.files.length === 0) return "";
  // Cursor: @-mention files only when the repo context confidently identifies them.
  // https://docs.grok.com/build/agents-window/agent/prompting
  if (profile.layout === "cursor-md") return `Files: ${brief.files.map((f) => `@${f}`).join(" ")}`;
  return `Files: ${brief.files.map((f) => `\`${f}\``).join(", ")}`;
}

/**
 * Follow-ups use the shape real builders use: symptom → change → what to keep → how to show me.
 * Short and in plain prose for every target; pasted context is still delimited the target's way.
 */
function renderFollowup(brief: Brief, profile: Profile): string {
  const i = brief.intent;
  const lead: string[] = [];
  // Lead with the symptom unless the outcome already says it in the same words.
  if (brief.symptom && coverage(brief.symptom, new Set(contentStems(i.outcome))) < 0.8) {
    lead.push(sentence(brief.symptom));
  }
  lead.push(sentence(i.outcome), ...brief.terms, ...constraintLines(brief, profile));
  const parts = [lead.join(" ")];
  const words = inMyWords(i.specifics);
  if (words) parts.push(words);
  const tail = [...avoidLine(i.avoid), ...keepLine(i.keep), ...i.doneWhen.map(sentence)];
  if (tail.length > 0) parts.push(tail.join(" "));
  const files = filesLine(brief, profile);
  if (files) parts.push(files);
  if (brief.selection) parts.push(fencedSelection(brief.selection, profile));
  if (brief.references.length > 0) parts.push(brief.references.join("\n"));
  if (i.suggestions.length > 0) parts.push(suggestionBlock(brief));
  const clauses = modelClauses(profile, i, "followup");
  if (clauses.length > 0) parts.push(clauses.join(" "));
  return parts.join("\n\n");
}

function suggestionBlock(brief: Brief): string {
  return `${SUGGESTIONS_LABEL}:\n${suggestionLines(brief)
    .map((s) => `- ${s}`)
    .join("\n")}`;
}

/**
 * Short briefs read like the research's best starters: a paragraph of plain first-person prose
 * (outcome, the term applied, the limits), the user's phrases, then the check. Same for every target.
 */
function renderCompact(brief: Brief, profile: Profile): string {
  const i = brief.intent;
  const lead = [
    sentence(i.outcome),
    ...brief.terms,
    ...constraintLines(brief, profile),
    ...avoidLine(i.avoid),
  ];
  const parts = [lead.join(" ")];
  const words = inMyWords(i.specifics);
  if (words) parts.push(words);
  const files = filesLine(brief, profile);
  if (files) parts.push(files);
  if (i.doneWhen.length === 1) parts.push(`Done when: ${sentence(i.doneWhen[0] ?? "")}`);
  else if (i.doneWhen.length > 1) parts.push(`Done when:\n${i.doneWhen.map(bullet).join("\n")}`);
  if (i.suggestions.length > 0) parts.push(suggestionBlock(brief));
  const clauses = modelClauses(profile, i, "compile");
  if (clauses.length > 0) parts.push(clauses.join(" "));
  return parts.join("\n\n");
}

function xml(tag: string, lines: readonly string[]): string {
  return lines.length === 0 ? "" : `<${tag}>\n${lines.join("\n")}\n</${tag}>`;
}

function md(heading: string, lines: readonly string[]): string {
  return lines.length === 0 ? "" : `## ${heading}\n${lines.join("\n")}`;
}

interface Sections {
  goal: string;
  inMyWords: string[];
  approach: string[];
  constraints: string[];
  context: string[];
  doneWhen: string[];
  optional: string[];
  clauses: string[];
}

function sections(brief: Brief, profile: Profile): Sections {
  const i = brief.intent;
  const context: string[] = [];
  const files = filesLine(brief, profile);
  if (files) context.push(files);
  context.push(...brief.references);
  if (brief.selection) context.push(fencedSelection(brief.selection, profile));
  return {
    goal: sentence(i.outcome),
    inMyWords: i.specifics.map((p) => `- ${phrase(p)}`),
    approach: brief.terms.map((t) => `- ${t}`),
    constraints: [...constraintLines(brief, profile), ...avoidLine(i.avoid)].map((c) => `- ${c}`),
    context,
    doneWhen: i.doneWhen.map(bullet),
    optional: suggestionLines(brief).map((s) => `- ${s}`),
    clauses: modelClauses(profile, i, "compile"),
  };
}

/** The goal, then the user's phrases: one inline, several as a list. */
function goalLines(s: Sections): string[] {
  if (s.inMyWords.length === 0) return [s.goal];
  if (s.inMyWords.length === 1) return [s.goal, "", `In my words: "${(s.inMyWords[0] ?? "").slice(2)}".`];
  return [s.goal, "", "In my words:", ...s.inMyWords];
}

function join(blocks: readonly string[]): string {
  return blocks.filter((b) => b.length > 0).join("\n\n");
}

/**
 * Claude: XML tags around each kind of content; goal first, the check last.
 * https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-prompting-best-practices#structure-prompts-with-xml-tags
 */
function renderClaude(s: Sections): string {
  return join([
    xml("goal", [s.goal]),
    xml("in_my_words", s.inMyWords),
    xml("approach", s.approach),
    xml("constraints", s.constraints),
    xml("context", s.context),
    xml("done_when", s.doneWhen),
    xml("not_decided", s.optional.length > 0 ? [`${SUGGESTIONS_LABEL}:`, ...s.optional] : []),
    s.clauses.join(" "),
  ]);
}

/**
 * Codex: Markdown Goal / Context / Constraints / Done when.
 * https://learn.chatgpt.com/guides/best-practices#strong-first-use-context-and-prompts
 */
function renderCodex(s: Sections): string {
  return join([
    md("Goal", goalLines(s)),
    md("Context", s.context),
    md("Constraints", [...s.approach, ...s.constraints]),
    md("Done when", s.doneWhen),
    md(SUGGESTIONS_LABEL, s.optional),
    s.clauses.join(" "),
  ]);
}

/** Cursor: plain Markdown, exact file names as @-mentions, no ceremony. */
function renderCursor(s: Sections): string {
  return join([
    s.goal,
    goalLines(s).slice(1).join("\n").trim(),
    md("Approach", s.approach),
    md("Constraints", s.constraints),
    md("Context", s.context),
    md("Done when", s.doneWhen),
    md(SUGGESTIONS_LABEL, s.optional),
    s.clauses.join(" "),
  ]);
}

/**
 * Gemini: one delimiter style (Markdown), constraints first, the task last.
 * https://aistudio.google.com/docs/prompting-strategies#core-prompting-principles
 */
function renderGemini(s: Sections): string {
  return join([
    md("Constraints", [...s.approach, ...s.constraints]),
    md("Context", s.context),
    md("Done when", s.doneWhen),
    md(SUGGESTIONS_LABEL, s.optional),
    md("Task", goalLines(s)),
    s.clauses.join(" "),
  ]);
}

function renderGeneric(s: Sections): string {
  return join([
    md("Goal", goalLines(s)),
    md("Approach", s.approach),
    md("Constraints", s.constraints),
    md("Context", s.context),
    md("Done when", s.doneWhen),
    md(SUGGESTIONS_LABEL, s.optional),
    s.clauses.join(" "),
  ]);
}

/** Deterministic: same brief and profile, same text. No model calls. */
export function render(brief: Brief, profile: Profile): string {
  if (brief.mode === "followup") return renderFollowup(brief, profile);
  if (!needsStructure(brief)) return renderCompact(brief, profile);
  const s = sections(brief, profile);
  switch (profile.layout) {
    case "claude-xml":
      return renderClaude(s);
    case "codex-md":
      return renderCodex(s);
    case "cursor-md":
      return renderCursor(s);
    case "gemini-md":
      return renderGemini(s);
    case "generic-md":
      return renderGeneric(s);
  }
}
