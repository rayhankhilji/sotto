import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import {
  buildModelV4,
  contrast,
  flatten,
  generate,
  loadV4,
  OUTPUTS,
  over,
  parseColor,
  parseSpring,
  renderCssV4,
  renderSwiftV4,
  resolve,
  SPACE_SCALE,
  springLinear,
  springSettle,
  springStep,
} from "./build.ts";

describe("tokens v4 (DIRECTION-v4)", () => {
  const v4 = loadV4();
  const c = (name: string) => {
    const x = v4.colors.find((r) => r.role === name);
    if (!x) throw new Error(`no colour role ${name}`);
    return x;
  };
  const WHITE = { r: 255, g: 255, b: 255, a: 1 };

  test("committed outputs are in sync with the token files (run `bun design/build.ts` if this fails)", () => {
    const out = generate();
    expect(readFileSync(OUTPUTS.v4Swift, "utf8")).toBe(out.v4Swift);
    expect(readFileSync(OUTPUTS.v4Css, "utf8")).toBe(out.v4Css);
  });

  test("the generated Swift is plain Swift: no SwiftUI, AppKit or Foundation import", () => {
    const swift = renderSwiftV4(v4);
    expect(swift).not.toMatch(/^import /m);
    expect(swift).toContain("public enum Tokens {");
    expect(swift).toContain("public static let bgBase = ColorPair(");
    expect(swift).toContain(
      "public static let headline = TextStyle(face: .display, size: 20, lineHeight: 26, weight: 500)",
    );
    expect(swift).toContain("public static let pt48: Double = 48");
    expect(swift).toContain("public static let md: Double = 14");
    expect(swift).toContain("public static let sidebarWidth: Double = 208");
    expect(swift).toContain("public static let morph = SpringParams(duration: 0.42, bounce: 0.12)");
  });

  test("dark surfaces are the measured greys and climb base < panel < raised < control < selected", () => {
    const hex = (r: string) => c(r).dark.r;
    expect([hex("bgBase"), hex("bgPanel"), hex("bgRaised"), hex("bgControl"), hex("bgSelected")]).toEqual([
      0x0f, 0x14, 0x1e, 0x20, 0x27,
    ]);
    for (const r of ["bgBase", "bgPanel", "bgRaised", "bgControl", "bgSelected", "line", "textPrimary"]) {
      const { r: red, g, b } = c(r).dark;
      expect({ r, neutral: red === g && g === b }).toEqual({ r, neutral: true });
    }
  });

  for (const mode of ["light", "dark"] as const) {
    test(`${mode}: primary, secondary and tertiary text read at 4.5:1 on panel and raised`, () => {
      for (const bg of ["bgPanel", "bgRaised", ...(mode === "dark" ? ["bgBase"] : [])])
        for (const fg of ["textPrimary", "textSecondary", "textTertiary"]) {
          const ok = contrast(c(fg)[mode], c(bg)[mode]) >= 4.5;
          expect({ mode, fg, bg, ok }).toEqual({ mode, fg, bg, ok: true });
        }
    });
  }

  test("the accent carries white text at 4.5:1 and its focus ring reads at 3:1 on the panel", () => {
    expect(contrast(WHITE, v4.accent.value)).toBeGreaterThanOrEqual(4.5);
    expect(contrast(c("onAccent").dark, c("accent").dark)).toBeGreaterThanOrEqual(4.5);
    expect(contrast(c("accent").dark, c("bgPanel").dark)).toBeGreaterThanOrEqual(3);
    expect(contrast(c("accent").light, c("bgPanel").light)).toBeGreaterThanOrEqual(3);
  });

  test("radii are concentric with the spacing scale", () => {
    const r = Object.fromEntries(v4.radius.map((x) => [x.name, x.value]));
    expect(r).toEqual({ xs: 6, sm: 10, md: 14, lg: 20, capsule: 999 });
    expect((r.lg ?? 0) - 6).toBe(r.md ?? -1);
    expect((r.md ?? 0) - 4).toBe(r.sm ?? -1);
    for (const inset of [6, 4]) expect(SPACE_SCALE).toContain(inset as (typeof SPACE_SCALE)[number]);
  });

  test("the type scale is v4 §5, SF Pro Text below 20 and Display from 20", () => {
    expect(
      v4.type
        .filter((t) => !t.name.startsWith("overlay"))
        .map((t) => [t.name, t.style.size, t.style.lineHeight, t.style.weight]),
    ).toEqual([
      ["headline", 20, 26, 500],
      ["value", 24, 28, 400],
      ["title", 15, 20, 500],
      ["body", 14, 20, 400],
      ["label", 13, 18, 400],
      ["meta", 12, 16, 400],
      ["caption", 11, 14, 500],
      ["code", 12, 18, 400],
      ["display", 26, 32, 600],
    ]);
  });

  test("layout gaps that v4 names as spacing sit on the 4 pt scale", () => {
    const l = Object.fromEntries(v4.layout.map((x) => [x.name, x.value]));
    for (const k of [
      "sidebarPadding",
      "panelInset",
      "panelPaddingTop",
      "sectionGap",
      "cardPaddingStat",
      "cardPaddingList",
      "cardPaddingSmall",
      "wellInset",
      "historyRowY",
      "historyRowX",
      "agentOverlap",
      "agentRing",
    ])
      expect({ k, on: SPACE_SCALE.includes(l[k] as (typeof SPACE_SCALE)[number]) }).toEqual({ k, on: true });
    // v4 §4: 36 is the one measured exception (reference ~37), still on the 4 pt grid.
    expect((l.panelPaddingX ?? 1) % 4).toBe(0);
  });

  test("no glow, bloom, aura, agent tint or display font survives in v4", () => {
    const json = readFileSync(join(import.meta.dir, "tokens.json"), "utf8");
    expect(json).not.toMatch(/"(glow|bloom|aura|agent|window)"\s*:/);
    expect(json).not.toContain("Syne");
    expect(v4.meter.map((m) => m.role)).not.toContain("glow");
    expect(v4.duration.map((d) => d.name)).not.toContain("countUp");
    expect(v4.duration.map((d) => d.name)).not.toContain("fly");
  });

  test("window springs settle inside 450 ms, overlay and onboarding springs inside 600 ms (v4 §9, MOTION.md §1)", () => {
    const overlay = ["morph", "meter", "swing", "step"];
    for (const s of v4.spring) {
      const bound = overlay.includes(s.name) ? 600 : 450;
      expect({ s: s.name, ok: springSettle(s.spring) * 1000 <= bound }).toEqual({ s: s.name, ok: true });
    }
  });

  test("danger and success read at 4.5:1 on panel and raised; ColorPair has a public init", () => {
    for (const mode of ["light", "dark"] as const)
      for (const fg of ["danger", "success"])
        for (const bg of ["bgPanel", "bgRaised"])
          expect({ mode, fg, bg, ok: contrast(c(fg)[mode], c(bg)[mode]) >= 4.5 }).toEqual({
            mode,
            fg,
            bg,
            ok: true,
          });
    expect(renderSwiftV4(v4)).toContain("public init(light: RGBA, dark: RGBA)");
  });

  test("the overlay's radii sit on the v4 scale", () => {
    const o = (r: string) => v4.overlay.find((x) => x.role === r);
    expect(o("cardRadius")).toMatchObject({ kind: "dimension", value: 20 });
    expect(o("rowRadius")).toMatchObject({ kind: "dimension", value: 10 });
  });

  test("rejects an off-scale spacing token and a Display style below 20 pt", () => {
    const json = JSON.parse(readFileSync(join(import.meta.dir, "tokens.json"), "utf8"));
    json.space["10"] = { $value: { value: 10, unit: "px" } };
    expect(() => buildModelV4(json)).toThrow("space must be exactly");
    const json2 = JSON.parse(readFileSync(join(import.meta.dir, "tokens.json"), "utf8"));
    json2.type.headline.$value.fontSize.value = 18;
    expect(() => buildModelV4(json2)).toThrow("SF Pro Text below 20");
  });
});

