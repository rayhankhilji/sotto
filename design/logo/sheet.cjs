// The logo sheet: the ghost. Construction, sizes 128 to 16, the menu bar light and dark (with the 16 pt template's
// real pixels at 1x and 2x), the app icon and the lockup, each beside the plain comma it grew from.
// Reads design/logo/source/marks.json and the rendered icon PNGs.
// Run: python3 -I design/logo/source/make.py && node design/icon/make-icon.cjs && node design/logo/sheet.cjs
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { chromium } = require("playwright");

const M = JSON.parse(fs.readFileSync(path.join(__dirname, "source/marks.json"), "utf8"));
const T = JSON.parse(fs.readFileSync(path.join(__dirname, "../tokens.json"), "utf8"));
const C = (mode, k) => T.color[mode][k].$value;
const ACCENT = M.accent;
const ICON = path.join(__dirname, "../icon");
const INK = C("light", "textPrimary");
const DARK_BG = C("dark", "bgBase");
const DARK_INK = C("dark", "textPrimary");
const GHOST = { d: M.mark.d, small: M.mark.small, lock: M.lockup.markD, title: M.directions[M.chosen].title };
const COMMA = { d: M.compare.d, small: M.compare.small, lock: M.compare.lockupMarkD, title: "Breath" };
const SMALL_AT = 20; // the small cut takes over at 20 pt and below

const mark = (m, size, ink) =>
  `<svg width="${size}" height="${size}" viewBox="0 0 24 24"><path d="${size <= SMALL_AT ? m.small : m.d}" fill="${ink}"/></svg>`;

function construction(m, size, withEyes) {
  const grid = Array.from({ length: 25 }, (_, i) => i)
    .map((i) => {
      const c = i % 4 ? "g" : "g g4";
      return `<line x1="${i}" y1="0" x2="${i}" y2="24" class="${c}"/><line x1="0" y1="${i}" x2="24" y2="${i}" class="${c}"/>`;
    })
    .join("");
  const circles = M.directions.breath.guides
    .map(
      ([cx, cy, r]) =>
        `<circle cx="${cx}" cy="${cy}" r="${r}" class="c"/><circle cx="${cx}" cy="${cy}" r=".16" class="o"/>`,
    )
    .join("");
  const eyes = withEyes
    ? M.eyes.regular
        .map(([cx, cy, rx, ry]) => `<ellipse cx="${cx}" cy="${cy}" rx="${rx}" ry="${ry}" class="e"/>`)
        .join("") +
      `<line x1="12" y1="0" x2="12" y2="24" class="ax"/><line x1="0" y1="8.6" x2="24" y2="8.6" class="ax"/>`
    : "";
  return `<svg class="build" width="${size}" height="${size}" viewBox="0 0 24 24">${grid}<path d="${m.d}" fill="${INK}" fill-opacity=".92"/>${circles}${eyes}</svg>`;
}

const SIZES = [128, 64, 48, 32, 24, 20, 16];
const ladder = (m, ink) => SIZES.map((s) => `<span>${mark(m, s, ink)}<i>${s}</i></span>`).join("");

const template = fs.readFileSync(path.join(ICON, "menubar/SottoTemplate.svg"), "utf8");
const tmpl = (ink) =>
  template.replace(/^<svg /, '<svg height="16" ').replace('fill="#000000"', `fill="${ink}"`);
const commaTmpl = (ink) => {
  const [x0, y0, x1, y1] = [5.8, 2.4, 18.2, 22.0];
  return `<svg height="16" viewBox="${x0 - 0.5} ${y0 - 0.5} ${x1 - x0 + 1} ${y1 - y0 + 1}"><path d="${COMMA.small}" fill="${ink}"/></svg>`;
};
const bar = (dark, glyph) => {
  const bg = dark ? "#1F1F1F" : "#E9E9EB";
  const ink = dark ? "#FFFFFF" : "#000000";
  return `<div class="bar" style="background:${bg};color:${ink}"><span class="dim">Wi-Fi</span>${glyph(ink)}<span>Tue 9:41</span></div>`;
};
const png = (rel) => `file://${path.join(ICON, rel)}`;
// the 16 pt template's real pixels, magnified without smoothing, on light and dark
// (the 1x file is 16 px tall and the 2x file 32 px, so 128 css px is 8x and 4x of their pixels)
const pixels = (rel, dark) =>
  `<div class="px" style="background:${dark ? "#1F1F1F" : "#E9E9EB"}"><img src="${png(rel)}" style="height:128px;${dark ? "filter:invert(1)" : ""}"></div>`;

const icons = [180, 64, 32, 16]
  .map((s) => {
    const src = s >= 64 ? "icon-1024.png" : `Sotto.iconset/icon_${s}x${s}.png`;
    return `<span><img src="${png(src)}" width="${s}" height="${s}"><i>${s}</i></span>`;
  })
  .join("");
