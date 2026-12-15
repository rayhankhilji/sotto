// Builds the macOS app icon, its layers and the favicons from one geometry.
// Run: node design/icon/make-icon.cjs   (uses the preinstalled Playwright Chromium to rasterise)
const fs = require("node:fs");
const path = require("node:path");
const { chromium } = require("playwright");

const OUT = __dirname;
// Web assets the site (rayhankhilji/sotto-app) copies in with its sync script.
const SITE = path.join(__dirname, "../web");
const INK = "#0F1013";
const PAPER = "#EDEDEA";
const SIGNAL = "#FFD43D";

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

// Glyph on the 64-unit mark grid, placed in the body at 9x (576 units wide), optically centred:
// the hairpin's mass sits left of the dot, so the group shifts 10 units right of geometric centre.
const glyph = (ink, dot, extra = "") =>
  `<g transform="translate(234 224) scale(9)">` +
  `<path d="M8 19 L45.5 30.6 M8 45 L45.5 33.4" fill="none" stroke="${ink}" stroke-width="5.5" stroke-linecap="round"/>` +
  `<circle cx="55" cy="32" r="4.75" fill="${dot}"/>${extra}</g>`;

const defs = `<defs>
  <linearGradient id="bg" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#2B2D33"/><stop offset="1" stop-color="${INK}"/>
  </linearGradient>
  <linearGradient id="rim" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#FFFFFF" stop-opacity=".22"/><stop offset=".5" stop-color="#FFFFFF" stop-opacity=".04"/><stop offset="1" stop-color="#FFFFFF" stop-opacity=".1"/>
  </linearGradient>
  <linearGradient id="glass" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#FFFFFF"/><stop offset="1" stop-color="#D9D9D6"/>
  </linearGradient>
  <radialGradient id="dot" cx=".38" cy=".32" r=".75">
    <stop offset="0" stop-color="#FFF1B8"/><stop offset=".45" stop-color="${SIGNAL}"/><stop offset="1" stop-color="#E9B800"/>
  </radialGradient>
  <radialGradient id="glow" cx=".5" cy=".5" r=".5">
    <stop offset="0" stop-color="${SIGNAL}" stop-opacity=".16"/><stop offset="1" stop-color="${SIGNAL}" stop-opacity="0"/>
  </radialGradient>
  <filter id="shadow" x="-20%" y="-20%" width="140%" height="140%">
    <feDropShadow dx="0" dy="10" stdDeviation="12" flood-color="#000" flood-opacity=".32"/>
  </filter>
  <filter id="lift" x="-20%" y="-20%" width="140%" height="160%">
    <feDropShadow dx="0" dy="6" stdDeviation="8" flood-color="#000" flood-opacity=".45"/>
  </filter>
  <clipPath id="body"><path d="${body}"/></clipPath>
</defs>`;

const iconSvg = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">${defs}
<g filter="url(#shadow)"><path d="${body}" fill="url(#bg)"/></g>
<g clip-path="url(#body)">
  <circle cx="${234 + 55 * 9}" cy="${224 + 32 * 9}" r="120" fill="url(#glow)"/>
  <g filter="url(#lift)">${glyph("url(#glass)", "url(#dot)")}</g>
</g>
<path d="${body}" fill="none" stroke="url(#rim)" stroke-width="3"/>
</svg>
`;

// Layers for Icon Composer (macOS 26 Liquid Glass): flat fills, the system adds glass and light.
const layerBack = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024"><rect width="1024" height="1024" fill="#1D1F23"/></svg>\n`;
const layerHairpin = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024"><g transform="translate(234 224) scale(9)"><path d="M8 19 L45.5 30.6 M8 45 L45.5 33.4" fill="none" stroke="${PAPER}" stroke-width="5.5" stroke-linecap="round"/></g></svg>\n`;
const layerPoint = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024"><circle cx="${234 + 55 * 9}" cy="${224 + 32 * 9}" r="${4.75 * 9}" fill="${SIGNAL}"/></svg>\n`;

// Favicon: the mark on a graphite tile, so the yellow point reads on light and dark tabs.
const favicon = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64"><rect width="64" height="64" rx="14" fill="${INK}"/><g transform="translate(3.5 0)"><path d="M8 19 L45.5 30.6 M8 45 L45.5 33.4" fill="none" stroke="${PAPER}" stroke-width="6" stroke-linecap="round"/><circle cx="54.5" cy="32" r="5" fill="${SIGNAL}"/></g></svg>\n`;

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

async function rasterise(page, svg, size) {
  await page.setViewportSize({ width: size, height: size });
  await page.setContent(
    `<html><body style="margin:0;background:transparent"><img src="data:image/svg+xml;base64,${Buffer.from(svg).toString("base64")}" width="${size}" height="${size}"></body></html>`,
  );
  await page.waitForFunction(() => document.images[0]?.complete);
  return page.screenshot({ omitBackground: true, clip: { x: 0, y: 0, width: size, height: size } });
}

(async () => {
  fs.mkdirSync(path.join(OUT, "layers"), { recursive: true });
  fs.mkdirSync(path.join(OUT, "Sotto.iconset"), { recursive: true });
  fs.mkdirSync(SITE, { recursive: true });
  fs.writeFileSync(path.join(OUT, "icon.svg"), titled(iconSvg, "Sotto app icon"));
  fs.writeFileSync(path.join(OUT, "layers/0-background.svg"), titled(layerBack, "Background layer"));
  fs.writeFileSync(path.join(OUT, "layers/1-hairpin.svg"), titled(layerHairpin, "Hairpin layer"));
  fs.writeFileSync(path.join(OUT, "layers/2-point.svg"), titled(layerPoint, "Point layer"));
  fs.writeFileSync(path.join(SITE, "favicon.svg"), titled(favicon, "Sotto"));

  const browser = await chromium.launch();
  const page = await browser.newPage({ deviceScaleFactor: 1 });
  fs.writeFileSync(path.join(OUT, "icon-1024.png"), await rasterise(page, iconSvg, 1024));
  for (const s of [16, 32, 128, 256, 512]) {
    fs.writeFileSync(path.join(OUT, `Sotto.iconset/icon_${s}x${s}.png`), await rasterise(page, iconSvg, s));
    fs.writeFileSync(
      path.join(OUT, `Sotto.iconset/icon_${s}x${s}@2x.png`),
      await rasterise(page, iconSvg, s * 2),
    );
  }
  const fav = [];
  for (const s of [16, 32, 48]) fav.push({ size: s, data: await rasterise(page, favicon, s) });
  fs.writeFileSync(path.join(SITE, "favicon.ico"), ico(fav));
  // iOS masks its own corners, so the touch icon is full-bleed.
  const touch = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="100 100 824 824">${defs}<rect x="100" y="100" width="824" height="824" fill="url(#bg)"/>${glyph("url(#glass)", "url(#dot)")}</svg>`;
  fs.writeFileSync(path.join(SITE, "apple-touch-icon.png"), await rasterise(page, touch, 180));
  await browser.close();
})();
