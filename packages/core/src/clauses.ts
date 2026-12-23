import type { Intent } from "@sotto/contracts";
import type { Profile } from "./profiles.ts";

/**
 * Per-model scope and continuation clauses. Each one is there because a vendor doc says that model
 * misbehaves without it; the link sits next to the clause. Wording speaks as the user, like the rest of the prompt.
 * See research/model-profiles.md for the full notes.
 */
export function modelClauses(profile: Profile, intent: Intent, mode: "compile" | "followup"): string[] {
  const out: string[] = [];
  const { model } = profile;
  const claude = model.startsWith("claude");
  const gpt6 = model === "gpt-6" || model === "gpt-6.2" || model === "gpt-6.3";

  if (claude && intent.scope === "ambitious" && mode === "compile") {
    // Claude builds the smallest thing that satisfies a request unless told otherwise.
    // https://code.claude.com/docs/en/best-practices#write-a-specific-prompt
    out.push(
      "Be ambitious: handle the edge cases and natural follow-ons, not just the smallest version that works.",
    );
  }
  if (model === "claude-fable-5.2" && intent.scope === "ambitious") {
    // Fable 5.2 widens scope (consolidation, refactors) when told it owns the code; only say it when that's wanted.
    // https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-fable-5-2#say-who-owns-the-code
    out.push("You are the owner and long-term maintainer of this codebase.");
  }
  if (model === "claude-sonnet-5.5" && intent.scope === "minimal") {
    // Sonnet 5.5 adds unrequested tests, docs and files; the doc's own scope paragraph.
    // https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-sonnet-5-5#steer-initiative-and-scope
    out.push(
      "When the work I asked for is done and checked, stop and report. Don't add features, tests, files, docs, or refactors that weren't asked for.",
    );
  }
  if (model === "claude-opus-5.5" && intent.scope === "ambitious" && intent.doneWhen.length > 0) {
    // Opus 5.5 in unattended runs ends turns with progress reports; keep a checklist and name what's open.
    // https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-opus-5-5#unattended-agentic-runs
    out.push(
      "Keep a checklist of the done-when items and work through all of them before you end your turn. If you stop with any open, list exactly which.",
    );
  }
  if (claude && mode === "compile" && intent.doneWhen.length > 0) {
    // Give Claude a check to run and ask for evidence: the command and its output.
    // https://code.claude.com/docs/en/best-practices#give-claude-a-check-to-run
    out.push("When you report back, show the checks you ran and what they returned.");
  }

  if (model === "gpt-6" && intent.scope !== "ambitious") {
    // GPT-6 Astra over-tests small changes.
    // https://developers.openai.com/api/docs/guides/latest-model/gpt-6-astra#testing-and-verification
    out.push("Do not write tests for reversible, low-impact changes that mirror the implementation.");
  }
  if (model === "gpt-6.2" && intent.scope === "minimal") {
    // GPT-6.2 coding-style guidance: reuse existing logic, skip new tests unless requested, avoid new abstraction.
    // https://developers.openai.com/api/docs/guides/latest-model/gpt-6.2-astra#coding-style
    out.push("Reuse the existing logic, skip new tests unless I asked for them, and avoid new abstractions.");
  }
  if (model === "gpt-6") {
    // GPT-6 Astra stops to ask; treat the request as an instruction and come back with a reviewable result.
    // https://developers.openai.com/api/docs/guides/latest-model/gpt-6-astra#initiative-and-follow-through
    out.push(
      "Treat this as an instruction to act. Ask for approval only once you have a concrete, reviewable result.",
    );
  }
  if (model === "gpt-6.3" && intent.scope === "ambitious") {
    // GPT-6.3 unsupervised runs: if a blocker affects only part of the task, finish the rest.
    // https://developers.openai.com/api/docs/guides/latest-model/gpt-6.3-astra#task-completion
    out.push("If something blocks part of this, finish the rest and tell me what's blocked and why.");
  }
  if (gpt6 && intent.scope !== "minimal" && mode === "compile") {
    // "describe the result you need, how to verify it, and which decisions the model can make on its own"
    // https://developers.openai.com/api/docs/guides/prompt-engineering#prompting-current-models
    out.push("Implementation details I haven't specified are your call.");
  }

  if (model === "gemini" && intent.scope === "ambitious") {
    // Gemini 4 Carbon: align on intent before long runs, then run to completion, pausing only before irreversible steps.
    // https://aistudio.google.com/learn/gemini-4-carbon-developer-guide#1-align-on-intent-before-long-runs
    out.push(
      "Before you start, list any questions about edge cases or success criteria that would change the build. Then run to completion, pausing only before irreversible steps.",
    );
  }
  return out;
}

const GERUND: Record<string, string> = {
  delete: "deleting",
  remove: "removing",
  drop: "dropping",
  rewrite: "rewriting",
  migrate: "migrating",
  push: "pushing",
  rename: "renaming",
  reset: "resetting",
  overwrite: "overwriting",
  replace: "replacing",
  change: "changing",
  touch: "touching",
  install: "installing",
  add: "adding",
  upgrade: "upgrading",
  modify: "modifying",
  edit: "editing",
};

/**
 * Fable 5.2 treats "never" as absolute and caution piles up; the doc's fix is "ask before X".
 * https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-fable-5-2#keep-caution-from-piling-up
 * Only rewrites clear "never/don't <verb> …" lines with a known verb; anything else is left as said.
 */
export function askBefore(line: string): string {
  const m = /^(?:never|don't|do not|dont)\s+([a-z]+)\b(.*)$/i.exec(line.trim());
  if (!m) return line;
  const verb = (m[1] ?? "").toLowerCase();
  const gerund = GERUND[verb];
  if (!gerund) return line;
  return `Ask before ${gerund}${m[2] ?? ""}`;
}
