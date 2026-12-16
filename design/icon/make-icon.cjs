// Builds the macOS app icon, its Icon Composer layers, the menu bar template and PNG renders of the logo,
// all from one geometry (the mark in design/logo/source/make_logo.py).
// Run: node design/icon/make-icon.cjs   (uses the preinstalled Playwright Chromium to rasterise)
// The site's favicons are frozen with the site; `--site` rewrites them into design/web when it unfreezes.
const fs = require("node:fs");
const path = require("node:path");
const { chromium } = require("playwright");

const OUT = __dirname;
const LOGO = path.join(__dirname, "../logo");
const SITE = path.join(__dirname, "../web");
const INK = "#000000";
const PAPER = "#FFFFFF";
const SIGNAL = "#F8D849";

// The mark on its 64-unit grid: a voice line that swings once, rings down and settles into a point.
// Ink box 5..59.5 x 15..49.5, centred at (32.25, 32.25).
const WAVE = "M8 36 C12 12 20 12 24 36 C26.5 50 32 50 35 36 L40 36";
const POINT = { cx: 54, cy: 36 };
// Small sizes (16 and 32 px, the menu bar) get a heavier cut so the line survives the pixel grid.
const CUT = { regular: { w: 6, r: 5.5 }, small: { w: 7.25, r: 6.5 } };
const wave = (ink, cut) =>
  `<path d="${WAVE}" fill="none" stroke="${ink}" stroke-width="${cut.w}" stroke-linecap="round" stroke-linejoin="round"/>`;
const point = (fill, cut) => `<circle cx="${POINT.cx}" cy="${POINT.cy}" r="${cut.r}" fill="${fill}"/>`;

// macOS icon grid: 1024 canvas, 824 body, continuous corners (superellipse, n = 5).
function squircle(cx, cy, size, n = 5, steps = 360) {
  const a = size / 2;
  const pts = [];
  for (let i = 0; i < steps; i++) {
    const t = (i / steps) * Math.PI * 2;
    const c = Math.cos(t);
    const s = Math.sin(t);
    const x = cx + a * Math.sign(c) * Math.abs(c) ** (2 / n);
    const y = cy + a * Math.sign(s) * Math.abs(s) ** (2 / n);
    pts.push(`${x.toFixed(1)} ${y.toFixed(1)}`);
  }
  return `M${pts.join("L")}Z`;
}
const body = squircle(512, 512, 824);

// The glyph sits in the body at 8.5x (463 of 824 wide), its ink box centred; small sizes use 9.5x.
const place = (k) => `translate(${(512 - 32.25 * k).toFixed(2)} ${(512 - 32.25 * k).toFixed(2)}) scale(${k})`;
const glyph = (cut, k, ink = PAPER, dot = SIGNAL) =>
  `<g transform="${place(k)}">${wave(ink, cut)}${point(dot, cut)}</g>`;

// Flat black body, a hairline rim so it holds its edge on a black desktop. No gradient: on macOS 26 the
// system lights the Icon Composer layers itself; this PNG is the pre-26 and preview rendering.
const icon = (
  cut,
  k,
) => `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">
<defs><filter id="shadow" x="-20%" y="-20%" width="140%" height="140%"><feDropShadow dx="0" dy="10" stdDeviation="12" flood-color="#000" flood-opacity=".3"/></filter></defs>
<g filter="url(#shadow)"><path d="${body}" fill="${INK}"/></g>
<path d="${body}" fill="none" stroke="#FFFFFF" stroke-opacity=".16" stroke-width="4"/>
${glyph(cut, k)}
</svg>
`;
const iconSvg = icon(CUT.regular, 8.5);
const iconSmall = icon(CUT.small, 9.5);

// Icon Composer (macOS 26): a solid black fill and two layers in one group, so the wave and the point
// take the system's glass, tints and clear/dark appearances. Layer art is full-canvas 1024 SVG.
const layer = (inner) => `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">${inner}</svg>\n`;
const layerBack = layer(`<rect width="1024" height="1024" fill="${INK}"/>`);
const layerWave = layer(`<g transform="${place(8.5)}">${wave(PAPER, CUT.regular)}</g>`);
const layerPoint = layer(`<g transform="${place(8.5)}">${point(SIGNAL, CUT.regular)}</g>`);
const iconJson = {
  fill: { solid: "srgb:0.00000,0.00000,0.00000,1.00000" },
  groups: [
    {
      layers: [
        { "image-name": "point.svg", name: "point", glass: true },
        { "image-name": "wave.svg", name: "wave", glass: true },
      ],
      shadow: { kind: "neutral", opacity: 0.5 },
      translucency: { enabled: true, value: 0.4 },
    },
  ],
  "supported-platforms": { squares: ["macOS"] },
};

// Menu bar template: one ink, alpha only (the system tints it), cropped to the ink box plus 1 unit.
const VB = { x: 3.5, y: 13.5, w: 58, h: 38 };
const template = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="${VB.x} ${VB.y} ${VB.w} ${VB.h}">${wave("#000", CUT.small)}${point("#000", CUT.small)}</svg>\n`;

// Favicon (written only with --site): the mark on a black tile.
const favicon = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64"><rect width="64" height="64" rx="14" fill="${INK}"/><g transform="translate(5.6 5.6) scale(.825)">${wave(PAPER, CUT.small)}${point(SIGNAL, CUT.small)}</g></svg>\n`;

