// The brand display face specimen (design/IMAGES.md §3): the same lines in Host Grotesk, Söhne and aside's Timeless
// Sans Grotesk, in aside's headline style (44 px, weight 500, -3% tracking, ink #0B1A2B).
//
// Host Grotesk (OFL) renders from design/fonts/host-grotesk. Söhne and Timeless Sans are licensed and are never
// downloaded: the script opens each owner's own page, where the face is already loaded, sets our lines in it,
// and photographs that element. Needs network for those two; without it they're marked as not captured.
// Run: node design/fonts/specimen.cjs   ->  design/fonts/specimen.png
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { chromium } = require("playwright");

const OUT = path.join(__dirname, "specimen.png");
const HOST = path.join(__dirname, "host-grotesk/HostGrotesk-Variable.ttf");
const L1 = "Say it loosely. Send it precisely.";
const L2 = "Hold fn and talk. Sotto writes the prompt a specialist would.";
const block = (family) =>
  `<div style="width:900px;padding:40px 48px;background:#fff;color:#0B1A2B;font-family:${family}">` +
  `<div style="font-size:44px;line-height:52px;font-weight:500;letter-spacing:-0.03em">${L1}</div>` +
  `<div style="margin-top:16px;font-size:20px;line-height:28px;font-weight:400;letter-spacing:-0.01em;color:#5A6472">${L2}</div>` +
  `<div style="margin-top:24px;font-size:64px;line-height:64px;font-weight:600;letter-spacing:-0.03em">sotto</div></div>`;

const SITES = [
  {
    key: "soehne",
    url: "https://klim.co.nz/retail-fonts/soehne/",
    // the family of the largest text on Klim's Söhne page
    family: () => {
      let best = null;
      let size = 0;
      for (const el of document.querySelectorAll("body *")) {
        const s = Number.parseFloat(getComputedStyle(el).fontSize);
        if (s > size && el.textContent?.trim()) {
          size = s;
          best = el;
        }
      }
      return getComputedStyle(best).fontFamily;
    },
  },
  {
    key: "timeless",
    url: "https://aside.com/",
    // aside's 44 px section headline
    family: () =>
      getComputedStyle(
        [...document.querySelectorAll("h2")].find((h) => getComputedStyle(h).fontSize === "44px"),
      ).fontFamily,
  },
];

async function capture(page, site) {
  try {
    await page.goto(site.url, { waitUntil: "networkidle", timeout: 45000 });
  } catch {}
  try {
    const family = await page.evaluate(site.family);
    await page.evaluate((html) => {
      const d = document.createElement("div");
      d.id = "sotto-specimen";
      d.style.cssText = "position:fixed;left:0;top:0;z-index:2147483647";
      d.innerHTML = html;
      document.body.append(d);
    }, block(family));
    await page.evaluate(() => document.fonts.ready);
    await page.waitForTimeout(400);
    const file = path.join(os.tmpdir(), `sotto-specimen-${site.key}.png`);
    await (await page.$("#sotto-specimen > div")).screenshot({ path: file });
    return file;
  } catch {
    return null;
  }
}

(async () => {
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 2 });
  const shots = {};
  for (const s of SITES) shots[s.key] = await capture(page, s);
  const img = (f) =>
    f
      ? `<img src="file://${f}" style="width:900px;display:block">`
      : `<div class="missing">not captured (offline)</div>`;
  const html = `<!doctype html><html><head><meta charset="utf-8"><style>
@font-face { font-family: "Host Grotesk"; src: url("file://${HOST}"); font-weight: 300 800; }
* { box-sizing: border-box; margin: 0; }
body { width: 2000px; padding: 56px; background: #F4F5F7; font: 14px/20px Inter; color: #0B1A2B; }
h1 { font: 600 28px/34px "Inter Display"; } .sub { color: #5A6472; margin: 8px 0 32px; max-width: 1300px; }
.grid { display: grid; grid-template-columns: 900px 900px; gap: 32px 88px; }
figure { background: #fff; border-radius: 20px; overflow: hidden; box-shadow: inset 0 0 0 1px #E3E6EA; }
figcaption { padding: 16px 48px 20px; border-top: 1px solid #E3E6EA; color: #5A6472; }
figcaption b { color: #0B1A2B; font-weight: 600; }
.missing { height: 300px; display: grid; place-items: center; color: #687180; }
.notes { grid-column: 2; color: #5A6472; } .notes p { margin-bottom: 10px; } .notes b { color: #0B1A2B; }
</style></head><body>
<h1>Brand display face</h1>
<p class="sub">The same lines in aside's headline style: 44 px, weight 500, −3% tracking, ink #0B1A2B. The secondary line is 20 px, weight 400, #5A6472. The app keeps SF Pro; this face is for the wordmark, the website and onboarding titles.</p>
<div class="grid">
<figure>${block('"Host Grotesk"')}<figcaption><b>Host Grotesk</b> · Element Type · SIL OFL 1.1, free · <b>chosen</b></figcaption></figure>
<figure>${img(shots.soehne)}<figcaption><b>Söhne</b> · Klim Type Foundry · paid licence · set on klim.co.nz in their own webfont</figcaption></figure>
<figure>${img(shots.timeless)}<figcaption><b>Timeless Sans Grotesk</b> · timeless.co · proprietary (aside.com) · set on aside.com in their own webfont</figcaption></figure>
<div class="notes">
<p><b>Host Grotesk</b> is closest to Timeless in spirit. It has squared rounds, a short ascender, a large x-height and warm terminals, so at −3% it holds together as one shape the way aside's headline does. It's free under the OFL, which also allows outlining it into the wordmark.</p>
<p><b>Söhne</b> is the most refined, and the narrowest, but it is everyone's grotesk (OpenAI ships it) and needs a paid licence for the app, the site and the logo.</p>
<p><b>Timeless Sans</b> is aside's own face. Using it would make us look like aside.</p>
<p>Decision: Host Grotesk for brand display and the wordmark (outlined and tuned in design/logo/source/wordmark.py). SF Pro for the app UI.</p>
</div></div></body></html>`;
  const tmp = path.join(os.tmpdir(), "sotto-specimen.html");
  fs.writeFileSync(tmp, html);
  await page.setViewportSize({ width: 2000, height: 1000 });
  await page.goto(`file://${tmp}`);
  await page.evaluate(() => document.fonts.ready);
  await page.screenshot({ path: OUT, fullPage: true });
  await browser.close();
  console.log("wrote design/fonts/specimen.png");
})();
