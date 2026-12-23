import { describe, expect, test } from "bun:test";
import { containsSequence, contentStems, fold, numbersIn, spokenNumbers, stem, stems } from "../src/text.ts";

describe("text", () => {
  test("stemming makes spoken variants meet", () => {
    expect(stem("shadows")).toBe(stem("shadow"));
    expect(stem("baked")).toBe(stem("bake"));
    expect(stem("baking")).toBe(stem("bake"));
    expect(stem("dropped")).toBe(stem("drop"));
    expect(stem("bodies")).toBe("body");
    expect(stem("glass")).toBe("glass");
  });

  test("fold strips accents and punctuation but keeps file names", () => {
    expect(fold("Café — “glow”, src/App.tsx!")).toBe("cafe glow src/app.tsx");
  });

  test("phrase containment works on stems", () => {
    expect(
      containsSequence(stems("all the light bouncing off the walls"), stems("light bounces off the walls")),
    ).toBe(true);
    expect(containsSequence(stems("light off"), stems("light bounces off"))).toBe(false);
  });

  test("content stems drop filler", () => {
    expect(contentStems("um so I want like a really big forest")).toEqual(["big", "forest"]);
  });

  test("numbers, written and spoken", () => {
    expect(numbersIn("target 55 fps, 1,000 trees and 2.5s")).toEqual(["55", "1000", "2.5"]);
    expect(spokenNumbers("sixty frames and four loops")).toEqual(["60", "4"]);
  });
});

test("the 3 of 3D is not a number anyone said", () => {
  expect(numbersIn("a 3D scene at 60fps")).toEqual(["60"]);
});
