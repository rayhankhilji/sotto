import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { springStep } from "../../build.ts";
import { DATA_FILE, renderData } from "./sync.ts";

await import("./motion.js");
interface SpringLike {
  value: number;
  velocity: number;
  target: number;
  to(target: number): SpringLike;
  step(dt: number): number;
}
interface Motion {
  Spring: new (v: number, p: { response: number; dampingFraction: number }) => SpringLike;
  bezier: (x1: number, y1: number, x2: number, y2: number) => (p: number) => number;
  cleanDictation: (text: string) => string;
  speechEnvelope: (
    utterance: string,
    opts?: { rate?: number },
  ) => { samples: Float32Array; wordEnds: number[]; words: string[]; duration: number };
  verbatimRanges: (said: string, prompt: string, min?: number) => [number, number][];
}
const M = (globalThis as unknown as { SottoMotion: Motion }).SottoMotion;

describe("prototype motion", () => {
  test("data.generated.js is current (run `bun design/app/prototype/sync.ts` if this fails)", () => {
    expect(readFileSync(DATA_FILE, "utf8")).toBe(renderData());
  });

  test("the JS spring follows the SwiftUI step response the tokens describe", () => {
    const params = {
      duration: 0.42,
      bounce: 0.12,
      response: 0.42,
      dampingFraction: 0.88,
      fallback: [0, 0, 1, 1] as [number, number, number, number],
    };
    const exact = springStep(params, 1 / 60);
    const s = new M.Spring(0, params).to(1);
    for (let i = 1; i < exact.length; i++) {
      s.step(1 / 60);
      expect(Math.abs(s.value - (exact[i]?.x ?? 1))).toBeLessThan(0.01);
    }
  });

  test("retargeting mid-flight keeps position and velocity (interruptible)", () => {
    const s = new M.Spring(0, { response: 0.3, dampingFraction: 0.68 }).to(100);
    for (let i = 0; i < 6; i++) s.step(1 / 60);
    const { value, velocity } = s;
    s.to(-50);
    expect(s.value).toBe(value);
    expect(s.velocity).toBe(velocity);
    for (let i = 0; i < 120; i++) s.step(1 / 60);
    expect(s.value).toBeCloseTo(-50, 1);
  });

  test("bezier matches its end points and the overshooting pop fallback", () => {
    const pop = M.bezier(0.34, 1.56, 0.64, 1);
    expect(pop(0)).toBe(0);
    expect(pop(1)).toBe(1);
    expect(Math.max(...Array.from({ length: 50 }, (_, i) => pop(i / 50)))).toBeGreaterThan(1.05);
  });

  test("the dictation cleaner matches the Mac app's cases", () => {
    expect(M.cleanDictation("um so the meeting moved to Thursday")).toBe("So the meeting moved to Thursday");
    expect(M.cleanDictation("I think, uh, we should ship it")).toBe("I think, we should ship it");
    expect(M.cleanDictation("ship it um.")).toBe("Ship it.");
    expect(M.cleanDictation("  hello   world  ")).toBe("Hello world");
    expect(M.cleanDictation("Umbrella stands")).toBe("Umbrella stands");
    expect(M.cleanDictation("")).toBe("");
  });

  test("the speech envelope is deterministic, bounded and follows every word", () => {
    const a = M.speechEnvelope("ok so the jump feels bad, um, I keep missing it.");
    const b = M.speechEnvelope("ok so the jump feels bad, um, I keep missing it.");
    expect([...a.samples]).toEqual([...b.samples]);
    expect(Math.max(...a.samples)).toBeLessThanOrEqual(1);
    expect(Math.min(...a.samples)).toBeGreaterThanOrEqual(0);
    expect(a.wordEnds.length).toBe(a.words.length);
    expect(a.duration).toBeGreaterThan(a.wordEnds[a.wordEnds.length - 1] ?? 0);
  });

  test("verbatim ranges find the user's own runs of three or more words", () => {
    const said = "I want it snappy like Celeste, the jump feels floaty";
    const prompt = "Fix the jump so it feels snappy like Celeste. The jump feels floaty now.";
    const marked = M.verbatimRanges(said, prompt).map(([a, b]) => prompt.slice(a, b));
    expect(marked).toEqual(["snappy like Celeste. The jump feels floaty"]);
  });

  test("every prompt example keeps a verbatim run from its utterance", () => {
    const data = JSON.parse(readFileSync(join(import.meta.dir, "../../examples/examples.json"), "utf8")) as {
      kind: string;
      utterance: string;
      renders?: Record<string, { prompt: string }>;
    }[];
    for (const e of data.filter((x) => x.kind === "prompt")) {
      const prompt = e.renders?.["claude-code"]?.prompt ?? "";
      expect(M.verbatimRanges(e.utterance, prompt).length).toBeGreaterThan(0);
    }
  });
});
