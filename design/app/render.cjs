// Renders the v3.1 mockups in design/app/png/ at @2x, dark and light (DIRECTION-v3).
// Overlay states are frozen frames of the motion prototype (prototype/overlay.html?autoplay&capture), taken at
// the tour's named marks, so the mockups and the video can't drift apart. Window screens are window.cjs + screens.css on the --window-* tokens.
//   NODE_PATH=$(npm root -g) node design/app/render.cjs [prefix…]
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { chromium } = require("playwright");

const ROOT = path.join(__dirname, "../..");
const OUT = path.join(__dirname, "png");
const PROTO = path.join(__dirname, "prototype/overlay.html");

const { SCREENS } = require("./window.cjs");

// ---------- overlay states (frozen prototype frames at tour marks) ----------
const OVERLAYS = [
  ["overlay-1-pill", "pill-silence", "pill"],
  ["overlay-2-listening", "listening", "pill"],
  ["overlay-3-locked", "locked", "pill"],
  ["overlay-4-compiling", "compiling", "pill"],
  ["overlay-5-card", "card", "card"],
  ["overlay-6-card-codex", "card-codex", "card"],
  ["overlay-7-insert-and-send", "card-send", "card"],
  ["overlay-8-pager", "card-page", "card"],
  ["overlay-9-card-cursor", "card-cursor", "card"],
  ["overlay-10-question", "question", "card"],
  ["overlay-11-error", "error", "card"],
  ["overlay-12-inserted", "inserted", "pill"],
];

(async () => {
  fs.mkdirSync(OUT, { recursive: true });
  const only = process.argv.slice(2);
  const want = (id) => !only.length || only.some((p) => id.startsWith(p));
  const browser = await chromium.launch();
  const page = await browser.newPage({
    deviceScaleFactor: 2,
    viewport: { width: 1440, height: 900 },
  });
  page.on("pageerror", (e) => console.error("pageerror:", e.message));
  const shots = OVERLAYS.filter(([id]) => want(id));
  if (shots.length) {
    for (const mode of ["dark", "light"]) {
      await page.goto(`file://${PROTO}?autoplay&capture&nocamera&theme=${mode}`);
      await page.waitForFunction(() => globalThis.__ready === true);
      // mockups show the product only: no tour captions or key hints
      await page.addStyleTag({ content: "#hud { display: none !important; }" });
      const marks = await page.evaluate(() => globalThis.__marks);
      const list = shots.map((s) => [...s, marks[s[1]]]).sort((a, b) => a[3] - b[3]);
      let t = 0;
      for (const [id, , kind, at] of list) {
        // frame-step like the recording, so every spring sees the same clock
        while (t < at - 1e-6) {
          const d = Math.min(1 / 60, at - t);
          await page.evaluate((ms) => globalThis.__advance(ms), d * 1000);
          t += d;
        }
        const s = await page.evaluate(() => globalThis.__shape());
        const pad = kind === "pill" ? { l: 150, r: 230, t: 80, b: 70 } : { l: 48, r: 48, t: 48, b: 56 };
        const x = Math.max(0, s.x - pad.l);
        const y = Math.max(0, s.y - pad.t);
        const w = Math.min(1440 - x, s.w + pad.l + pad.r);
        const h = Math.min(900 - y, s.h + pad.t + pad.b);
        await page.screenshot({
          path: path.join(OUT, `${id}-${mode}.png`),
          clip: { x, y, width: w, height: h },
        });
        console.log(id, mode);
      }
    }
  }
  await page.setViewportSize({ width: 1300, height: 1200 });
  const tokens = path.join(ROOT, "design/web/tokens.css");
  for (const [id, fn] of Object.entries(SCREENS)) {
    if (!want(id)) continue;
    for (const mode of ["dark", "light"]) {
      const html = `<!doctype html><html data-theme="${mode}"><meta charset="utf-8"><link rel="stylesheet" href="file://${tokens}"><link rel="stylesheet" href="file://${path.join(__dirname, "screens.css")}"><body><div id="shot">${fn()}</div></body></html>`;
      const file = path.join(os.tmpdir(), `sotto-v31-${id}-${mode}.html`);
      fs.writeFileSync(file, html);
      await page.goto(`file://${file}`);
      await page.evaluate(() => document.fonts.ready);
      await page.locator("#shot").screenshot({ path: path.join(OUT, `${id}-${mode}.png`) });
      console.log(id, mode);
    }
  }
  await browser.close();
})();
