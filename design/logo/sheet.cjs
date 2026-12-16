// The logo sheet: six constructed directions side by side at 16/24/32/128 pt, in the menu bar light and dark,
// as the app icon and in the "sotto" lockup, then the chosen mark in detail. Reads design/logo/source/marks.json.
// Run: python3 -I design/logo/source/make.py && node design/logo/sheet.cjs   ->  design/logo/sheet.png
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { chromium } = require("playwright");

const M = JSON.parse(fs.readFileSync(path.join(__dirname, "source/marks.json"), "utf8"));
const T = JSON.parse(fs.readFileSync(path.join(__dirname, "../tokens.json"), "utf8"));
const C = (mode, k) => T.color[mode][k].$value;
const ACCENT = M.accent;
const ORDER = ["breath", "fermata", "monogram", "bubble", "aside", "prompt"];

const shapes = (parts, ink, point = ink) =>
  parts.map(([role, d]) => `<path d="${d}" fill="${role === "point" ? point : ink}"/>`).join("");
const mark = (name, size, ink, point = ink, small = size <= 16) => {
  const m = M.directions[name];
  return `<svg width="${size}" height="${size}" viewBox="0 0 24 24">${shapes(small ? m.small : m.regular, ink, point)}</svg>`;
};
const guides = (name, size) => {
  const m = M.directions[name];
  const grid = Array.from({ length: 25 }, (_, i) => i)
    .map(
      (i) =>
        `<line x1="${i}" y1="0" x2="${i}" y2="24" class="g${i % 4 ? "" : " g4"}"/><line x1="0" y1="${i}" x2="24" y2="${i}" class="g${i % 4 ? "" : " g4"}"/>`,
    )
    .join("");
  const circles = m.guides
    .map(
      ([cx, cy, r]) =>
        `<circle cx="${cx}" cy="${cy}" r="${r}" class="c"/><circle cx="${cx}" cy="${cy}" r=".18" class="o"/>`,
    )
    .join("");
  return `<svg class="build" width="${size}" height="${size}" viewBox="0 0 24 24" overflow="hidden">${grid}${shapes(m.regular, "rgba(22,22,22,.9)")}${circles}</svg>`;
};
const icon = (name, size) => {
  const m = M.directions[name];
  const parts = size <= 32 ? m.small : m.regular;
  const [x0, y0, x1, y1] = m.box;
  const k = (824 * 0.5) / Math.max(y1 - y0, (x1 - x0) * 0.8);
  const tx = 512 - ((x0 + x1) / 2) * k;
  const ty = 512 - ((y0 + y1) / 2) * k - 12;
  return `<svg width="${size}" height="${size}" viewBox="0 0 1024 1024"><path d="${M.icon.body}" fill="${ACCENT}"/><g transform="translate(${tx} ${ty}) scale(${k})">${shapes(parts, "#FFFFFF")}</g></svg>`;
};
// The lockup for every direction at one x-height. The chosen mark uses its real lockup (disc = o); the others
// take a generic rule (ink height 1.3 x-height, foot on the baseline) so they compare fairly.
const L = M.lockup;
function lockup(name, xh, ink, point = ink) {
  const s = xh / L.xHeight;
  if (name === M.chosen) {
    return `<svg height="${L.height * s}" width="${L.width * s}" viewBox="0 0 ${L.width} ${L.height}"><path d="${L.markD}" fill="${point}"/><path d="${L.wordD}" fill="${ink}"/></svg>`;
  }
  const m = M.directions[name];
  const [x0, y0, x1, y1] = m.box;
  const k = (1.3 * L.xHeight) / (y1 - y0);
  const markW = (x1 - x0) * k;
  const gap = 0.4 * L.xHeight;
  // the wordmark's own box inside the lockup: from the chosen lockup, measured from its baseline
  const wordLeft = L.wordD.match(/M([\d.]+)/) ? 0 : 0;
  const shift = markW + gap;
  const top = Math.min(0, L.baseline - (y1 - y0) * k);
  const chosenMarkRight = chosenMarkRightEdge();
  const w = L.width - chosenMarkRight + shift;
  return `<svg height="${(L.height - top) * s}" width="${w * s}" viewBox="0 ${top} ${w} ${L.height - top}"><g transform="translate(${-x0 * k} ${L.baseline - y1 * k}) scale(${k})">${shapes(m.regular, ink, point)}</g><g transform="translate(${shift - chosenMarkRight + wordLeft} 0)"><path d="${L.wordD}" fill="${ink}"/></g></svg>`;
}
function chosenMarkRightEdge() {
  // the s's left ink edge in lockup units = first x of the wordmark's leftmost contour; read from the path
  const xs = [...L.wordD.matchAll(/[MLC]\s?(-?[\d.]+)/g)].map((m) => Number(m[1]));
  return Math.min(...xs);
}
const menubar = (name, dark) => {
  const bg = dark ? "#1F1F1F" : "#EDEDED";
  const ink = dark ? "#FFFFFF" : "#000000";
  return `<div class="bar" style="background:${bg};color:${ink}"><span class="dim">Wi-Fi</span>${mark(name, 16, ink, ink, true)}<span>Tue 9:41</span></div>`;
};

