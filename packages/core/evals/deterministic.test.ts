import { describe, expect, test } from "bun:test";
import type { AgentKind, CompileResult } from "@sotto/contracts";
import { builtinLexicons } from "../src/builtin.ts";
import { compile, retarget } from "../src/compile.ts";
import { FakeLLM } from "../test/fake-llm.ts";
import { loadFixtures } from "./fixtures.ts";
import { duplicates, fragments, lostWords, scoreResult } from "./score.ts";

/**
 * The fixture suite with a fake model: given a faithful model reply, the deterministic pipeline
 * (mode inference, retrieval, gate, render, fidelity, retarget) must produce a clean prompt.
 */
const lexicons = builtinLexicons();
const fixtures = loadFixtures();
const AGENTS: AgentKind[] = ["claude-code", "codex", "cursor", "gemini-cli", "other"];

describe("eval fixtures (fake model)", () => {
  test("there are enough, across every kind and field", () => {
    expect(fixtures.length).toBeGreaterThanOrEqual(30);
    const kinds = new Set(fixtures.map((f) => f.kind));
    expect([...kinds].sort()).toEqual(["ambiguous", "followup", "fresh", "minimal", "verbatim"]);
    const fields = new Set(fixtures.map((f) => f.field));
    for (const lex of lexicons) expect(fields).toContain(lex.field);
  });

  for (const fx of fixtures) {
    test(fx.id, async () => {
      const llm = new FakeLLM([fx.fake]);
      const result: CompileResult = await compile(fx.request, { llm, lexicons });
      const failed = scoreResult(fx, result, lexicons).filter((c) => !c.pass);
      expect(failed).toEqual([]);
      expect(llm.requests).toHaveLength(1);

      if (result.kind === "question") {
        if (!fx.answer) return;
        const after = new FakeLLM([fx.answer.fake]);
        const answered = await compile(
          { ...fx.request, answers: { [result.id]: fx.answer.answer } },
          { llm: after, lexicons },
        );
        expect(answered.kind).toBe("prompt");
        return;
      }

      for (const snippet of fx.expect.contains ?? []) expect(result.prompt).toContain(snippet);
      for (const agent of AGENTS) {
        const other = retarget(result, { ...fx.request, target: { agent } }, { lexicons });
        expect(lostWords(fx.expect.keepVerbatim ?? [], other.prompt)).toEqual([]);
        expect(fragments(other.prompt)).toEqual([]);
        expect(duplicates(other.prompt)).toEqual([]);
        expect(other.fidelity.ungroundedTerms).toEqual([]);
      }
    });
  }
});
