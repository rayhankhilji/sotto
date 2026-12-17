import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { loadCatalog, resolveModel, scoreWorkTypes, targetById } from "../../../../catalog/catalog.ts";
import { classify, loadCases, loadOutputs, mean, SPECIALIST_LABEL, scoreAll } from "./score.ts";

/** Raise this when a deliberate change lifts the score; a drop below it is a regression. */
const FLOOR = 0.97;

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

  test("specialist suggestions sit under their label, after the request, and never in the done-when lines", () => {
    for (const o of outputs.filter((o) => o.prompt.includes(SPECIALIST_LABEL))) {
      const at = o.prompt.indexOf(SPECIALIST_LABEL);
      const done = o.prompt.search(/Done when|<done_when>/);
      expect({ o: `${o.case}/${o.harness}`, after: done < 0 || done < at }).toEqual({
        o: `${o.case}/${o.harness}`,
        after: true,
      });
      expect(o.untraced).toEqual([]);
    }
  });
});

/**
 * Held-out rambles: natural speech. heldout.json's failures led to the round-2 cue fixes and heldout2.json's to
 * the round-3 ones, so both are regression checks now. heldout3.json was written before the round-3 changes and
 * must never be tuned on. The floors catch regressions; they are not targets.
 */
describe("work-type classifier on held-out rambles", () => {
  const accuracy = (file: string) => {
    const held = (
      JSON.parse(readFileSync(join(import.meta.dir, file), "utf8")) as {
        cases: { utterance: string; stack: string; accept: string[] }[];
      }
    ).cases;
    const tops = held.map((h) =>
      scoreWorkTypes(c, h.utterance, h.stack)
        .slice(0, 2)
        .map((s) => s.id),
    );
    return {
      top1: mean(held.map((h, i) => (h.accept.includes(tops[i]?.[0] ?? "") ? 1 : 0))),
      top2: mean(held.map((h, i) => (tops[i]?.some((t) => h.accept.includes(t)) ? 1 : 0))),
    };
  };

  test("heldout.json (its failures were fixed, so it is a regression check now)", () => {
    expect(accuracy("heldout.json").top1).toBeGreaterThanOrEqual(0.9);
  });

  test("heldout2.json (its failures were fixed in round 3, so it is a regression check now)", () => {
    expect(accuracy("heldout2.json").top1).toBeGreaterThanOrEqual(0.9);
  });

  test("heldout3.json (untouched; cues alone, before the extraction model's fallback)", () => {
    expect(accuracy("heldout3.json").top1).toBeGreaterThanOrEqual(0.6);
  });
});