const card = (name) => {
  const m = M.directions[name];
  const chosen = name === M.chosen;
  return `<section class="card${chosen ? " chosen" : ""}">
  <header><h2>${m.title}</h2>${chosen ? '<span class="pick">Chosen</span>' : ""}<span class="n">${m.nodes} nodes</span></header>
  <p class="idea">${m.idea}</p>
  <div class="top">${guides(name, 176)}<div class="big">${mark(name, 128, "#161616", ACCENT)}</div></div>
  <div class="row sizes"><span>${mark(name, 32, "#161616")}<i>32</i></span><span>${mark(name, 24, "#161616")}<i>24</i></span><span>${mark(name, 16, "#161616")}<i>16</i></span>
  <span class="dk">${mark(name, 32, "#FFFFFF")}${mark(name, 24, "#FFFFFF")}${mark(name, 16, "#FFFFFF")}</span></div>
  <div class="row">${menubar(name, false)}${menubar(name, true)}</div>
  <div class="row lock">${icon(name, 64)}${icon(name, 32)}${icon(name, 16)}<span class="lk">${lockup(name, 13, "#161616", "#161616")}</span></div>
</section>`;
};

const ch = M.chosen;
const tile = (bg, ink, label, border = false) =>
  `<figure><div class="tile" style="background:${bg};${border ? "box-shadow:inset 0 0 0 1px rgba(0,0,0,.08)" : ""}">${mark(ch, 96, ink)}</div><figcaption>${label}</figcaption></figure>`;
const lockTile = (bg, ink, point, label) =>
  `<figure><div class="lt" style="background:${bg}">${lockup(ch, 28, ink, point)}</div><figcaption>${label}</figcaption></figure>`;
const ladder = [128, 64, 48, 32, 24, 20, 16]
  .map((s) => `<span>${mark(ch, s, "#161616")}<i>${s}</i></span>`)
  .join("");
const template = fs.readFileSync(path.join(__dirname, "../icon/menubar/SottoTemplate.svg"), "utf8");
const tmpl = (h, ink) =>
  template
    .replace(/^<svg /, `<svg height="${h}" style="color:${ink}" `)
    .replace('fill="#000000"', `fill="${ink}"`);

