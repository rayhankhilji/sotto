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
  renderCss,
  resolve,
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

  test("motion stays inside the house range (no step slower than 220 ms)", () => {
    for (const d of model.duration) expect(d.ms).toBeLessThanOrEqual(220);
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
