// Token lint for the v4 mockups (DIRECTION-v4 §10 acceptance): no literal colour, size or radius outside the token
// variables. Allowed: 0, percentages, unitless numbers (opacity, flex, line clamp), var() and calc() over vars.
// Exempt: the macOS chrome block in screens.css (between `system: start` and `system: end`), and app tiles
// (`<svg data-brand>`), whose colours are the brands' own from Simple Icons.
const COLOUR =
  /#[0-9a-f]{3,8}\b|\b(?:rgba?|hsla?|oklch|lab|lch)\(|(?<![\w-])(?:white|black|red|blue|green|gray|grey|silver)(?![\w-])/gi;
const LENGTH = /(?<![\w.-])(?:\d*\.\d+|[1-9]\d*)(?:px|pt|em|rem|vh|vw)\b/g;

function scan(text, where) {
  const out = [];
  for (const re of [COLOUR, LENGTH])
    for (const m of text.matchAll(re)) out.push(`${where}: literal "${m[0]}"`);
  return out;
}

function lintCss(css) {
  const body = css
    .replace(/\/\* system: start[\s\S]*?\/\* system: end \*\//g, "")
    .replace(/\/\*[\s\S]*?\*\//g, "");
  return body.split("\n").flatMap((line, i) => scan(line, `screens.css:${i + 1}`));
}

function lintHtml(html) {
  const body = html.replace(/<svg data-brand[\s\S]*?<\/svg>/g, "");
  const out = [];
  for (const m of body.matchAll(/style="([^"]*)"/g)) out.push(...scan(m[1], "style"));
  for (const m of body.matchAll(/\s(?:fill|stroke|color)="(#[^"]+)"/g))
    out.push(`attribute: literal "${m[1]}"`);
  return out;
}

module.exports = { lintCss, lintHtml };
