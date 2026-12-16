import { describe, expect, test } from "bun:test";
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import {
  BRAND_BOX,
  committedSnapshot,
  MISSING,
  normalized,
  outputs,
  UI_BOX,
  UI_STROKE,
} from "./make-icons.ts";
import { parse } from "./svgpath.ts";
import { UI_ICONS } from "./ui-icons.ts";

const bounds = (d: string, controls = true) => {
  const xs: number[] = [];
  const ys: number[] = [];
  for (const s of parse(d)) {
    if (s.op === "Z") continue;
    xs.push(s.x);
    ys.push(s.y);
    if (controls && s.op === "C") {
      xs.push(s.x1, s.x2);
      ys.push(s.y1, s.y2);
    }
  }
  return { x0: Math.min(...xs), x1: Math.max(...xs), y0: Math.min(...ys), y1: Math.max(...ys) };
};

describe("UI icons", () => {
  test("there are at least 24, covering every role the Mac app names", () => {
    expect(Object.keys(UI_ICONS).length).toBeGreaterThanOrEqual(24);
    for (const role of [
      "home",
      "agents",
      "lexicon",
      "shortcuts",
      "general",
      "dictation",
      "models",
      "privacy",
      "account",
      "microphone",
      "more",
    ])
      expect(UI_ICONS[role]).toBeDefined();
  });

  test("every icon stays inside the 20 pt grid with room for its stroke", () => {
    const m = UI_STROKE / 2;
    for (const [name, i] of Object.entries(UI_ICONS)) {
      const b = bounds(i.d);
      expect({ name, ok: b.x0 >= m && b.y0 >= m && b.x1 <= UI_BOX - m && b.y1 <= UI_BOX - m }).toEqual({
        name,
        ok: true,
      });
    }
  });

  test("names are Swift-safe identifiers", () => {
    const keywords = new Set([
      "return",
      "case",
      "default",
      "switch",
      "class",
      "struct",
      "enum",
      "func",
      "let",
      "var",
      "in",
      "is",
      "as",
      "import",
      "self",
      "init",
      "repeat",
      "where",
      "while",
      "for",
      "if",
      "else",
      "do",
      "try",
      "throw",
      "nil",
      "true",
      "false",
      "protocol",
      "extension",
      "operator",
      "static",
      "inout",
      "guard",
      "break",
      "continue",
      "defer",
      "fallthrough",
      "subscript",
      "typealias",
      "internal",
      "private",
      "public",
      "open",
      "fileprivate",
      "any",
      "some",
    ]);
    for (const name of Object.keys(UI_ICONS)) {
      expect(/^[a-z][A-Za-z0-9]*$/.test(name)).toBe(true);
      expect(keywords.has(name)).toBe(false);
    }
  });
});

describe("brand marks", () => {
  const snap = committedSnapshot();

  test("come from a pinned Simple Icons release under CC0", () => {
    expect(snap.package).toBe("simple-icons");
    expect(snap.license).toBe("CC0-1.0");
    const pkg = JSON.parse(readFileSync(join(import.meta.dir, "package.json"), "utf8"));
    expect(pkg.devDependencies["simple-icons"]).toBe(snap.version);
  });

  test("brands Simple Icons lacks are listed and never drawn", () => {
    expect(snap.missing).toEqual(MISSING);
    for (const slug of Object.keys(MISSING)) expect(snap.brands.some((b) => b.slug === slug)).toBe(false);
  });

  test("every mark sits in the 24 pt box (its anchor points; controls may overshoot)", () => {
    for (const b of snap.brands) {
      const r = bounds(b.path, false);
      expect({
        slug: b.slug,
        ok: r.x0 >= -0.1 && r.y0 >= -0.1 && r.x1 <= BRAND_BOX + 0.1 && r.y1 <= BRAND_BOX + 0.1,
      }).toEqual({ slug: b.slug, ok: true });
    }
  });
});

test("normalized path data is only absolute M, L, C, Z and numbers", () => {
  for (const i of Object.values(UI_ICONS))
    for (const t of normalized(i.d).split(" ")) expect(/^([MLCZ]|-?\d+(\.\d+)?)$/.test(t)).toBe(true);
});

test("generated files are up to date (bun design/icons/make-icons.ts)", () => {
  for (const [rel, text] of outputs(committedSnapshot())) {
    const file = join(import.meta.dir, rel);
    expect({ rel, fresh: existsSync(file) && readFileSync(file, "utf8") === text }).toEqual({
      rel,
      fresh: true,
    });
  }
});
