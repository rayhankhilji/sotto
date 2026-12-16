// The display face specimen: Syne as Sotto uses it (headlines, stat numbers, card titles), on true black with the
// display glow and on white, next to the UI face. `node design/fonts/specimen.cjs [out.png]` (playwright on NODE_PATH).
const fs = require("node:fs");
const path = require("node:path");
const { chromium } = require("playwright");

const out = process.argv[2] || path.join(__dirname, "syne/specimen.png");
const syne = path.join(__dirname, "syne/Syne-Variable-Subset.woff2");
const inter = path.join(__dirname, "../app/assets/inter-stand-in.woff2");
const glow = "0 0 18px rgb(255 255 255 / 0.22), 0 0 2px rgb(255 255 255 / 0.3)";

const html = `<!doctype html><html><head><meta charset="utf-8"><style>
@font-face { font-family: Syne; src: url("file://${syne}") format("woff2"); font-weight: 400 800; }
@font-face { font-family: UI; src: url("file://${inter}") format("woff2"); font-weight: 100 900; }
* { box-sizing: border-box; margin: 0; }
body { width: 1440px; font-family: UI, -apple-system, sans-serif; -webkit-font-smoothing: antialiased; }
section { padding: 56px 64px 60px; }
.dark { background: #000; color: #fff; }
.light { background: #fff; color: #000; }
.s { font-family: Syne; }
.dark .s { text-shadow: ${glow}; }
.k { font-size: 12px; letter-spacing: 0.3px; font-weight: 600; color: rgb(255 255 255 / 0.56); margin-bottom: 14px; }
.light .k { color: rgb(0 0 0 / 0.5); }
.hero { font-size: 168px; line-height: 0.9; font-weight: 700; letter-spacing: -4px; }
.row { display: grid; grid-template-columns: 1.1fr 1fr; gap: 64px; margin-top: 44px; }
.h { font-size: 34px; line-height: 1.12; font-weight: 600; letter-spacing: -0.4px; }
.body { margin-top: 12px; font-size: 15px; line-height: 21px; color: rgb(255 255 255 / 0.56); max-width: 520px; }
.light .body { color: rgb(0 0 0 / 0.56); }
.stats { display: flex; gap: 44px; }
.n { font-size: 56px; line-height: 1; font-weight: 600; letter-spacing: -0.8px; font-feature-settings: "lnum", "tnum"; }
.n.old { font-feature-settings: "onum"; color: rgb(255 255 255 / 0.36); text-shadow: none; }
.l { margin-top: 8px; font-size: 13px; color: rgb(255 255 255 / 0.56); }
.weights { display: flex; gap: 28px; align-items: baseline; font-size: 44px; letter-spacing: -0.5px; }
.chars { font-size: 30px; line-height: 1.3; letter-spacing: 0.5px; font-weight: 500; }
.note { margin-top: 30px; font-size: 13px; line-height: 19px; color: rgb(255 255 255 / 0.56); max-width: 1100px; }
.light .note, .light .l { color: rgb(0 0 0 / 0.56); }
</style></head><body>
<section class="dark">
  <div class="k">Display face · Syne, Bonjour Monde, SIL OFL 1.1 · 400–800</div>
  <div class="hero s">Say it once.</div>
  <div class="row">
    <div><div class="k">Headline, 34 / 600, glowing on true black</div><div class="h s">Hold fn to prompt</div><div class="body">Anywhere else, it types what you say. Body text stays in SF Pro and never glows: the glow is for the few things that should read first.</div></div>
    <div><div class="k">Stat numbers: lining, tabular figures</div><div class="stats"><div><div class="n s">185</div><div class="l">Words said</div></div><div><div class="n s">38</div><div class="l">Minutes saved</div></div><div><div class="n s old">185</div><div class="l">Syne's default figures (old-style): not for stats</div></div></div></div>
  </div>
  <div class="row">
    <div><div class="k">Weights</div><div class="weights s"><span style="font-weight:400">Settle</span><span style="font-weight:500">Settle</span><span style="font-weight:600">Settle</span><span style="font-weight:700">Settle</span><span style="font-weight:800">Settle</span></div></div>
    <div><div class="k">Card title</div><div class="h s" style="font-size:22px">Pool hall lighting</div><div class="body" style="margin-top:8px">Rework the pool hall scene's lighting so it feels like a late night pool hall.</div></div>
  </div>
  <div style="margin-top:44px"><div class="k">The subset: Latin-1, typographic punctuation, arrows, the minus sign</div><div class="chars s">ABCDEFGHIJKLMNOPQRSTUVWXYZ abcdefghijklmnopqrstuvwxyz<br>0123456789 “quotes” ‘and’ — – · … → − ¿¡ àéîõüçñß</div></div>
  <p class="note">Why Syne: it has a voice without a gimmick. Wide, open bowls and flat, sheared terminals echo the Settle mark's swing into its point, and at 600 its tight counters hold up as glowing white on black. It's an OFL face from a small foundry, not one of the over-used product faces (Inter, Geist, Space Grotesk, Bricolage, Instrument Serif, Fraunces). One variable file, subset to 31 KB as WOFF2 and 63 KB as TTF.</p>
</section>
<section class="light">
  <div class="row" style="margin-top:0">
    <div><div class="k">On white: no glow</div><div class="h s">Hold fn to prompt</div><div class="body">Light mode keeps the same face and weights; the hierarchy comes from size and weight alone.</div></div>
    <div><div class="k">Stat numbers</div><div class="stats"><div><div class="n s">3</div><div class="l">Prompts written</div></div><div><div class="n s">185</div><div class="l">Words said</div></div><div><div class="n s">8</div><div class="l">Minutes saved</div></div></div></div>
  </div>
</section>
</body></html>`;

(async () => {
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 1440, height: 400 }, deviceScaleFactor: 2 });
  const tmp = path.join(require("node:os").tmpdir(), `sotto-specimen-${process.pid}.html`);
  fs.writeFileSync(tmp, html);
  await page.goto(`file://${tmp}`);
  await page.evaluate(() => document.fonts.ready);
  await page.screenshot({ path: out, fullPage: true });
  await browser.close();
  fs.unlinkSync(tmp);
  console.log(out);
})();