const html = `<!doctype html><html><head><meta charset="utf-8"><style>
*{box-sizing:border-box;margin:0}
body{width:1680px;padding:56px;background:#FAFAFA;color:#161616;font:14px/20px Inter,system-ui;-webkit-font-smoothing:antialiased}
h1{font:600 28px/34px "Inter Display";letter-spacing:-.01em}
.sub{color:#616161;margin:8px 0 40px;max-width:1100px}
.grid{display:grid;grid-template-columns:repeat(3,1fr);gap:24px}
.card{background:#FFF;border-radius:20px;padding:24px;box-shadow:inset 0 0 0 1px rgba(0,0,0,.07)}
.card.chosen{box-shadow:inset 0 0 0 2px ${ACCENT}}
header{display:flex;align-items:baseline;gap:10px}
h2{font:600 17px/22px "Inter Display"}
.pick{font:500 11px/14px Inter;color:#FFF;background:${ACCENT};padding:3px 8px;border-radius:999px}
.n{margin-left:auto;color:#737373;font:12px/16px "Spline Sans Mono",monospace}
.idea{color:#616161;margin:4px 0 16px;min-height:40px}
.top{display:flex;gap:20px;align-items:center}
.big{flex:1;display:grid;place-items:center}
.build{border-radius:6px;background:#FCFCFC}
.build .g{stroke:rgba(0,0,0,.05);stroke-width:.04}.build .g4{stroke:rgba(0,0,0,.12)}
.build .c{fill:none;stroke:${ACCENT};stroke-width:.07;opacity:.9}.build .o{fill:${ACCENT}}
.row{display:flex;gap:12px;align-items:center;margin-top:16px}
.sizes span{display:flex;flex-direction:column;align-items:center;gap:4px}
.sizes i,.ladder i{font:11px/14px "Spline Sans Mono",monospace;color:#858585;font-style:normal}
.sizes .dk{flex-direction:row;gap:12px;background:#161616;padding:10px 14px;border-radius:10px;margin-left:auto}
.bar{flex:1;height:24px;border-radius:6px;display:flex;align-items:center;justify-content:flex-end;gap:12px;padding:0 10px;font:500 13px/16px Inter}
.bar .dim{opacity:.5;font-size:12px}
.lock .lk{margin-left:auto}
h3{font:600 22px/28px "Inter Display";margin:56px 0 6px}
.detail{display:grid;grid-template-columns:auto 1fr;gap:32px;margin-top:20px;align-items:start}
.panel{background:#FFF;border-radius:20px;padding:24px;box-shadow:inset 0 0 0 1px rgba(0,0,0,.07)}
.tiles{display:grid;grid-template-columns:repeat(4,1fr);gap:16px}
figure{display:flex;flex-direction:column;gap:8px}
.tile{height:150px;border-radius:14px;display:grid;place-items:center}
figcaption{color:#616161;font-size:12px;line-height:16px}
.lts{display:grid;grid-template-columns:repeat(3,1fr);gap:16px;margin-top:16px}
.lt{height:110px;border-radius:14px;display:grid;place-items:center}
.ladder{display:flex;align-items:flex-end;gap:24px;margin-top:16px}
.ladder span{display:flex;flex-direction:column;align-items:center;gap:6px}
.app{display:flex;gap:24px;align-items:flex-end;margin-top:16px}
.mb{display:flex;flex-direction:column;gap:10px}
.mbr{height:24px;border-radius:6px;display:flex;align-items:center;gap:14px;padding:0 12px;font:500 13px Inter}
.notes{color:#616161;margin-top:16px;columns:2;column-gap:32px}
.notes p{margin-bottom:8px;break-inside:avoid}
.notes b{color:#161616;font-weight:600}
</style></head><body>
<h1>Sotto · the mark</h1>
<p class="sub">Six directions, each constructed from circles, tangents and squares on a 24-unit grid and cut with real boolean geometry (skia-pathops). Filled outlines only: no strokes, no gradients. Each has a regular cut for 24 pt and up, and a small cut for 16 pt and the menu bar that opens counters and thickens thin ends. Blue rings are the construction circles.</p>
<div class="grid">${ORDER.map(card).join("")}</div>

<h3>${M.directions[ch].title}, chosen</h3>
<p class="sub" style="margin-bottom:0">${M.directions[ch].idea} One disc and two circles, ${M.mark.nodes} nodes. It survives 16 px as a single dark shape, and nothing else in a menu bar or a Dock looks like it.</p>
<div class="detail">
  <div class="panel">${guides(ch, 420)}</div>
  <div>
    <div class="panel"><div class="tiles">
      ${tile(C("light", "bgBase"), ACCENT, "Accent on light", true)}
      ${tile(ACCENT, "#FFFFFF", "White on accent")}
      ${tile(C("dark", "bgBase"), C("dark", "textPrimary"), "On dark")}
      ${tile("#FFFFFF", "#000000", "Mono black", true)}
    </div>
    <div class="lts">
      ${lockTile(C("light", "bgBase"), C("light", "textPrimary"), ACCENT, "Lockup, accent mark")}
      ${lockTile(C("dark", "bgBase"), C("dark", "textPrimary"), C("dark", "textPrimary"), "Lockup on dark")}
      ${lockTile("#FFFFFF", "#000000", "#000000", "Lockup, mono")}
    </div></div>
    <div class="panel" style="margin-top:24px">
      <div class="ladder">${ladder}</div>
      <div class="app">${icon(ch, 180)}${icon(ch, 64)}${icon(ch, 32)}${icon(ch, 16)}
        <div class="mb" style="margin-left:auto;width:360px">
          <div class="mbr" style="background:#EDEDED;color:#000"><span style="opacity:.5">Wi-Fi</span>${tmpl(16, "#000000")}<span style="margin-left:auto">Tue 9:41</span></div>
          <div class="mbr" style="background:#1F1F1F;color:#FFF"><span style="opacity:.5">Wi-Fi</span>${tmpl(16, "#FFFFFF")}<span style="margin-left:auto">Tue 9:41</span></div>
          <figcaption>Menu bar template, small cut at 16 pt, one ink (AppKit tints it)</figcaption>
        </div>
      </div>
    </div>
  </div>
</div>
<div class="notes">
  <p><b>Construction.</b> Disc D, r 6.2, centred (12, 8.6): the module. Outer edge: circle A on D's horizontal axis, tangent to D at its rightmost point and passing through the tip T (8, 22). Inner edge: circle B through T, touching D from outside, so the inside of the tail runs out of the disc concave, then turns convex into the hook. Nothing is drawn freehand.</p>
  <p><b>Optical corrections.</b> The small cut moves B out so the tail holds a pixel at 16 pt before it tapers. In the lockup the disc is the wordmark's o (same centre line), drawn 6% under the o's height because a solid disc reads larger than a ring. In the app icon the mark rides 1.5% above centre, because the weight is in the disc.</p>
  <p><b>Wordmark.</b> ${M.wordmark.font} (SIL OFL), the brand display face, outlined and tuned: optical spacing, and the double t pulled together until the crossbars meet, then joined into one bar with a boolean union. One clean filled path, ${M.wordmark.nodes} nodes.</p>
  <p><b>Why the comma.</b> It is music's breath mark, so it sits with "sotto voce". It's the pause where you stop rambling and Sotto writes, and the punctuation it adds when it turns speech into sentences. One silhouette, readable at 16 px, ownable in Cerulean. The fermata was the runner-up (the hold, as in hold the key), but at 16 px it is a small dome, half as tall as it is wide.</p>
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
