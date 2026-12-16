import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
import { join } from "node:path";

const require = createRequire(import.meta.url);
const { lintCss, lintHtml } = require("./lint.cjs") as {
  lintCss: (css: string) => string[];
  lintHtml: (html: string) => string[];
};

describe("v4 mockup token lint", () => {
  test("screens.css uses token variables only", () => {
    expect(lintCss(readFileSync(join(import.meta.dir, "screens.css"), "utf8"))).toEqual([]);
  });

  test("catches literal colours and sizes, allows tokens, zero and percentages", () => {
    expect(lintCss(".a { color: #fff; padding: 12px; }").length).toBe(2);
    expect(lintCss(".a { color: rgb(0 0 0); margin: 0 var(--space-8); width: 50%; flex: 1; }").length).toBe(
      1,
    );
    expect(lintCss("/* system: start */ .x { top: 18px; background: #ff5f57; } /* system: end */")).toEqual(
      [],
    );
    expect(
      lintHtml('<span style="width:var(--l-icon)"></span><svg data-brand><rect fill="#D97757"/></svg>'),
    ).toEqual([]);
    expect(lintHtml('<span style="margin-top:6px"></span><path fill="#123456"/>').length).toBe(2);
  });
});
