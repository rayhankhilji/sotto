// The aura contact sheet: each of the eight images as shipped (64 x 40, smoothed up) and as a card draws it, blurred,
// saturated and under the black scrim (tokens aura.*), on true black. `node design/auras/contact.cjs [out.png]`.
const fs = require("node:fs");
const path = require("node:path");
const { chromium } = require("playwright");

const dir = __dirname;
const out = process.argv[2] || path.join(dir, "aura-contact-sheet.png");
const tokens = JSON.parse(fs.readFileSync(path.join(dir, "../explorations/v3/tokens-v3.json"), "utf8")).aura;
const val = (t) =>
  t.$value && typeof t.$value === "object" && "value" in t.$value ? t.$value.value : t.$value;
const blur = val(tokens.blur);
const sat = val(tokens.saturation);
const scrim = val(tokens.scrim);
const font = path.join(dir, "../fonts/syne/Syne-Variable-Subset.woff2");
const files = fs
  .readdirSync(dir)
  .filter((f) => f.endsWith(".jpg"))
  .sort();
const uri = (f) => `data:image/jpeg;base64,${fs.readFileSync(path.join(dir, f)).toString("base64")}`;
const title = (f) => {
  const t = f.replace(".jpg", "").replace(/-/g, " ");
  return t[0].toUpperCase() + t.slice(1);
};

const html = `<!doctype html><html><head><meta charset="utf-8"><style>
@font-face { font-family: Syne; src: url("file://${font}") format("woff2"); font-weight: 400 800; }
* { box-sizing: border-box; margin: 0; }
body { width: 1440px; background: #000; color: #fff; font: 13px/1.35 -apple-system, "Helvetica Neue", Arial, sans-serif; padding: 44px 48px 52px; }
h1 { font: 600 30px/1.1 Syne, sans-serif; letter-spacing: -0.3px; text-shadow: 0 0 18px rgb(255 255 255 / 0.22), 0 0 2px rgb(255 255 255 / 0.3); }
p.m { color: rgb(255 255 255 / 0.56); margin: 8px 0 28px; max-width: 1000px; }
.g { display: grid; grid-template-columns: repeat(4, 1fr); gap: 20px; }
.raw { display: flex; gap: 10px; align-items: center; margin-bottom: 10px; color: rgb(255 255 255 / 0.56); font-size: 12px; }
.raw img { width: 128px; height: 80px; border-radius: 6px; image-rendering: auto; }
.card { position: relative; height: 180px; border-radius: 14px; overflow: hidden; background: #0a0a0b; box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.07); isolation: isolate; }
.card .img { position: absolute; inset: -${blur * 2}px; background-size: cover; background-position: center; filter: blur(${blur}px) saturate(${sat}); z-index: -2; }
.card::before { content: ""; position: absolute; inset: 0; background: linear-gradient(180deg, ${scrim[0]}, ${scrim[1]}); z-index: -1; }
.card .t { position: absolute; left: 18px; bottom: 16px; right: 18px; }
.card b { display: block; font: 600 19px/1.15 Syne, sans-serif; letter-spacing: -0.2px; text-shadow: 0 0 18px rgb(255 255 255 / 0.22), 0 0 2px rgb(255 255 255 / 0.3); }
.card span { color: rgb(255 255 255 / 0.56); font-size: 12px; }
</style></head><body>
<h1>Auras</h1>
<p class="m">Eight original landscapes, drawn procedurally by design/auras/make_auras.py: no photos. Each ships as a 64 × 40 JPEG under 3 KB and is drawn blurred ${blur} pt, saturated ${sat}×, under a black scrim, behind feature cards only. Users add their own in ~/Library/Application Support/Sotto/Auras/.</p>
<div class="g">${files
  .map(
    (
      f,
    ) => `<div><div class="raw"><img src="${uri(f)}" alt=""><span>${f}<br>${fs.statSync(path.join(dir, f)).size} bytes</span></div>
<div class="card"><div class="img" style="background-image:url(${uri(f)})"></div><div class="t"><b>${title(f)}</b><span>Behind a set-up card, the plan card, a history header</span></div></div></div>`,
  )
  .join("")}</div>
</body></html>`;

(async () => {
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 1440, height: 300 }, deviceScaleFactor: 2 });
  const tmp = path.join(require("node:os").tmpdir(), `sotto-auras-${process.pid}.html`);
  fs.writeFileSync(tmp, html);
  await page.goto(`file://${tmp}`);
  await page.evaluate(() => document.fonts.ready);
  await page.screenshot({ path: out, fullPage: true });
  await browser.close();
  fs.unlinkSync(tmp);
  console.log(out);
})();