describe("springs", () => {
  const pop = parseSpring({ duration: 0.3, bounce: 0.32, fallback: [0.34, 1.56, 0.64, 1] }, "pop");

  test("duration/bounce maps to SwiftUI's response/dampingFraction", () => {
    expect(pop.response).toBe(0.3);
    expect(pop.dampingFraction).toBeCloseTo(0.68, 10);
  });

  test("step response starts at rest, overshoots when underdamped and ends at 1", () => {
    const steps = springStep(pop);
    expect(steps[0]?.x).toBe(0);
    const peak = Math.max(...steps.map((p) => p.x));
    // Underdamped overshoot is exp(-pi * z / sqrt(1 - z^2)): 5.4% for z = 0.68.
    expect(peak).toBeCloseTo(1 + Math.exp((-Math.PI * 0.68) / Math.sqrt(1 - 0.68 ** 2)), 2);
    expect(steps[steps.length - 1]?.x).toBeCloseTo(1, 2);
  });

  test("critically damped springs never overshoot", () => {
    const crit = parseSpring({ duration: 0.3, bounce: 0, fallback: [0.2, 0, 0, 1] }, "c");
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
    expect(() => parseSpring({ duration: 0, bounce: 0.5, fallback: [0, 0, 1, 1] }, "s")).toThrow("duration");
    expect(() => parseSpring({ duration: 0.3, bounce: 1.4, fallback: [0, 0, 1, 1] }, "s")).toThrow("bounce");
    expect(() => parseSpring({ duration: 0.3, bounce: 0.1 }, "s")).toThrow("fallback");
  });
});

describe("parser", () => {
  test("colour roles must exist in both modes", () => {
    const json = JSON.parse(readFileSync(join(import.meta.dir, "tokens.json"), "utf8"));
    delete json.color.dark.danger;
    expect(() => buildModelV4(json)).toThrow("color.dark.danger");
  });

  test("css: light on :root, dark by data-theme, durations collapse under Reduce Motion", () => {
    const css = renderCssV4(loadV4());
    expect(css).toContain("--bg-panel: #ffffff;");
    expect(css).toContain(':root[data-theme="dark"] {');
    expect(css).toContain("--bg-panel: #141414;");
    expect(css).toContain("--duration-slow: 0ms;");
  });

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

  test("parses 8-digit hex alpha and composites it", () => {
    const tint = parseColor("#FFD43D80", "t");
    expect(tint.a).toBeCloseTo(0.502, 3);
    expect(over(tint, { r: 0, g: 0, b: 0, a: 1 }).r).toBe(128);
    expect(() => parseColor("yellow", "t")).toThrow("#RRGGBB");
  });
});
