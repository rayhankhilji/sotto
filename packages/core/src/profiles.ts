import type { AgentKind, Target } from "@sotto/contracts";

/**
 * A render profile: how the prompt is laid out for the agent, and which model family's
 * scope and continuation clauses apply. See research/model-profiles.md.
 */
export interface Profile {
  /** Stable id reported in CompiledPrompt.profile, e.g. "claude-code/xml@1". */
  id: string;
  agent: AgentKind;
  /** Layout used once a brief is long enough to need structure. Short briefs are compact prose for every target. */
  layout: "claude-xml" | "codex-md" | "cursor-md" | "gemini-md" | "generic-md";
  model: ModelFamily;
}

export type ModelFamily =
  | "claude-sonnet-5.5"
  | "claude-opus-5.5"
  | "claude-fable-5.2"
  | "claude"
  | "gpt-6"
  | "gpt-6.2"
  | "gpt-6.3"
  | "gpt"
  | "gemini"
  | "unknown";

/** "anthropic/claude-sonnet-5.5[1m]" → "claude-sonnet-5-5". */
function normaliseModel(model: string): string {
  const bare = model.toLowerCase().split("/").pop() ?? "";
  return bare
    .replace(/\[.*?\]/g, "")
    .replace(/[._:\s]+/g, "-")
    .replace(/-+$/, "");
}

export function modelFamily(model: string | undefined, agent: AgentKind): ModelFamily {
  if (model) {
    const m = normaliseModel(model);
    if (/sonnet-5-5/.test(m)) return "claude-sonnet-5.5";
    if (/opus-5-5/.test(m)) return "claude-opus-5.5";
    if (/fable-5-2/.test(m)) return "claude-fable-5.2";
    if (/claude|opus|sonnet|haiku|fable|mythos/.test(m)) return "claude";
    if (/^gpt-6-3/.test(m)) return "gpt-6.3";
    if (/^gpt-6-2/.test(m)) return "gpt-6.2";
    if (/^gpt-6(-[a-z]|$)/.test(m)) return "gpt-6";
    if (/^(gpt|o\d|codex)/.test(m)) return "gpt";
    if (/gemini/.test(m)) return "gemini";
    return "unknown";
  }
  // No model named: fall back to what the agent ships with by default.
  switch (agent) {
    case "claude-code":
      return "claude";
    case "codex":
      // Codex docs: "start most tasks on GPT-6.2 Sol" — https://learn.chatgpt.com/guides/best-practices
      return "gpt-6.2";
    case "gemini-cli":
      return "gemini";
    default:
      return "unknown";
  }
}

const LAYOUT: Record<AgentKind, Profile["layout"]> = {
  "claude-code": "claude-xml",
  codex: "codex-md",
  cursor: "cursor-md",
  "gemini-cli": "gemini-md",
  other: "generic-md",
};

export function resolveProfile(target: Target): Profile {
  const layout = LAYOUT[target.agent];
  const model = modelFamily(target.model, target.agent);
  const format = layout.split("-")[1];
  return { id: `${target.agent}/${format}@1`, agent: target.agent, layout, model };
}
