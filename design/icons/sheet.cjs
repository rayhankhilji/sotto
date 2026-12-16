// The icon sheet (DIRECTION-v4 §8): Sotto's UI icons at 20 pt on the dark window and on white, beside SF-sized text, then the Simple Icons brand marks (mono on
// black, own colour on white) and the brands Simple Icons doesn't have. `node design/icons/sheet.cjs [out.png]`
// (playwright on NODE_PATH). Reads the generated sprites, so run make-icons.ts first.
const fs = require("node:fs");
const path = require("node:path");
const { chromium } = require("playwright");

const dir = __dirname;
const out = process.argv[2] || path.join(dir, "icon-sheet.png");
const ui = fs.readFileSync(path.join(dir, "ui/sprite.svg"), "utf8");
const brandSprite = fs.readFileSync(path.join(dir, "brand/sprite.svg"), "utf8");
const snap = JSON.parse(fs.readFileSync(path.join(dir, "brand/brands.json"), "utf8"));
const names = [...ui.matchAll(/id="icon-([^"]+)"/g)].map((m) => m[1]);

const cell = (name, size) =>
  `<div class="c"><svg width="${size}" height="${size}"><use href="#icon-${name}"/></svg><span>${name}</span></div>`;
const brandCell = (b, own) =>
  `<div class="c b"><svg width="28" height="28" style="color:${own ? `#${b.hex}` : "currentColor"}"><use href="#brand-${b.slug}" fill="currentColor"/></svg><span>${b.title}</span></div>`;

const html = `<!doctype html><html><head><meta charset="utf-8"><style>
* { box-sizing: border-box; margin: 0; }
body { width: 1440px; font: 12px/1.3 Inter, -apple-system, "SF Pro Text", sans-serif; background: #0F0F0F; -webkit-font-smoothing: antialiased; }
.p { padding: 40px 48px 44px; }
.dark { background: #0F0F0F; color: #F5F5F5; }
.light { background: #fff; color: #0B1A2B; }
h1 { font: 600 28px/1.15 "Inter Display", sans-serif; letter-spacing: -0.2px; margin-bottom: 6px; }
h2 { font: 600 13px/1 Inter, sans-serif; margin: 26px 0 14px; opacity: 0.56; }
p.m { opacity: 0.56; max-width: 980px; }
.g { display: grid; grid-template-columns: repeat(10, 1fr); gap: 8px; }
.c { display: flex; flex-direction: column; align-items: center; gap: 10px; padding: 18px 4px 12px; border-radius: 12px; }
.dark .c { background: #141414; box-shadow: inset 0 0 0 0.5px #2A2A2A; }
.light .c { background: #F4F5F7; }
.c span { font-size: 11px; opacity: 0.56; text-align: center; }
.big { display: flex; gap: 22px; align-items: flex-end; }
.big svg { display: block; }
.dark .big .grid { background-image: linear-gradient(rgb(255 255 255 / 0.06) 1px, transparent 1px), linear-gradient(90deg, rgb(255 255 255 / 0.06) 1px, transparent 1px); background-size: 4px 4px; }
.pairs { display: flex; gap: 28px; flex-wrap: wrap; font: 400 14px/20px Inter; }
.pairs span { display: flex; align-items: center; gap: 8px; }
.missing { margin-top: 14px; display: flex; gap: 8px; flex-wrap: wrap; }
.missing span { padding: 6px 10px; border-radius: 999px; box-shadow: inset 0 0 0 1px rgb(0 0 0 / 0.12); opacity: 0.8; }
</style></head><body>
${ui.replace("<svg ", '<svg width="0" height="0" ')}
${brandSprite.replace("<svg ", '<svg width="0" height="0" ')}
<section class="p dark">
<h1>Sotto icons</h1>
<p class="m">${names.length} UI icons on a 20 pt grid, 1.5 pt stroke, round caps and joins, drawn to sit with SF Symbols regular beside 14 pt text. They're used in the sidebar, set-up cards, settings, history actions and overlay buttons. No logo and no waveforms inside icons.</p>
<h2>Beside 14 pt text, as the sidebar and settings use them</h2>
<div class="pairs">${[
  ["home", "Home"],
  ["agents", "Agents"],
  ["lexicon", "Lexicon"],
  ["shortcuts", "Shortcuts"],
  ["general", "General"],
  ["dictation", "Dictation"],
  ["models", "Models"],
  ["privacy", "Privacy"],
  ["account", "Account"],
]
  .map(([n, t]) => `<span><svg width="20" height="20"><use href="#icon-${n}"/></svg>${t}</span>`)
  .join("")}</div>
<h2>At 20 pt</h2>
<div class="g">${names.map((n) => cell(n, 20)).join("")}</div>
<h2>At 80 pt, on the 20 pt grid</h2>
<div class="big">${["home", "dictation", "models", "lexicon", "shortcuts", "privacy", "said", "copy", "history", "warning"].map((n) => `<svg class="grid" width="80" height="80"><use href="#icon-${n}"/></svg>`).join("")}</div>
<h2>Brand marks, mono</h2>
<div class="g">${snap.brands.map((b) => brandCell(b, false)).join("")}</div>
</section>
<section class="p light">
<h2 style="margin-top:0">At 20 pt, light</h2>
<div class="g">${names.map((n) => cell(n, 20)).join("")}</div>
<h2>Brand marks in their own colours: Simple Icons ${snap.version}, CC0. Only to identify; the installed app icon wins.</h2>
<div class="g">${snap.brands.map((b) => brandCell(b, true)).join("")}</div>
<h2>Not in Simple Icons, never redrawn: these show the installed app icon, or the agent's tint</h2>
<div class="missing">${Object.entries(snap.missing)
  .map(([, why]) => `<span>${why}</span>`)
  .join("")}</div>
</section>
</body></html>`;

(async () => {
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 2 });
  const tmp = path.join(require("node:os").tmpdir(), `sotto-icon-sheet-${process.pid}.html`);
  fs.writeFileSync(tmp, html);
  await page.goto(`file://${tmp}`);
  await page.evaluate(() => document.fonts.ready);
  await page.screenshot({ path: out, fullPage: true });
  await browser.close();
  fs.unlinkSync(tmp);
  console.log(out);
})();
