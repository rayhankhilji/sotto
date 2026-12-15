/**
 * The shape of examples.json. The site (rayhankhilji/sotto-app) keeps a dependency-free copy of these types in
 * src/types.ts and validates the file at its boundary, so change both together.
 */
import type { AgentKind, FidelityReport, Intent, TermUse } from "../../packages/contracts/src/index.ts";

export interface ExampleRender {
  prompt: string;
  profile: string;
  fidelity: FidelityReport;
}

interface ExampleBase {
  id: string;
  title: string;
  utterance: string;
  agent: AgentKind;
  repo: { name: string; stack: string[] };
  /** What the agent said last, when the example is a follow-up. "" otherwise. */
  lastAgentTurn: string;
  stages: string[];
}

export interface PromptExample extends ExampleBase {
  kind: "prompt";
  renders: Record<string, ExampleRender>;
  terms: TermUse[];
  intent: Intent;
}

export interface QuestionExample extends ExampleBase {
  kind: "question";
  question: { question: string; options: string[]; why: string };
}

export type Example = PromptExample | QuestionExample;
