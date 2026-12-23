import { describe, expect, test } from "bun:test";
import { builtinLexicons } from "../src/builtin.ts";
import { retrieve, stackKey } from "../src/retrieve.ts";
import { pack, repo, session } from "./helpers.ts";

const lexicons = builtinLexicons();
const ids = (xs: { entry: { id: string } }[]) => xs.map((c) => c.entry.id);

describe("retrieve", () => {
  test("finds the term behind plain words", () => {
    const got = retrieve(
      "I want the sunlight bouncing off the walls so it lights up the dark corner",
      pack(),
      lexicons,
    );
    expect(ids(got)).toContain("graphics/global-illumination");
    expect(got.find((c) => c.entry.id === "graphics/global-illumination")?.via).toBe("utterance");
  });

  test("matches across word forms and small gaps", () => {
    const got = retrieve("can we bake all of the lighting ahead of time", pack(), lexicons);
    expect(ids(got)).toContain("graphics/baked-lighting");
  });

  test("offline-first for one user is not CRDT sync; concurrent edits are", () => {
    const has = (u: string) => ids(retrieve(u, pack(), lexicons)).includes("backend/crdt-sync");
    expect(
      has(
        "the notes app should work offline, save notes locally and sync when you're back online, and show a little banner when you're offline",
      ),
    ).toBe(false);
    expect(has("make it work offline and sync later")).toBe(false);
    expect(has("merge changes from two devices without losing either")).toBe(true);
  });

  test("returns nothing for an utterance with no field vocabulary", () => {
    expect(retrieve("rename the variable to count", pack(), lexicons)).toEqual([]);
  });

  test("stack hints lift terms that apply to this repo", () => {
    const plain = retrieve("the pixel art looks blurry", pack(), lexicons);
    const phaser = retrieve("the pixel art looks blurry", pack({ repo: repo(["phaser", "vite"]) }), lexicons);
    const score = (xs: typeof plain) => xs.find((c) => c.entry.id === "graphics/pixel-perfect")?.score ?? 0;
    expect(score(phaser)).toBeGreaterThan(score(plain));
  });

  test("context hits count, but less than the user's own words", () => {
    const ctx = pack({ session: session(["assistant", "I added shadow maps to the sun light."]) });
    const got = retrieve("make them softer", ctx, lexicons);
    const hit = got.find((c) => c.entry.id === "graphics/shadow-mapping");
    expect(hit?.via).toBe("context");
    const direct = retrieve("the shadow maps should be softer", pack(), lexicons);
    expect(hit?.score ?? 0).toBeLessThan(
      direct.find((c) => c.entry.id === "graphics/shadow-mapping")?.score ?? 0,
    );
  });

  test("is deterministic and capped", () => {
    const u =
      "particles sparks smoke glow bloom fog haze sky shadows reflections on the floor jagged edges pixel art";
    const a = retrieve(u, pack(), lexicons);
    expect(a.length).toBeLessThanOrEqual(10);
    expect(ids(retrieve(u, pack(), lexicons))).toEqual(ids(a));
  });

  test("stack names normalise", () => {
    expect(stackKey("three.js")).toBe(stackKey("threejs"));
    expect(stackKey("@react-three/fiber")).toBe(stackKey("react-three-fiber"));
    expect(stackKey("Next.js")).toBe("next");
  });
});
