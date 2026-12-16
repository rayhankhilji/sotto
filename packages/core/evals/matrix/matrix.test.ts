import { describe, expect, test } from "bun:test";
import { loadCatalog, resolveModel, targetById } from "../../../../catalog/catalog.ts";
import { classify, loadCases, loadOutputs, mean, scoreAll } from "./score.ts";

/** Raise this when a deliberate change lifts the score; a drop below it is a regression. */
const FLOOR = 0.93;

const c = loadCatalog();
const cases = loadCases();
const outputs = loadOutputs();

describe("matrix cases", () => {
  test("there are enough cases, across enough work types, harnesses and providers", () => {
    expect(cases.length).toBeGreaterThanOrEqual(40);
    expect(new Set(cases.map((k) => k.workType)).size).toBeGreaterThanOrEqual(20);
    const harnesses = new Set(cases.flatMap((k) => k.targets.map((t) => t.harness)));
    expect(harnesses.size).toBeGreaterThanOrEqual(40);
    const providers = new Set(
      cases.flatMap((k) =>
        k.targets.map((t) => resolveModel(c, t.model ?? targetById(c, t.harness)?.defaultModel).provider),
      ),
    );
    for (const p of [
      "anthropic",
      "openai",
      "google",
      "xai",
      "deepseek",
      "qwen",
      "moonshot",
      "zai",
      "cognition",
    ]) {
      expect(providers).toContain(p);
    }
  });

  test("cases name harnesses, models, work types and specifics the catalog has", () => {
    for (const k of cases) {
      const work = c.workTypes.find((w) => w.id === k.workType);
      expect({ k: k.id, work: Boolean(work) }).toEqual({ k: k.id, work: true });
      for (const id of k.rubric.specifics) {
        expect({ k: k.id, id, ok: Boolean(work?.specify.some((s) => s.id === id)) }).toEqual({
          k: k.id,
          id,
          ok: true,
        });
      }
      for (const t of k.targets) {
        expect({ k: k.id, h: t.harness, ok: Boolean(targetById(c, t.harness)) }).toEqual({
          k: k.id,
          h: t.harness,
          ok: true,
        });
        if (t.model)
          expect({ k: k.id, m: t.model, id: resolveModel(c, t.model).id }).not.toEqual({
            k: k.id,
            m: t.model,
            id: "unknown",
          });
      }
    }
  });

  test("the fake intents invent no numbers (they stand in for a faithful extraction)", () => {
    for (const k of cases) {
      const said = new Set(k.utterance.match(/\d+/g) ?? []);
      const written = JSON.stringify(k.intent).match(/\d+/g) ?? [];
      expect({ k: k.id, invented: written.filter((n) => !said.has(n)) }).toEqual({ k: k.id, invented: [] });
    }
  });

  test("outputs.json has one prompt per case and target, in order (cargo test matrix pins it)", () => {
    const want = cases.flatMap((k) => k.targets.map((t) => `${k.id}/${t.harness}/${t.model ?? ""}`));
    expect(outputs.map((o) => `${o.case}/${o.harness}/${o.model ?? ""}`)).toEqual(want);
  });
});

describe("matrix scores", () => {
  const scored = scoreAll(c, cases, outputs);

  test(`the deterministic score stays at or above ${FLOOR}`, () => {
    expect(mean(scored.map((s) => s.score))).toBeGreaterThanOrEqual(FLOOR);
  });

  test("the user's words survive and no numbers are invented", () => {
    const bad = scored.flatMap((s) =>
      s.checks
        .filter((x) => !x.pass && x.name === "no invented numbers")
        .map((x) => `${s.output.case}/${s.output.harness}: ${x.detail ?? ""}`),
    );
    expect(bad).toEqual([]);
  });

  test("the work-type classifier puts the case's type in its top two", () => {
    const results = classify(c, cases);
    expect(mean(results.map((r) => (r.ok ? 1 : 0)))).toBeGreaterThanOrEqual(0.9);
  });
});
