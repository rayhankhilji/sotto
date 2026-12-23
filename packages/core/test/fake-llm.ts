import type { LLM, LLMRequest, LLMResponse } from "@sotto/contracts";

/** A scripted model: returns the queued replies in order and records every request. */
export class FakeLLM implements LLM {
  readonly id: string;
  readonly requests: LLMRequest[] = [];
  private readonly replies: (string | Error)[];

  constructor(replies: (string | Error | object)[], id = "fake/model") {
    this.id = id;
    this.replies = replies.map((r) => (typeof r === "string" || r instanceof Error ? r : JSON.stringify(r)));
  }

  async complete(request: LLMRequest): Promise<LLMResponse> {
    this.requests.push(request);
    const next = this.replies.shift();
    if (next === undefined) throw new Error("FakeLLM: no reply queued");
    if (next instanceof Error) throw next;
    return { text: next, ms: 5 };
  }
}

/** A complete intent reply with sensible empties; override what the test cares about. */
export function intentReply(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    outcome: "Build it.",
    symptom: "",
    specifics: [],
    constraints: [],
    avoid: [],
    doneWhen: [],
    keep: [],
    suggestions: [],
    scope: "normal",
    terms: [],
    question: "",
    options: [],
    why: "",
    ...overrides,
  };
}
