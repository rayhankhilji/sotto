import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import {
  buildModel,
  contrast,
  flatten,
  generate,
  OUTPUTS,
  over,
  parseColor,
  parseSpring,
  renderCss,
  renderSwift,
  resolve,
  springLinear,
  springSettle,
  springStep,
} from "./build.ts";

const json: unknown = JSON.parse(readFileSync(join(import.meta.dir, "tokens.json"), "utf8"));
const model = buildModel(json);
const role = (name: string) => {
  const c = model.colors.find((x) => x.role === name);
  if (!c) throw new Error(`no colour role ${name}`);
  return c;
};

describe("tokens", () => {
  test("committed outputs match tokens.json (run `bun design/build.ts` if this fails)", () => {
    const out = generate();
    expect(readFileSync(OUTPUTS.css, "utf8")).toBe(out.css);
    expect(readFileSync(OUTPUTS.swift, "utf8")).toBe(out.swift);
  });

  const surfaces = ["bg", "surface", "surfaceRaised", "surfaceSunken"];
  for (const mode of ["light", "dark"] as const) {
    test(`${mode}: every text role reads at 4.5:1 on every surface`, () => {
      for (const bg of surfaces) {
        for (const fg of ["text", "textSecondary", "textTertiary", "textSpoken", "success", "danger"]) {
          const ratio = contrast(role(fg)[mode], role(bg)[mode]);
          expect({ fg, bg, ok: ratio >= 4.5 }).toEqual({ fg, bg, ok: true });
        }
      }
    });

    test(`${mode}: added terms, buttons and focus are legible`, () => {
      const termBg = over(role("signalTint")[mode], role("surface")[mode]);
      expect(contrast(role("signalText")[mode], termBg)).toBeGreaterThanOrEqual(4.5);
      expect(contrast(role("onPrimary")[mode], role("primary")[mode])).toBeGreaterThanOrEqual(4.5);
      expect(contrast(role("focus")[mode], role("bg")[mode])).toBeGreaterThanOrEqual(3);
      expect(contrast(role("signalStrong")[mode], role("surface")[mode])).toBeGreaterThanOrEqual(3);
    });
  }

  test("the instrument is legible on its own surface, over a white or a black desktop", () => {
    const inst = (name: string) => {
      const c = model.instrument.find((x) => x.role === name);
      if (!c) throw new Error(`no instrument role ${name}`);
      return c.value;
    };
    for (const desktop of [parseColor("#FFFFFF", "w"), parseColor("#000000", "b")]) {
      const ground = over(inst("surface"), desktop);
      for (const fg of ["ink", "inkStrong", "inkBody", "inkSecondary", "inkTertiary", "danger"]) {
        const ok = contrast(inst(fg), ground) >= 4.5;
        expect({ fg, ok }).toEqual({ fg, ok: true });
      }
      expect(contrast(inst("onInk"), over(inst("ink"), ground))).toBeGreaterThanOrEqual(4.5);
    }
  });

  test("every spring comes to rest inside the 500 ms settle bound", () => {
    const settle = model.duration.find((d) => d.name === "settle");
    expect(settle?.ms).toBe(500);
    expect(model.spring.map((s) => s.name)).toEqual(["pop", "snappy", "morph", "appear", "settle"]);
    for (const s of model.spring) expect(springSettle(s.spring) * 1000).toBeLessThanOrEqual(500);
  });

  test("v3 appear overshoots visibly; settle barely does", () => {
    const peak = (n: string) => {
      const s = model.spring.find((x) => x.name === n);
      if (!s) throw new Error(n);
      return Math.max(...springStep(s.spring).map((p) => p.x));
    };
    expect(peak("appear")).toBeGreaterThan(1.03);
    expect(peak("settle")).toBeLessThan(1.01);
  });

  test("fixed durations stay inside the settle bound", () => {
    for (const d of model.duration) expect(d.ms).toBeLessThanOrEqual(500);
  });

  test("the v3 overlay text reads at 4.5:1 on black and on raised", () => {
    const get = (role: string) => {
      const o = model.overlay.find((x) => x.role === role);
      if (o?.kind !== "color") throw new Error(role);
      return o.value;
    };
    for (const bg of ["surface", "raised"])
      for (const fg of ["text", "textTranscript", "textSecondary", "accent"])
        expect(contrast(get(fg), get(bg))).toBeGreaterThanOrEqual(4.5);
    expect(contrast(get("onPrimary"), get("primary"))).toBeGreaterThanOrEqual(4.5);
    expect(contrast(get("keycapOnPrimaryText"), get("keycapOnPrimary"))).toBeGreaterThanOrEqual(3);
    const rim = model.overlay.find((x) => x.role === "rim");
    expect(rim?.kind === "gradient" && rim.value.length).toBe(4);
  });

  test("v3 overlay reaches css and swift", () => {
    const css = renderCss(model);
    const swift = renderSwift(model);
    expect(css).toContain("--overlay-surface: #000000;");
    expect(css).toContain("--overlay-rim: #f58bd9, #a88cff, #79d2f2, #f4e8b8, #f58bd9;");
    expect(css).toContain("--overlay-blur-in-radius: 10px;");
    expect(swift).toContain("public enum Overlay {");
    expect(swift).toContain("public static let rim: [RGBA] = [");
    expect(swift).toContain("public static let blurIn = BlurParams(radius: 10, opacity: 0, scale: 0.97)");
    expect(swift).toContain("public static var appear: Animation { Params.appear.animation }");
  });
});

