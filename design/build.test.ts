import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import {
  buildModel,
  buildModelV4,
  contrast,
  flatten,
  generate,
  loadV4,
  OUTPUTS,
  over,
  parseColor,
  parseSpring,
  renderCss,
  renderSwift,
  renderSwiftV4,
  resolve,
  SPACE_SCALE,
  springLinear,
  springSettle,
  springStep,
} from "./build.ts";

const json: unknown = JSON.parse(
  readFileSync(join(import.meta.dir, "explorations/v3/tokens-v3.json"), "utf8"),
);
const model = buildModel(json);
const role = (name: string) => {
  const c = model.colors.find((x) => x.role === name);
  if (!c) throw new Error(`no colour role ${name}`);
  return c;
};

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
    expect(readFileSync(OUTPUTS.css, "utf8")).toBe(out.css);
    expect(readFileSync(OUTPUTS.swift, "utf8")).toBe(out.swift);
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
    expect(v4.type.map((t) => [t.name, t.style.size, t.style.lineHeight, t.style.weight])).toEqual([
      ["headline", 20, 26, 500],
      ["value", 24, 28, 400],
      ["title", 15, 20, 500],
      ["body", 14, 20, 400],
      ["label", 13, 18, 400],
      ["meta", 12, 16, 400],
      ["caption", 11, 14, 500],
      ["code", 12, 18, 400],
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

  test("window springs settle inside 450 ms, overlay springs inside 600 ms (v4 §9)", () => {
    const overlay = ["morph", "meter", "swing"];
    for (const s of v4.spring) {
      const bound = overlay.includes(s.name) ? 600 : 450;
      expect({ s: s.name, ok: springSettle(s.spring) * 1000 <= bound }).toEqual({ s: s.name, ok: true });
    }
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

describe("tokens v3 (legacy, until mac moves to SottoKit's Tokens)", () => {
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

  for (const mode of ["light", "dark"] as const) {
    test(`${mode}: the v3 window text reads at 4.5:1 on the content panel, cards, sidebar and sheet`, () => {
      const w = (r: string) => {
        const c = model.window.find((x) => x.role === r);
        if (!c) throw new Error(`no window role ${r}`);
        return c[mode];
      };
      for (const bg of ["content", "card", "sidebar", "sheet", "cardHover"])
        for (const fg of ["text", "textSecondary", "textTertiary"]) {
          const ok = contrast(w(fg), w(bg)) >= 4.5;
          expect({ mode, fg, bg, ok }).toEqual({ mode, fg, bg, ok: true });
        }
      expect(contrast(w("onPrimary"), w("primary"))).toBeGreaterThanOrEqual(4.5);
      expect(contrast(w("success"), w("card"))).toBeGreaterThanOrEqual(3);
    });
  }

  // §15: the fun moments (wake swing, chip pop, liquid selection) may take up to 600 ms; everything else 500.
  const MOMENT_SPRINGS = ["swing", "pop", "liquid"];
  const MOMENT_DURATIONS = ["countUp", "fly"];
  test("every spring comes to rest inside the 500 ms settle bound, a moment inside 600 ms", () => {
    const settle = model.duration.find((d) => d.name === "settle");
    expect(settle?.ms).toBe(500);
    expect(model.spring.map((s) => s.name)).toEqual([
      "morph",
      "appear",
      "settle",
      "meter",
      "swing",
      "pop",
      "liquid",
    ]);
    for (const s of model.spring)
      expect(springSettle(s.spring) * 1000).toBeLessThanOrEqual(MOMENT_SPRINGS.includes(s.name) ? 600 : 500);
  });

  test("the meter spring is critically damped", () => {
    const meter = model.spring.find((s) => s.name === "meter");
    if (!meter) throw new Error("no meter spring");
    expect(meter.spring.bounce).toBe(0);
    expect(Math.max(...springStep(meter.spring).map((p) => p.x))).toBeLessThanOrEqual(1);
  });

  test("v3.1 bounce is subtle: morph and appear overshoot under 3%, settle not at all", () => {
    const get = (n: string) => {
      const s = model.spring.find((x) => x.name === n);
      if (!s) throw new Error(n);
      return s.spring;
    };
    const peak = (n: string) => Math.max(...springStep(get(n)).map((p) => p.x));
    expect([get("morph").duration, get("morph").bounce]).toEqual([0.42, 0.12]);
    expect([get("appear").duration, get("appear").bounce]).toEqual([0.32, 0.18]);
    expect(peak("morph")).toBeLessThan(1.01);
    expect(peak("appear")).toBeLessThan(1.03);
    expect(peak("appear")).toBeGreaterThan(1.001);
    expect(peak("settle")).toBeLessThanOrEqual(1);
  });

  test("fixed durations stay inside the settle bound (a moment inside 600 ms)", () => {
    for (const d of model.duration)
      expect(d.ms).toBeLessThanOrEqual(MOMENT_DURATIONS.includes(d.name) ? 600 : 500);
  });

  test("agent tints read at 4.5:1 on cards in both modes and are not the yellow", () => {
    for (const a of model.agent)
      for (const mode of ["light", "dark"] as const) {
        const card = model.window.find((w) => w.role === "card")?.[mode];
        if (!card) throw new Error("card");
        expect({ a: a.role, mode, ok: contrast(a[mode], card) >= 4.5 }).toEqual({
          a: a.role,
          mode,
          ok: true,
        });
      }
    expect(model.agent.map((a) => a.role)).toEqual(["claudeCode", "codex", "cursor", "gemini"]);
  });

  test("dark surfaces are true black (§10) and light cards are #F5F5F7", () => {
    const w = (r: string) => model.window.find((x) => x.role === r);
    expect(w("content")?.dark).toEqual({ r: 0, g: 0, b: 0, a: 1 });
    expect(w("sidebar")?.dark).toEqual({ r: 0, g: 0, b: 0, a: 1 });
    expect(w("card")?.dark).toEqual({ r: 10, g: 10, b: 11, a: 1 });
    expect(w("card")?.light).toEqual({ r: 245, g: 245, b: 247, a: 1 });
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

  test("css carries the spring, its duration, a bezier fallback and the window colours", () => {
    const css = renderCss(model);
    expect(css).toContain("--spring-morph: linear(\n    0,\n");
    expect(css).toMatch(/--spring-morph-duration: \d+ms;/);
    expect(css).toContain("@supports not (transition-timing-function: linear(0, 1))");
    expect(css).toContain("--spring-morph: cubic-bezier(0.3, 1.05, 0.4, 1);");
    expect(css).toContain("--ease-out: cubic-bezier(0.22, 1, 0.36, 1);");
    expect(css).toContain("--window-content: #ffffff;");
    expect(css).toContain("--window-content: #000000;");
    expect(css).toContain("--glow-display: none;");
    expect(css).toContain(
      "--glow-display: 0px 0px 18px rgb(255 255 255 / 0.22), 0px 0px 2px rgb(255 255 255 / 0.302);",
    );
    expect(css).toContain("--agent-claude-code: #d69a80;");
    expect(css).toContain("--bloom-drift: 40000ms;");
    expect(css).toContain("--meter-bars: 8;");
    expect(css).toContain("--aura-scrim: rgb(0 0 0 / 0.2), rgb(0 0 0 / 0.851);");
    expect(css).not.toContain("--instrument-");
  });

  test("swift exposes the springs as .spring(duration:bounce:) and the window as colour pairs", () => {
    const swift = renderSwift(model);
    expect(swift).toContain("public static let morph = SpringParams(duration: 0.42, bounce: 0.12)");
    expect(swift).toContain("public static var morph: Animation { Params.morph.animation }");
    expect(swift).toContain(".spring(duration: duration, bounce: bounce)");
    expect(swift).toContain("public enum Window {");
    expect(swift).toContain(
      "public static let sidebar = ColorPair(light: RGBA(0.961, 0.961, 0.969, 1), dark: RGBA(0, 0, 0, 1))",
    );
    expect(swift).toContain("public enum Agent {");
    expect(swift).toContain("public enum Glow {");
    expect(swift).toContain("public enum Bloom {");
    expect(swift).toContain("public enum Meter {");
    expect(swift).toContain("public static let meter = SpringParams(duration: 0.12, bounce: 0)");
    expect(swift).toContain('public static let family = "Syne"');
    expect(swift).toContain("CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)");
    expect(swift).not.toContain("enum Instrument");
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
