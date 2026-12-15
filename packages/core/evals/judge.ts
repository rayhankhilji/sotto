import type { CompileRequest, LLM } from "@sotto/contracts";

/**
 * Optional second opinion from a model, scored against the research patterns
 * (research/prompt-patterns.md §2–5). Deterministic checks stay the gate; this catches what regexes can't.
 */
export const RUBRIC = [
  [
    "faithful",
    "Nothing is presented as decided that the speaker didn't say or the context doesn't show. Unsure ideas are labelled as undecided.",
  ],
  [
    "specific",
    "The speaker's own concrete words, numbers, names and sensory details survive; no adjective is swapped for vaguer ones.",
  ],
  [
    "outcome",
    "The first sentence says what to make or change and where (P1); follow-ups lead with the symptom, then the change.",
  ],
  [
    "sized",
    "Length fits the request: a small fix stays a few sentences; technical terms appear only where they change the build (P3).",
  ],
  [
    "checkable",
    "When the prompt says how to verify, the check is about this product, not generic 'make sure it works' (P7).",
  ],
  ["clean", "No persona, no 'think step by step', no shouted IMPORTANT/MUST, no filler or hype (§5)."],
] as const;

export type RubricKey = (typeof RUBRIC)[number][0];
export interface Verdict {
  passed: RubricKey[];
  failed: { key: RubricKey; why: string }[];
}

const SCHEMA = {
  type: "object",
  additionalProperties: false,
  required: ["checks"],
  properties: {
    checks: {
      type: "array",
      items: {
        type: "object",
        additionalProperties: false,
        required: ["key", "pass", "why"],
        properties: {
          key: { type: "string", enum: RUBRIC.map(([k]) => k) },
          pass: { type: "boolean" },
          why: { type: "string" },
        },
      },
    },
  },
};

const SYSTEM = `You review prompts that Sotto wrote for a coding agent from a person's spoken request. Judge the prompt only against the rubric. Be strict and literal; a check passes only if the prompt clearly meets it. Reply with JSON: one entry per rubric key, with a one-sentence reason when it fails.

Rubric:
${RUBRIC.map(([k, d]) => `- ${k}: ${d}`).join("\n")}`;

function isKey(value: unknown): value is RubricKey {
  return RUBRIC.some(([k]) => k === value);
}

export async function judge(llm: LLM, request: CompileRequest, prompt: string): Promise<Verdict> {
  const turns = request.context.session?.recentTurns.slice(-2) ?? [];
  const content = [
    `<target>${request.target.agent}${request.target.model ? ` (${request.target.model})` : ""}</target>`,
    turns.length ? `<session>\n${turns.map((t) => `${t.role}: ${t.text}`).join("\n")}\n</session>` : "",
    // The judge sees the context the compiler saw, so real repo paths count as grounded.
    request.context.repo
      ? `<repo>${request.context.repo.name} (stack: ${request.context.repo.stack.join(", ")})\nfiles: ${[
          ...request.context.repo.tree,
          ...request.context.repo.dirty,
        ].join(", ")}</repo>`
      : "",
    request.context.selection ? `<selection>${request.context.selection}</selection>` : "",
    `<spoken>${request.utterance}</spoken>`,
    `<prompt>\n${prompt}\n</prompt>`,
  ]
    .filter(Boolean)
    .join("\n");
  const reply = await llm.complete({
    system: SYSTEM,
    messages: [{ role: "user", content }],
    jsonSchema: { name: "verdict", schema: SCHEMA },
    maxTokens: 800,
    temperature: 0,
  });
  const parsed: unknown = JSON.parse(reply.text);
  const checks =
    typeof parsed === "object" && parsed !== null && "checks" in parsed && Array.isArray(parsed.checks)
      ? (parsed.checks as unknown[])
      : [];
  const verdict: Verdict = { passed: [], failed: [] };
  for (const c of checks) {
    if (typeof c !== "object" || c === null) continue;
    const { key, pass, why } = c as Record<string, unknown>;
    if (!isKey(key) || verdict.passed.includes(key) || verdict.failed.some((f) => f.key === key)) continue;
    if (pass === true) verdict.passed.push(key);
    else verdict.failed.push({ key, why: typeof why === "string" ? why : "" });
  }
  // A key the judge skipped counts as a failure: silence is not a pass.
  for (const [key] of RUBRIC) {
    if (!verdict.passed.includes(key) && !verdict.failed.some((f) => f.key === key)) {
      verdict.failed.push({ key, why: "not judged" });
    }
  }
  return verdict;
}
