// Rasterises the app icon, the menu bar template and the logo renders. Every SVG it reads is written by
// design/logo/source/make.py from one geometry (filled outlines); this script holds no geometry of its own.
// Run: python3 -I design/logo/source/make.py && node design/icon/make-icon.cjs
// The site's favicons are frozen with the site; `--site` rewrites them into design/web when it unfreezes.
const fs = require("node:fs");
const path = require("node:path");
const { chromium } = require("playwright");

const OUT = __dirname;
const LOGO = path.join(__dirname, "../logo");
const SITE = path.join(__dirname, "../web");
const read = (f) => fs.readFileSync(path.join(OUT, f), "utf8");
const iconSvg = read("icon.svg");
const iconSmall = read("icon-small.svg");
const template = read("menubar/SottoTemplate.svg");
const VB = (() => {
  const [x, y, w, h] = template
    .match(/viewBox="([^"]+)"/)[1]
    .split(" ")
    .map(Number);
  return { x, y, w, h };
})();
const MARKS = JSON.parse(fs.readFileSync(path.join(LOGO, "source/marks.json"), "utf8"));
// Favicon (written only with --site): the small cut on the accent tile.
const favicon = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><title>Sotto</title><rect width="24" height="24" rx="5.4" fill="${MARKS.accent}"/><g transform="translate(2.4 2.4) scale(.8)"><path d="${MARKS.mark.small}" fill="#FFFFFF"/></g></svg>\n`;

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

async function rasterise(page, source, w, h = w, bg = "transparent") {
  // give the SVG its pixel size, or Chromium draws it at 300 x 150 and scales the bitmap
  const svg = source.replace(/^<svg /, `<svg width="${w}" height="${h}" `);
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
  const lockBox = (f) =>
    svgOf(f)
      .match(/viewBox="0 0 ([\d.]+) ([\d.]+)"/)
      .slice(1)
      .map(Number);
  for (const v of ["on-dark", "on-light"]) {
    fs.writeFileSync(
      path.join(LOGO, `png/mark-${v}-512.png`),
      await rasterise(page, svgOf(`mark-${v}.svg`), 512),
    );
    const [lw, lh] = lockBox(`lockup-${v}.svg`);
    fs.writeFileSync(
      path.join(LOGO, `png/lockup-${v}.png`),
      await rasterise(page, svgOf(`lockup-${v}.svg`), Math.round((lw * 512) / lh), 512),
    );
  }
  if (site) {
    fs.writeFileSync(path.join(SITE, "favicon.svg"), favicon);
    const fav = [];
    for (const s of [16, 32, 48]) fav.push({ size: s, data: await rasterise(page, favicon, s) });
    fs.writeFileSync(path.join(SITE, "favicon.ico"), ico(fav));
    const touch = iconSvg.replace('viewBox="0 0 1024 1024"', 'viewBox="100 100 824 824"');
    fs.writeFileSync(path.join(SITE, "apple-touch-icon.png"), await rasterise(page, touch, 180));
  }
  await browser.close();
})();