describe("springs", () => {
  const pop = parseSpring({ response: 0.3, dampingFraction: 0.68, fallback: [0.34, 1.56, 0.64, 1] }, "pop");

  test("step response starts at rest, overshoots when underdamped and ends at 1", () => {
    const steps = springStep(pop);
    expect(steps[0]?.x).toBe(0);
    const peak = Math.max(...steps.map((p) => p.x));
    // Underdamped overshoot is exp(-pi * z / sqrt(1 - z^2)): 5.4% for z = 0.68.
    expect(peak).toBeCloseTo(1 + Math.exp((-Math.PI * 0.68) / Math.sqrt(1 - 0.68 ** 2)), 2);
    expect(steps[steps.length - 1]?.x).toBeCloseTo(1, 2);
  });

  test("critically damped springs never overshoot", () => {
    const crit = parseSpring({ response: 0.3, dampingFraction: 1, fallback: [0.2, 0, 0, 1] }, "c");
    expect(Math.max(...springStep(crit).map((p) => p.x))).toBeLessThanOrEqual(1);
  });

  test("linear() traces the spring from 0 to 1 over its settle time", () => {
    const { easing, ms } = springLinear(pop);
    expect(easing.startsWith("linear(0, ")).toBe(true);
    expect(easing.endsWith(", 1)")).toBe(true);
    expect(easing).toContain("1.05");
    expect(ms).toBeGreaterThan(300);
    expect(ms).toBeLessThan(700);
  });

  test("rejects springs SwiftUI would not accept", () => {
    expect(() => parseSpring({ response: 0, dampingFraction: 0.5, fallback: [0, 0, 1, 1] }, "s")).toThrow(
      "response",
    );
    expect(() => parseSpring({ response: 0.3, dampingFraction: 1.4, fallback: [0, 0, 1, 1] }, "s")).toThrow(
      "dampingFraction",
    );
    expect(() => parseSpring({ response: 0.3, dampingFraction: 0.7 }, "s")).toThrow("fallback");
  });

  test("css carries the spring, its duration, a bezier fallback and the instrument colours", () => {
    const css = renderCss(model);
    expect(css).toContain("--spring-pop: linear(\n    0,\n");
    expect(css).toMatch(/--spring-morph-duration: \d+ms;/);
    expect(css).toContain("@supports not (transition-timing-function: linear(0, 1))");
    expect(css).toContain("--spring-pop: cubic-bezier(0.34, 1.56, 0.64, 1);");
    expect(css).toContain("--ease-out: cubic-bezier(0.22, 1, 0.36, 1);");
    expect(css).toContain("--instrument-surface: rgb(15 16 19 / 0.969);");
  });

  test("swift exposes SottoTokens.Spring.pop as a SwiftUI Animation and Instrument colours", () => {
    const swift = renderSwift(model);
    expect(swift).toContain("public static let pop = SpringParams(response: 0.3, dampingFraction: 0.68)");
    expect(swift).toContain("public static var pop: Animation { Params.pop.animation }");
    expect(swift).toContain(".spring(response: response, dampingFraction: dampingFraction)");
    expect(swift).toContain("public enum Instrument {");
    expect(swift).toContain("public static let inkTertiary = RGBA(1, 1, 1, 0.451)");
  });
});

describe("parser", () => {
  test("inherits $type from groups and resolves nested aliases", () => {
    const tree = {
      p: { $type: "color", a: { $value: "#112233" }, b: { $value: "{p.a}" } },
      c: { $type: "color", x: { $value: "{p.b}" } },
    };
    const resolved = resolve(flatten(tree));
    expect(resolved.find((t) => t.path.join(".") === "c.x")?.value).toBe("#112233");
  });

  test("rejects unknown aliases and cycles with the token path", () => {
    expect(() => resolve(flatten({ $type: "color", a: { $value: "{nope}" } }))).toThrow(
      "unknown alias {nope}",
    );
    expect(() => resolve(flatten({ $type: "color", a: { $value: "{b}" }, b: { $value: "{a}" } }))).toThrow(
      "alias cycle",
    );
  });

  test("colour roles must exist in both modes", () => {
    const tree = { color: { $type: "color", light: { bg: { $value: "#FFFFFF" } }, dark: {} } };
    expect(() => buildModel(tree)).toThrow("color.dark.bg");
  });

  test("parses 8-digit hex alpha and composites it", () => {
    const tint = parseColor("#FFD43D80", "t");
    expect(tint.a).toBeCloseTo(0.502, 3);
    expect(over(tint, { r: 0, g: 0, b: 0, a: 1 }).r).toBe(128);
    expect(() => parseColor("yellow", "t")).toThrow("#RRGGBB");
  });

  test("css: light by default, dark by media query and by data-theme", () => {
    const css = renderCss(model);
    expect(css).toContain("--color-bg: #f7f7f6;");
    expect(css).toContain('@media (prefers-color-scheme: dark) {\n  :root:not([data-theme="light"]) {');
    expect(css).toContain(':root[data-theme="dark"] {');
    expect(css).toContain("--duration-slow: 0ms;");
  });
});
