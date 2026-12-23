import type { CompileMode, CompileRequest } from "@sotto/contracts";
import { contentStems, tokens } from "./text.ts";

/** Words that only make sense as a reaction to something already on screen. */
const REACTION_OPENERS = new Set([
  "no",
  "nope",
  "still",
  "again",
  "that",
  "that's",
  "thats",
  "it",
  "it's",
  "its",
  "now",
  "better",
  "worse",
  "close",
  "almost",
  "nice",
  "great",
  "good",
  "perfect",
  "ok",
  "okay",
  "hmm",
  "why",
  "wait",
  "instead",
  "revert",
  "undo",
  "also",
  "same",
  "this",
  "those",
  "these",
  "they",
  "they're",
  "he",
  "he's",
  "his",
  "she",
  "she's",
  "her",
  "their",
  "keep",
  "but",
]);

const REACTION_PHRASES = [
  /\bstill\b/,
  /\bagain\b/,
  /\binstead\b/,
  /\bnot quite\b/,
  /\b(broke|broken|regress|revert|undo)\w*/,
  /\b(you|it) (just )?(made|did|changed|added|removed|broke)\b/,
  /\bdoesn'?t (work|look|feel|sound)\b/,
  /\b(too|way too) (dark|bright|slow|fast|loud|quiet|big|small|much|flat)\b/,
  /\bthe (one|thing) you\b/,
  /\b(looks|sounds|feels) like\b/,
  /\bwhat you (just )?(did|made|built)\b/,
];

/** A fresh request reads like one, even mid-session. */
const FRESH_OPENERS =
  /^(new (task|project|thing)|let'?s (start|build|make) (a|an|something) new|start over|from scratch)\b/;

/**
 * Infer the mode when the caller didn't set one.
 * - verbatim: nothing suggests a coding agent (generic target, no repo, no session): clean dictation.
 * - followup: the session's latest turn is the agent's, and the utterance reacts to it.
 * - compile: everything else.
 */
export function inferMode(req: CompileRequest): CompileMode {
  const { context, target } = req;
  const agentish = Boolean(
    context.repo || context.session || (context.app?.agent && context.app.agent !== "other"),
  );
  if (target.agent === "other" && !agentish) return "verbatim";

  const turns = context.session?.recentTurns ?? [];
  const last = turns[turns.length - 1];
  if (!last || last.role === "user") return "compile";

  const said = req.utterance.toLowerCase().trim();
  if (FRESH_OPENERS.test(said)) return "compile";
  const first = tokens(said)[0] ?? "";
  if (REACTION_OPENERS.has(first)) return "followup";
  if (REACTION_PHRASES.some((re) => re.test(said))) return "followup";

  // Talks about the same things the agent just did: at least two shared content words.
  let agentText = "";
  for (let i = turns.length - 1; i >= 0 && i >= turns.length - 3; i--) {
    const t = turns[i];
    if (t && t.role !== "user") agentText += ` ${t.text}`;
  }
  const agentWords = new Set(contentStems(agentText));
  const shared = new Set(contentStems(said).filter((w) => agentWords.has(w)));
  return shared.size >= 2 ? "followup" : "compile";
}