const commaIcon = (size) => {
  const [x0, y0, x1, y1] = [5.8, 2.4, 18.2, 22.0];
  const k = (824 * 0.5) / (y1 - y0);
  const tx = 512 - ((x0 + x1) / 2) * k;
  const ty = 512 - ((y0 + y1) / 2) * k - 824 * 0.015;
  return `<svg width="${size}" height="${size}" viewBox="0 0 1024 1024"><path d="${M.icon.body}" fill="${ACCENT}"/><g transform="translate(${tx} ${ty}) scale(${k})"><path d="${COMMA.d}" fill="#FFF"/></g></svg>`;
};

const L = M.lockup;
const lockup = (m, xh, ink, markInk = ink) => {
  const s = xh / L.xHeight;
  return `<svg width="${L.width * s}" height="${L.height * s}" viewBox="0 0 ${L.width} ${L.height}"><path d="${m.lock}" fill="${markInk}"/><path d="${L.wordD}" fill="${ink}"/></svg>`;
};
const [rx, ry] = [M.eyes.regular[0][2] * 2, M.eyes.regular[0][3] * 2];
const gapU = M.eyes.regular[1][0] - M.eyes.regular[0][0] - rx;
const f2 = (v) => Number(v.toFixed(2));

const html = `<!doctype html><html><head><meta charset="utf-8"><style>
*{box-sizing:border-box;margin:0}
body{width:1680px;padding:56px;background:#FAFAFA;color:${INK};font:14px/20px Inter,system-ui;-webkit-font-smoothing:antialiased}
h1{font:600 28px/34px "Inter Display";letter-spacing:-.01em}
h2{font:600 17px/22px "Inter Display";margin-bottom:4px}
.sub{color:#5A6472;margin:8px 0 32px;max-width:1120px}
.cap{color:#5A6472;font-size:12px;line-height:16px}
.panel{background:#FFF;border-radius:20px;padding:28px;box-shadow:inset 0 0 0 1px rgba(0,0,0,.07);margin-bottom:24px}
.two{display:grid;grid-template-columns:1fr 1fr;gap:24px}
.vs{display:grid;grid-template-columns:1fr 1fr;gap:24px;align-items:start}
.vs h2 small{font:500 11px/14px Inter;color:#FFF;background:${ACCENT};padding:3px 8px;border-radius:999px;margin-left:8px;vertical-align:2px}
.build{border-radius:8px;background:#FCFCFC}
.build .g{stroke:rgba(0,0,0,.05);stroke-width:.04}.build .g4{stroke:rgba(0,0,0,.12)}
.build .c{fill:none;stroke:${ACCENT};stroke-width:.06;opacity:.85}.build .o{fill:${ACCENT}}
.build .e{fill:none;stroke:#F5A524;stroke-width:.07}.build .ax{stroke:#F5A524;stroke-width:.04;stroke-dasharray:.3 .2;opacity:.8}
.ladder{display:flex;align-items:flex-end;gap:28px;padding:20px 24px;border-radius:14px}
.ladder span,.icons span{display:flex;flex-direction:column;align-items:center;gap:6px}
i{font:11px/14px "Spline Sans Mono",monospace;color:#858585;font-style:normal}
.rowlabel{font:500 12px/16px Inter;color:#5A6472;margin:16px 0 8px}
.bars{display:grid;grid-template-columns:1fr 1fr;gap:12px}
.bar{height:24px;border-radius:6px;display:flex;align-items:center;justify-content:flex-end;gap:14px;padding:0 12px;font:500 13px/16px Inter}
.bar .dim{opacity:.5;font-size:12px}
.pxs{display:flex;gap:16px;align-items:flex-end;margin-top:12px}
.px{padding:12px;border-radius:10px;display:grid;place-items:center}
.px img{image-rendering:pixelated;display:block}
.icons{display:flex;gap:28px;align-items:flex-end}
.locks{display:grid;grid-template-columns:repeat(3,1fr);gap:16px}
.lt{height:120px;border-radius:14px;display:grid;place-items:center}
.notes{columns:2;column-gap:40px;color:#5A6472}
.notes p{margin-bottom:10px;break-inside:avoid}
.notes b{color:${INK};font-weight:600}
</style></head><body>
<h1>Sotto · the ghost</h1>
<p class="sub">The comma from Breath, unchanged, with two eyes cut through the disc as real counters (a boolean difference in skia-pathops), so the background shows through. The tail becomes the ghost's trailing wisp. No mouth, no outline, no wobble. A small cut takes over at ${SMALL_AT} pt and in the menu bar: bigger eyes snapped to whole pixels, and a shorter tail.</p>

<div class="panel vs">
  <div><h2>${GHOST.title}<small>New</small></h2><p class="cap" style="margin-bottom:16px">${M.mark.nodes} nodes. Orange: the eyes and the disc's axes.</p>${construction(GHOST, 520, true)}</div>
  <div><h2>${COMMA.title}, the plain comma</h2><p class="cap" style="margin-bottom:16px">${M.directions.breath.nodes} nodes. The same disc D and tail circles A and B.</p>${construction(COMMA, 520, false)}</div>
</div>

<div class="panel">
  <h2>Sizes, 128 to 16 pt</h2><p class="cap">The regular cut down to 24 pt, the small cut at 20 and 16.</p>
  <div class="rowlabel">Ghost</div>
  <div class="two"><div class="ladder" style="background:${C("light", "bgBase")}">${ladder(GHOST, INK)}</div><div class="ladder" style="background:${DARK_BG}">${ladder(GHOST, DARK_INK)}</div></div>
  <div class="rowlabel">Plain comma</div>
  <div class="two"><div class="ladder" style="background:${C("light", "bgBase")}">${ladder(COMMA, INK)}</div><div class="ladder" style="background:${DARK_BG}">${ladder(COMMA, DARK_INK)}</div></div>
</div>

<div class="two">
  <div class="panel">
    <h2>Menu bar</h2><p class="cap">The template at 16 pt, one ink (AppKit tints it). Top: the ghost; below: the comma.</p>
    <div class="rowlabel">Ghost</div><div class="bars">${bar(false, tmpl)}${bar(true, tmpl)}</div>
    <div class="rowlabel">Plain comma</div><div class="bars">${bar(false, commaTmpl)}${bar(true, commaTmpl)}</div>
    <div class="rowlabel">The shipped 16 pt template, real pixels: 1x at 8×, 2x at 4×, light and dark</div>
    <div class="pxs">${pixels("menubar/SottoTemplate-16pt.png", false)}${pixels("menubar/SottoTemplate-16pt.png", true)}${pixels("menubar/SottoTemplate-16pt@2x.png", false)}${pixels("menubar/SottoTemplate-16pt@2x.png", true)}</div>
  </div>
  <div class="panel">
    <h2>App icon</h2><p class="cap">White ghost on Cerulean. The rendered PNGs: 1024 for 180 and 64, the small-cut iconset at 32 and 16.</p>
    <div class="icons" style="margin-top:16px">${icons}<span>${commaIcon(64)}<i>comma</i></span></div>
  </div>
</div>

<div class="panel">
  <h2>Lockup</h2><p class="cap">Balanced as an icon beside a word: ink top on the t's top, tail 0.25 x-height under the baseline, 0.3 x-height from the s. Top: the ghost; below: the comma.</p>
  <div class="locks" style="margin-top:16px">
    <div class="lt" style="background:${C("light", "bgBase")}">${lockup(GHOST, 30, INK, ACCENT)}</div>
    <div class="lt" style="background:${DARK_BG}">${lockup(GHOST, 30, DARK_INK)}</div>
    <div class="lt" style="background:#FFF;box-shadow:inset 0 0 0 1px rgba(0,0,0,.08)">${lockup(GHOST, 30, "#000")}</div>
    <div class="lt" style="background:${C("light", "bgBase")}">${lockup(COMMA, 30, INK, ACCENT)}</div>
    <div class="lt" style="background:${DARK_BG}">${lockup(COMMA, 30, DARK_INK)}</div>
    <div class="lt" style="background:#FFF;box-shadow:inset 0 0 0 1px rgba(0,0,0,.08)">${lockup(COMMA, 30, "#000")}</div>
  </div>
</div>

<div class="notes">
  <p><b>Body.</b> Breath's construction, untouched: disc D, r 6.2, at (12, 8.6); circle A on D's axis, tangent at its right and through the tip (8, 22); circle B through the tip, touching D from outside.</p>
  <p><b>Eyes.</b> Two upright ovals, in units of D's radius: width ${M.eyes.ratios.w} r (${f2(rx)}), height ${M.eyes.ratios.h} × width (${f2(ry)}), gap ${M.eyes.ratios.gap} × width (${f2(gapU)}). The pair sits ${-M.eyes.ratios.dy} r above D's centre, where a face's eyes sit on a round head, and ${-M.eyes.ratios.dx} r toward the hook, so the ghost looks the way its wisp curls.</p>
  <p><b>Small cut.</b> The eyes are snapped to the 16 pt menu bar template's pixels: 2 px wide, 3 px tall, 1 px apart, as capsules so the straight sides fill whole columns. The pair sits one pixel toward the hook. The tail ends a unit shorter, at (8.3, 21), so it doesn't crowd the eyes. The small app icon draws the mark at 62% of the body, up from 50%, so the eyes still open at 16 and 32 px.</p>
  <p><b>Why.</b> The user asked for it ("make the comma a ghost by adding 2 holes as eyes"). The comma no longer reads as plain punctuation, and the lockup no longer reads as ", sotto". It is friendly, with no face beyond the eyes. It still holds as one solid shape at 16 px.</p>
</div>
</body></html>`;

(async () => {
  const tmp = path.join(os.tmpdir(), "sotto-logo-sheet.html");
  fs.writeFileSync(tmp, html);
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 1680, height: 1000 }, deviceScaleFactor: 2 });
  await page.goto(`file://${tmp}`);
  await page.evaluate(() => document.fonts.ready);
  await page.screenshot({ path: path.join(__dirname, "sheet.png"), fullPage: true });
  await browser.close();
  console.log("wrote design/logo/sheet.png");
})();
