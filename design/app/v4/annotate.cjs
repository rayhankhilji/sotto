// Two review renders for DIRECTION-v4 §10, built on the mockups:
//   home-dark-grid.png      Home (dark) with the 4 pt grid and its measures drawn from the live layout
//   compare-reference.png   our Home next to the reference window, both at 2x (the same point scale)
// The annotation layer is review chrome, not product UI, so its colours sit here rather than in tokens.
// Run: node design/app/v4/annotate.cjs   (after mockups.cjs; reads design/app/png/v4/home-dark.png)
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { chromium } = require("playwright");
const { home, shoot, ROOT, OUT } = require("./mockups.cjs");

const REFERENCE = process.env.SOTTO_REFERENCE || path.join(ROOT, "design/reference/window.jpg");

// Measures to draw: [kind, selector A, edge A, selector B, edge B, label], read off the live layout so the
// numbers are what the CSS produced, not what we hoped. h = horizontal span, v = vertical span.
const MEASURES = [
  ["h", ".window", "left", ".sidebar", "right", "sidebar", [0, 400]],
  ["h", ".window", "left", ".nav a", "left", "padding", [0, -22]],
  ["v", ".nav a", "top", ".nav a", "bottom", "row", [150, 0]],
  ["v", ".nav a:nth-child(1)", "bottom", ".nav a:nth-child(2)", "top", "gap", [120, 0]],
  ["v", ".window", "top", ".panel", "top", "inset", [400, 0]],
  ["h", ".panel", "left", ".headline", "left", "padding x", [0, 28]],
  ["v", ".panel", "top", ".headline", "top", "padding top", [-30, 0]],
  ["v", ".stats", "bottom", ".section-head", "top", "section gap", [90, 0]],
  ["h", ".stats", "left", ".stats > *", "left", "card padding", [0, 70]],
  ["v", ".section-head", "top", ".section-head", "bottom", "header", [120, 0]],
  ["h", ".well", "left", ".well > *", "left", "well inset", [0, 172]],
  ["v", ".entry", "top", ".entry .said", "top", "row y", [0, 0]],
  ["h", ".entry", "left", ".entry .time", "left", "row x", [0, 40]],
];

const LAYER = `<style>
.window { --grid-line: rgb(80 160 255 / 0.14); }
.window.gridded::after { z-index: 50; }
.ann { position: absolute; inset: 0; pointer-events: none; z-index: 60; font: 600 9px/12px "Spline Sans Mono", monospace; }
.ann .d { position: absolute; background: #FF4D8D; }
.ann .d::before, .ann .d::after { content: ""; position: absolute; background: #FF4D8D; }
.ann .h { height: 1px; } .ann .h::before, .ann .h::after { width: 1px; height: 7px; top: -3px; } .ann .h::before { left: 0; } .ann .h::after { right: 0; }
.ann .v { width: 1px; } .ann .v::before, .ann .v::after { height: 1px; width: 7px; left: -3px; } .ann .v::before { top: 0; } .ann .v::after { bottom: 0; }
.ann .l { position: absolute; color: #fff; background: #FF4D8D; padding: 0 4px; border-radius: 3px; white-space: nowrap; }
.ann .box { position: absolute; outline: 1px dashed rgb(255 77 141 / 0.55); }
.legend { position: absolute; right: 12px; bottom: 12px; z-index: 61; background: rgb(0 0 0 / 0.72); color: #fff; font: 11px/16px Inter; padding: 8px 10px; border-radius: 8px; }
</style>
<script>
const MEASURES = ${JSON.stringify(MEASURES)};
addEventListener("load", () => {
  const win = document.querySelector(".window");
  win.classList.add("gridded");
  const o = win.getBoundingClientRect();
  const layer = document.createElement("div");
  layer.className = "ann";
  win.append(layer);
  const add = (cls, css, label, lx, ly) => {
    const d = document.createElement("div");
    d.className = "d " + cls;
    Object.assign(d.style, css);
    layer.append(d);
    const l = document.createElement("span");
    l.className = "l";
    l.textContent = label;
    l.style.left = lx + "px";
    l.style.top = ly + "px";
    layer.append(l);
  };
  for (const [kind, a, ea, b, eb, name, [dx, dy]] of MEASURES) {
    const A = document.querySelector(a), B = document.querySelector(b);
    if (!A || !B) continue;
    const ra = A.getBoundingClientRect(), rb = B.getBoundingClientRect();
    const v1 = ra[ea], v2 = rb[eb];
    const size = Math.round(Math.abs(v2 - v1) * 10) / 10;
    const label = name + " " + size;
    if (kind === "h") {
      const y = Math.max(ra.top, rb.top) - o.top + 10 + dy;
      const x = Math.min(v1, v2) - o.left + dx;
      add("h", { left: x + "px", top: y + "px", width: Math.abs(v2 - v1) + "px" }, label, x + 2, y + 3);
    } else {
      const x = Math.max(ra.left, rb.left) - o.left + 18 + dx;
      const y = Math.min(v1, v2) - o.top + dy;
      add("v", { left: x + "px", top: y + "px", height: Math.abs(v2 - v1) + "px" }, label, x + 4, y + Math.abs(v2 - v1) / 2 - 6);
    }
  }
  const legend = document.createElement("div");
  legend.className = "legend";
  legend.innerHTML = "4 pt grid · measures in pt, read from the live layout";
  win.append(legend);
});
</script>`;

async function compare(browser) {
  if (!fs.existsSync(REFERENCE)) {
    console.log(`skipped compare-reference.png: no reference at ${REFERENCE} (set SOTTO_REFERENCE)`);
    return;
  }
  const ours = path.join(OUT, "home-dark.png");
  const html = `<!doctype html><body style="margin:0;background:#2a2a2a;display:flex;gap:64px;padding:64px;align-items:flex-start;font:600 28px Inter;color:#ddd">
  <figure style="margin:0"><figcaption style="margin-bottom:20px">Sotto v4 · Home (1024 × 768 pt @2x)</figcaption><img src="file://${ours}"></figure>
  <figure style="margin:0"><figcaption style="margin-bottom:20px">Reference (@2x, same scale)</figcaption><img src="file://${REFERENCE}"></figure></body>`;
  const tmp = path.join(os.tmpdir(), "sotto-v4-compare.html");
  fs.writeFileSync(tmp, html);
  const p = await browser.newPage({ viewport: { width: 4300, height: 1800 }, deviceScaleFactor: 1 });
  await p.goto(`file://${tmp}`, { waitUntil: "load" });
  await p.screenshot({ path: path.join(OUT, "compare-reference.png"), fullPage: true });
  await p.close();
  console.log("wrote design/app/png/v4/compare-reference.png");
}

(async () => {
  const browser = await chromium.launch();
  await shoot(browser, "home-dark-grid", "dark", home(), { extraHead: LAYER });
  console.log("wrote design/app/png/v4/home-dark-grid.png");
  await compare(browser);
  await browser.close();
})();