function ico(pngs) {
  // ICO container with PNG payloads (supported by every current browser).
  const header = Buffer.alloc(6);
  header.writeUInt16LE(0, 0);
  header.writeUInt16LE(1, 2);
  header.writeUInt16LE(pngs.length, 4);
  const entries = [];
  let offset = 6 + 16 * pngs.length;
  for (const { size, data } of pngs) {
    const e = Buffer.alloc(16);
    e.writeUInt8(size >= 256 ? 0 : size, 0);
    e.writeUInt8(size >= 256 ? 0 : size, 1);
    e.writeUInt16LE(1, 4);
    e.writeUInt16LE(32, 6);
    e.writeUInt32LE(data.length, 8);
    e.writeUInt32LE(offset, 12);
    offset += data.length;
    entries.push(e);
  }
  return Buffer.concat([header, ...entries, ...pngs.map((p) => p.data)]);
}

const titled = (svg, title) => svg.replace(/^<svg([^>]*)>/, `<svg$1><title>${title}</title>`);

async function rasterise(page, svg, w, h = w, bg = "transparent") {
  await page.setViewportSize({ width: w, height: h });
  await page.setContent(
    `<html><body style="margin:0;background:${bg}"><img src="data:image/svg+xml;base64,${Buffer.from(svg).toString("base64")}" width="${w}" height="${h}" style="display:block"></body></html>`,
  );
  await page.waitForFunction(() => document.images[0]?.complete);
  return page.screenshot({ omitBackground: bg === "transparent", clip: { x: 0, y: 0, width: w, height: h } });
}

(async () => {
  const site = process.argv.includes("--site");
  for (const d of ["layers", "Sotto.iconset", "Sotto.icon/Assets", "menubar"])
    fs.mkdirSync(path.join(OUT, d), { recursive: true });
  fs.mkdirSync(path.join(LOGO, "png"), { recursive: true });
  for (const f of fs.readdirSync(path.join(OUT, "layers"))) fs.rmSync(path.join(OUT, "layers", f));
  fs.writeFileSync(path.join(OUT, "icon.svg"), titled(iconSvg, "Sotto app icon"));
  fs.writeFileSync(path.join(OUT, "layers/0-background.svg"), titled(layerBack, "Background layer"));
  fs.writeFileSync(path.join(OUT, "layers/1-wave.svg"), titled(layerWave, "Wave layer"));
  fs.writeFileSync(path.join(OUT, "layers/2-point.svg"), titled(layerPoint, "Point layer"));
  // arrays of plain values on one line, as biome formats them
  const json = JSON.stringify(iconJson, null, 2).replace(/\[\s+("[^"]*")\s+\]/g, "[$1]");
  fs.writeFileSync(path.join(OUT, "Sotto.icon/icon.json"), `${json}\n`);
  fs.writeFileSync(path.join(OUT, "Sotto.icon/Assets/wave.svg"), titled(layerWave, "Wave layer"));
  fs.writeFileSync(path.join(OUT, "Sotto.icon/Assets/point.svg"), titled(layerPoint, "Point layer"));
  fs.writeFileSync(path.join(OUT, "menubar/SottoTemplate.svg"), titled(template, "Sotto"));

  const browser = await chromium.launch();
  const page = await browser.newPage({ deviceScaleFactor: 1 });
  fs.writeFileSync(path.join(OUT, "icon-1024.png"), await rasterise(page, iconSvg, 1024));
  for (const s of [16, 32, 128, 256, 512]) {
    const art = (px) => (px <= 32 ? iconSmall : iconSvg);
    fs.writeFileSync(path.join(OUT, `Sotto.iconset/icon_${s}x${s}.png`), await rasterise(page, art(s), s));
    fs.writeFileSync(
      path.join(OUT, `Sotto.iconset/icon_${s}x${s}@2x.png`),
      await rasterise(page, art(s * 2), s * 2),
    );
  }
  // menu bar template at 16 and 18 pt tall, 1x and 2x (name ends in Template so AppKit tints it)
  for (const pt of [16, 18]) {
    const w = Math.round((pt * VB.w) / VB.h);
    for (const k of [1, 2]) {
      const name = `SottoTemplate-${pt}pt${k === 2 ? "@2x" : ""}.png`;
      fs.writeFileSync(path.join(OUT, "menubar", name), await rasterise(page, template, w * k, pt * k));
    }
  }
  // logo renders for decks and docs
  const svgOf = (f) => fs.readFileSync(path.join(LOGO, f), "utf8");
  const lockW = (f) => Number(svgOf(f).match(/viewBox="0 0 ([\d.]+) 64"/)[1]);
  for (const v of ["on-dark", "on-light"]) {
    fs.writeFileSync(
      path.join(LOGO, `png/mark-${v}-512.png`),
      await rasterise(page, svgOf(`mark-${v}.svg`), 512),
    );
    const lw = lockW(`lockup-${v}.svg`);
    fs.writeFileSync(
      path.join(LOGO, `png/lockup-${v}.png`),
      await rasterise(page, svgOf(`lockup-${v}.svg`), Math.round((lw * 512) / 64), 512),
    );
  }
  if (site) {
    fs.writeFileSync(path.join(SITE, "favicon.svg"), titled(favicon, "Sotto"));
    const fav = [];
    for (const s of [16, 32, 48]) fav.push({ size: s, data: await rasterise(page, favicon, s) });
    fs.writeFileSync(path.join(SITE, "favicon.ico"), ico(fav));
    const touch = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="100 100 824 824"><rect x="100" y="100" width="824" height="824" fill="${INK}"/>${glyph(CUT.regular, 8.5)}</svg>`;
    fs.writeFileSync(path.join(SITE, "apple-touch-icon.png"), await rasterise(page, touch, 180));
  }
  await browser.close();
})();
