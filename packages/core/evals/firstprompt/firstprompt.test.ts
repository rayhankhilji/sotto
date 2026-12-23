/**
 * The first-prompt set stays well formed and its scorer counts what it claims to. Live runs are in live.ts.
 */
import { describe, expect, test } from "bun:test";
import { fold, hits, loadCases, rawRun, scorePrompt, stageFailures, summarize, tripped } from "./score";

const cases = loadCases();

const DUNE =
  "make a dune style desert scene in blender. theres a guy in a long hooded cape standing on top of a sand dune looking out at a huge abandoned sci fi city in the distance. i want it to look like a AAA game, really cinematic and epic, not cartoony or low poly. the sand should look real with those little lines the wind makes, and the air should feel hot and hazy with the sun glowing through the dust. his cape should be blowing in the wind. maybe some old flags and junk half buried in the sand. then do a slow dramatic camera move around him like a shot from a movie";

describe("the first-prompt set", () => {
  test("has enough cases across the fields, split about 2:1", () => {
    expect(cases.length).toBeGreaterThanOrEqual(24);
    const ids = cases.map((c) => c.id);
    expect(new Set(ids).size).toBe(ids.length);
    const blender = cases.filter((c) => c.field.startsWith("Blender"));
    expect(blender.length).toBeGreaterThanOrEqual(4);
    for (const area of ["environment", "character", "product shot", "animation"])
      expect(blender.some((c) => c.field.includes(area))).toBe(true);
    for (const prefix of [
      "game feel",
      "game visuals",
      "web 3D",
      "motion",
      "audio",
      "video",
      "iOS",
      "data vis",
      "brand",
      "backend",
      "ML",
      "writing",
    ])
      expect(cases.some((c) => c.field.startsWith(prefix) || c.field.includes(prefix))).toBe(true);
    const dev = cases.filter((c) => c.split === "dev").length;
    const held = cases.filter((c) => c.split === "heldout").length;
    expect(dev + held).toBe(cases.length);
    expect(dev / held).toBeGreaterThan(1.5);
    expect(dev / held).toBeLessThan(2.5);
  });

  test("keeps the Dune case verbatim", () => {
    expect(cases.find((c) => c.id === "blender-dune-scene")?.typed).toBe(DUNE);
  });

  test("every case has a typed and a spoken form, spoken as speech-to-text writes it", () => {
    for (const c of cases) {
      expect(c.typed.length).toBeGreaterThan(60);
      expect(c.spoken).toBe(c.spoken.toLowerCase());
      expect(c.spoken).not.toBe(c.typed);
      expect(/\b(like|um)\b/.test(c.spoken)).toBe(true);
      expect(c.target.agent.length).toBeGreaterThan(0);
      expect(c.target.harness.length).toBeGreaterThan(0);
    }
    // Most spoken forms carry a self-correction.
    const corrected = cases.filter((c) => /\b(no|actually|i mean|or wait|well)\b/.test(c.spoken)).length;
    expect(corrected).toBeGreaterThanOrEqual(cases.length - 4);
  });

  test("expectations are well formed: weighted any-of groups of plain words", () => {
    for (const c of cases) {
      expect(c.mustHit.length).toBeGreaterThanOrEqual(7);
      expect(c.mustKeep.length).toBeGreaterThanOrEqual(4);
      expect(c.mustNotInvent.length).toBeGreaterThanOrEqual(2);
      for (const g of [...c.mustHit, ...c.mustKeep, ...c.mustNotInvent]) {
        expect(g.any.length).toBeGreaterThan(0);
        for (const s of g.any) expect(/^[a-z0-9 .+&:'/_-]+\*?$/.test(s)).toBe(true);
      }
      for (const g of c.mustHit) expect([1, 2, 3]).toContain(g.weight ?? 1);
    }
  });

  test("the typed request carries its own facts and trips none of its inventions", () => {
    for (const c of cases) {
      const s = scorePrompt(c, "typed", c.typed);
      expect({ id: c.id, dropped: s.dropped }).toEqual({ id: c.id, dropped: [] });
      expect({ id: c.id, invented: s.invented }).toEqual({ id: c.id, invented: [] });
    }
  });

  test("a raw first prompt names little of the craft", () => {
    const raw = summarize(rawRun(cases), cases).summary;
    expect(raw.n).toBe(cases.length * 2);
    expect(raw.coverage).toBeLessThan(0.25);
  });
});

describe("matching", () => {
  test("folds case, accents and punctuation", () => {
    expect(fold("Cloth-Sim, AgX & God Rays!")).toBe("cloth sim agx and god rays");
    expect(fold("café n+1")).toBe("cafe n 1");
  });

  test("is word-boundary safe", () => {
    const g = (any: string[]) => ({ label: "x", any });
    expect(hits(fold("the interior lights"), g(["ior"]))).toBe(false);
    expect(hits(fold("set IOR to 1.45"), g(["ior"]))).toBe(true);
    expect(hits(fold("a scattered field"), g(["scatter"]))).toBe(false);
    expect(hits(fold("a scattered field"), g(["scatter*"]))).toBe(true);
    expect(hits(fold("unscattered"), g(["scatter*"]))).toBe(false);
    expect(hits(fold("use EEVEE Next"), g(["eevee"]))).toBe(true);
    expect(hits(fold("god-rays through dust"), g(["god rays"]))).toBe(true);
    expect(hits(fold("a lens flare"), g(["lens"]))).toBe(true);
    expect(hits(fold("a lenses list"), g(["lens"]))).toBe(false);
  });

  test("a negated mention is not an invention", () => {
    const g = { label: "worm", any: ["sandworm*"] };
    expect(tripped("No sandworms in frame.", g)).toBe(false);
    expect(tripped("Don't add sandworms.", g)).toBe(false);
    expect(tripped("A sandworm breaches behind him.", g)).toBe(true);
    expect(tripped("Do not build multiplayer, save systems or sandworm riding.", g)).toBe(false);
    expect(tripped("Sandworms are out of scope.", g)).toBe(false);
    expect(tripped("No crowd. A sandworm breaches.", g)).toBe(true);
  });

  test("coverage is weighted recall", () => {
    const c = cases.find((x) => x.id === "blender-dune-scene");
    if (!c) throw new Error("missing");
    const none = scorePrompt(c, "typed", "make a scene");
    expect(none.coverage).toBe(0);
    const total = c.mustHit.reduce((a, g) => a + (g.weight ?? 1), 0);
    const one = scorePrompt(c, "typed", "Use a cloth simulation for the cape.");
    expect(one.coverage).toBeCloseTo(3 / total, 6);
    expect(one.hit).toEqual(["cloth simulation"]);
  });

  test("a fact said then corrected away still counts as an invention, and per-variant facts apply to one form", () => {
    const c = cases.find((x) => x.id === "backend-double-charge");
    if (!c) throw new Error("missing");
    expect(scorePrompt(c, "spoken", "It happened 3 times last week. Never again.").invented).toContain(
      "3 times (corrected)",
    );
    const p = cases.find((x) => x.id === "blender-product-shot");
    if (!p) throw new Error("missing");
    expect(scorePrompt(p, "typed", p.typed).dropped).toEqual([]);
    expect(scorePrompt(p, "spoken", p.typed).dropped).toContain("fabric not leather");
  });
});

describe("outcome-led checks", () => {
  const worms = loadCases("stages").find((c) => c.id === "game-desert-worms@greenfield");
  const established = loadCases("stages").find((c) => c.id === "game-desert-worms@established");
  if (!worms || !established) throw new Error("stage cases missing");

  test("the raw words limit nothing, add no numbers and choose no stack", () => {
    const s = scorePrompt(worms, "typed", worms.typed);
    expect(s.scopeLimits).toEqual([]);
    expect(s.addedNumbers).toEqual([]);
    expect(s.addedTech).toEqual([]);
    expect(s.ratio).toBe(1);
    expect(stageFailures(worms, worms.typed)).toEqual([]);
  });

  test("a plan-first or slice instruction is a scope limit, and an unsaid stack fails a greenfield prompt", () => {
    const p = `${worms.typed}\n\nWrite PLAN.md first, then build milestone 1 only and stop. Use three.js with Vite at 60 fps.`;
    const s = scorePrompt(worms, "typed", p);
    expect(s.scopeLimits).toEqual(expect.arrayContaining(["plan md", "milestone*"]));
    expect(s.addedNumbers).toEqual(["1", "60"]);
    expect(s.addedTech).toEqual(expect.arrayContaining(["three js", "vite", "fps"]));
    expect(stageFailures(worms, p)).toEqual([
      "limits scope or stops partway",
      "chooses a stack nobody named",
    ]);
  });

  test("technique on greenfield is allowed; numbers from the context are not additions", () => {
    const p = `${worms.typed}\n\nPut the wind ripples in the sand shader and give the cape follow-through.`;
    expect(stageFailures(worms, p)).toEqual([]);
    const e = `${established.typed}\n\nExtend \`src/player/PlayerController.ts\` and \`src/world/Terrain.ts\`; run \`bun run test\`.`;
    expect(scorePrompt(established, "typed", e).addedNumbers).toEqual([]);
    expect(stageFailures(established, e)).toEqual([]);
  });
});
