import { expect, test } from "bun:test";
import { EXAMPLES_FILE, generateExamples, readIntents } from "./examples.ts";
import type { Example } from "./types.ts";

// examples.json is a pinned snapshot: the site (rayhankhilji/sotto-app) and the design/app mockups show exactly
// these outputs, recorded at the core commit in intents.json. It is not regenerated on every core change, so
// compiler work never breaks this gate; `bun design/examples/examples.ts --check` reports drift when wanted.

const snapshot = async (): Promise<Example[]> => (await Bun.file(EXAMPLES_FILE).json()) as Example[];

test("the snapshot shows a question and prompts that render for all four agents with fidelity intact", async () => {
  const examples = await snapshot();
  expect(examples.some((e) => e.kind === "question")).toBe(true);
  for (const e of examples) {
    if (e.kind !== "prompt") continue;
    for (const agent of ["claude-code", "codex", "cursor", "gemini-cli"]) {
      const r = e.renders[agent];
      expect(r?.prompt.length ?? 0).toBeGreaterThan(0);
      expect(r?.fidelity.specificsPreserved).toBe(true);
      expect(r?.fidelity.untracedClaims).toEqual([]);
      expect(r?.fidelity.ungroundedTerms).toEqual([]);
    }
  }
});

test("the recorded model replies still run through today's core", async () => {
  const fresh = await generateExamples();
  expect(fresh.map((e) => e.id)).toEqual((await snapshot()).map((e) => e.id));
});

test("the recorded replies say which model and core commit produced them", async () => {
  const { meta } = await readIntents();
  expect(meta.model).toMatch(/^[a-z-]+\/.+/);
  expect(meta.coreCommit).toMatch(/^[0-9a-f]{7,}$/);
});
