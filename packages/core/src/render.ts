import type { Intent } from "@sotto/contracts";
import { askBefore, modelClauses } from "./clauses.ts";
import type { Profile } from "./profiles.ts";
import { isStopword, truncate } from "./text.ts";

/** Everything the deterministic renderer needs. Built from the intent plus the trimmed context. */
export interface Brief {
  mode: "compile" | "followup";
  intent: Intent;
  /** Follow-ups: what is wrong now, in the user's words. */
  symptom: string;
  terms: { term: string; implies: string }[];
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

/** "global illumination" + "Pick a GI method…" → "Global illumination: pick a GI method…". */
function termLine(t: { term: string; implies: string }): string {
  const term = t.term.charAt(0).toUpperCase() + t.term.slice(1);
  const implies = t.implies
    .trim()
    .replace(/^([A-Z])([a-z]+\b)/, (_m, c: string, rest: string) => c.toLowerCase() + rest);
  return `${term}: ${implies.replace(/\.$/, "")}.`;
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
  const sections = [
    i.specifics.length > 0,
    brief.terms.length > 0,
    i.constraints.length + i.avoid.length > 0,
    i.doneWhen.length > 0,
    i.suggestions.length > 0,
  ].filter(Boolean).length;
  return sections >= 3 || Boolean(brief.selection) || brief.references.length > 0;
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
  const lines: string[] = [];
  if (brief.symptom) lines.push(sentence(brief.symptom));
  lines.push(sentence(i.outcome));
  const body: string[] = [
    ...i.specifics.map(bullet),
    ...brief.terms.map((t) => `- ${termLine(t)}`),
    ...constraintLines(brief, profile).map((c) => `- ${c}`),
  ];
  const parts = [lines.join(" ")];
  if (body.length > 0) parts.push(body.join("\n"));
  const tail = [...avoidLine(i.avoid), ...keepLine(i.keep), ...i.doneWhen.map(sentence)];
  if (tail.length > 0) parts.push(tail.join(" "));
  const files = filesLine(brief, profile);
  if (files) parts.push(files);
  if (brief.selection) parts.push(fencedSelection(brief.selection, profile));
  if (brief.references.length > 0) parts.push(brief.references.join("\n"));
  if (i.suggestions.length > 0)
    parts.push(
      `${SUGGESTIONS_LABEL}:\n${suggestionLines(brief)
        .map((s) => `- ${s}`)
        .join("\n")}`,
    );
  const clauses = modelClauses(profile, i, "followup");
  if (clauses.length > 0) parts.push(clauses.join(" "));
  return parts.join("\n\n");
}

/** Short briefs: the outcome, the user's words, a line on what to avoid, and the check. Same for every target. */
function renderCompact(brief: Brief, profile: Profile): string {
  const i = brief.intent;
  const parts = [sentence(i.outcome)];
  const list = [
    ...i.specifics.map(bullet),
    ...brief.terms.map((t) => `- ${termLine(t)}`),
    ...constraintLines(brief, profile).map((c) => `- ${c}`),
  ];
  if (list.length > 0) parts.push(list.join("\n"));
  const avoid = avoidLine(i.avoid);
  if (avoid.length > 0) parts.push(avoid.join(" "));
  const files = filesLine(brief, profile);
  if (files) parts.push(files);
  if (i.doneWhen.length === 1) parts.push(`Done when ${lowerFirst(i.doneWhen[0] ?? "").replace(/\.$/, "")}.`);
  else if (i.doneWhen.length > 1) parts.push(`Done when:\n${i.doneWhen.map(bullet).join("\n")}`);
  if (i.suggestions.length > 0)
    parts.push(
      `${SUGGESTIONS_LABEL}:\n${suggestionLines(brief)
        .map((s) => `- ${s}`)
        .join("\n")}`,
    );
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
    inMyWords: i.specifics.map(bullet),
    approach: brief.terms.map((t) => `- ${termLine(t)}`),
    constraints: [...constraintLines(brief, profile), ...avoidLine(i.avoid)].map((c) => `- ${c}`),
    context,
    doneWhen: i.doneWhen.map(bullet),
    optional: suggestionLines(brief).map((s) => `- ${s}`),
    clauses: modelClauses(profile, i, "compile"),
  };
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
    md("Goal", [s.goal, ...(s.inMyWords.length > 0 ? ["", ...s.inMyWords] : [])]),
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
    s.inMyWords.join("\n"),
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
    md("Task", [s.goal, ...(s.inMyWords.length > 0 ? ["", ...s.inMyWords] : [])]),
    s.clauses.join(" "),
  ]);
}

function renderGeneric(s: Sections): string {
  return join([
    md("Goal", [s.goal, ...(s.inMyWords.length > 0 ? ["", ...s.inMyWords] : [])]),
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
