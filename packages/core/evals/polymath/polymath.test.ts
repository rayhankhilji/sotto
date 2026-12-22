/**
 * The polymath eval set stays well formed: enough cases in every tier, rich packs that carry what a kickoff
 * brief draws on, and scoring helpers that count what they claim to. Live runs are in live.ts.
 */
import { describe, expect, test } from "bun:test";
import {
  contextFor,
  inventedNumbers,
  layLeft,
  loadPolymath,
  missing,
  mustKeep,
  percentile,
  termHits,
} from "./score";

const { cases, drafts } = loadPolymath();

interface Pack {
  repo?: { agentInstructions?: Record<string, string> };
  code?: unknown[];
  brief?: { gates?: unknown[] };
  github?: { pr?: { checks?: { failing?: unknown[] } } };
  session?: { recentTurns?: unknown[] };
}

describe("the polymath set", () => {
  test("covers every tier, many fields and typed drafts", () => {
    expect(cases.length).toBeGreaterThanOrEqual(24);
    const tiers = Object.groupBy(cases, (c) => c.tier);
    expect(tiers.quick?.length ?? 0).toBeGreaterThanOrEqual(3);
    expect(tiers.task?.length ?? 0).toBeGreaterThanOrEqual(10);
    expect(tiers.kickoff?.length ?? 0).toBeGreaterThanOrEqual(6);
    expect(new Set(cases.map((c) => c.field)).size).toBeGreaterThanOrEqual(12);
    expect(drafts.length).toBeGreaterThanOrEqual(8);
    expect(drafts.filter((d) => !d.worth).length).toBeGreaterThanOrEqual(2);
    const ids = [...cases.map((c) => c.id), ...drafts.map((d) => d.id)];
    expect(new Set(ids).size).toBe(ids.length);
  });

  test("every case names lay phrases it actually says and terms to look for", () => {
    for (const c of cases) {
      expect(c.terms.length).toBeGreaterThan(0);
      for (const lay of c.lay) expect(c.utterance.toLowerCase()).toContain(lay.toLowerCase());
    }
  });

  test("kickoffs with a project carry the rich pack a brief draws on", () => {
    const rich = cases.filter((c) => c.tier === "kickoff" && c.fixture);
    expect(rich.length).toBeGreaterThanOrEqual(4);
    let full = 0;
    let bare = 0;
    for (const c of rich) {
      const pack = contextFor(c) as Pack;
      expect(Object.keys(pack.repo?.agentInstructions ?? {}).length).toBeGreaterThan(0);
      expect(pack.code?.length ?? 0).toBeGreaterThan(0);
      const hasAll =
        (pack.brief?.gates?.length ?? 0) > 0 &&
        (pack.github?.pr?.checks?.failing?.length ?? 0) > 0 &&
        (pack.session?.recentTurns?.length ?? 0) > 0;
      if (hasAll) full++;
      // A local project with no remote, no session and no gatherer brief: the prompt must degrade, not invent.
      if (!pack.brief && !pack.github?.pr) bare++;
    }
    expect(full).toBeGreaterThanOrEqual(4);
    expect(bare).toBeGreaterThanOrEqual(1);
  });
});

describe("scoring", () => {
  test("names, numbers and paths are kept or reported missing", () => {
    const keep = mustKeep("set the debounce to 300 ms in src/search/box.ts and call it `useDebounced`");
    expect(keep).toEqual(expect.arrayContaining(["300", "src/search/box.ts", "useDebounced"]));
    expect(missing(keep, "Debounce `useDebounced` by 300 ms in `src/search/box.ts`.")).toEqual([]);
    expect(missing(keep, "Debounce the search box.")).toEqual(
      expect.arrayContaining(["300", "src/search/box.ts", "useDebounced"]),
    );
  });

  test("lay phrases left, terms hit and invented numbers are counted", () => {
    const c = { lay: ["super floaty"], terms: ["apex hang", "jump buffer"] };
    expect(layLeft(c, "The jump feels super floaty.")).toBe(1);
    expect(layLeft(c, "Cut the apex hang.")).toBe(0);
    expect(termHits(c, "Cut the apex hang and add a jump buffer.")).toBe(2);
    expect(inventedNumbers("Set fall gravity to 2.5x.", "the jump is floaty")).toEqual(["2.5x"]);
    expect(percentile([1, 2, 3], 50)).toBe(2);
  });
});
