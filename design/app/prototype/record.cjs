// Records the autoplay tour frame by frame: the page runs with ?capture (no rAF), this script steps its
// clock 1/60 s at a time and screenshots each frame, so the video is a frame-exact 60 fps regardless of how
// fast the headless browser is (Playwright's recordVideo drops frames under load).
//   node design/app/prototype/record.cjs [out.mp4] [--from=s --to=s --gif=out.gif --keyframes=dir]
const { chromium } = require("playwright");
const { execFileSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");

const args = process.argv.slice(2);
const flag = (name, fallback) => {
  const a = args.find((x) => x.startsWith(`--${name}=`));
  return a ? a.slice(name.length + 3) : fallback;
};
const out = args.find((a) => !a.startsWith("--")) ?? path.join(__dirname, "../motion/instrument.mp4");
const FPS = Number(flag("fps", "60"));
const from = Number(flag("from", "0"));
const to = flag("to", "");
const gif = flag("gif", "");
const keyframes = flag("keyframes", "");
const theme = flag("theme", "");

(async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "sotto-rec-"));
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 1 });
  page.on("pageerror", (e) => console.error("pageerror:", e.message));
  const url = `file://${path.join(__dirname, "instrument.html")}?autoplay&capture${theme ? `&theme=${theme}` : ""}`;
  await page.goto(url);
  await page.waitForFunction(() => globalThis.__ready === true);
  const end = to ? Number(to) : await page.evaluate(() => globalThis.__tourEnd);
  if (from > 0) await page.evaluate((ms) => globalThis.__advance(ms), from * 1000);
  const frames = Math.round((end - from) * FPS);
  for (let i = 0; i < frames; i++) {
    if (i > 0) await page.evaluate((ms) => globalThis.__advance(ms), 1000 / FPS);
    await page.screenshot({
      path: path.join(dir, `f${String(i).padStart(5, "0")}.jpg`),
      type: "jpeg",
      quality: 92,
    });
    if (i % 300 === 0) console.log(`frame ${i}/${frames}`);
  }
  await browser.close();
  const input = ["-framerate", String(FPS), "-i", path.join(dir, "f%05d.jpg")];
  if (gif) {
    execFileSync("ffmpeg", [
      "-y",
      "-v",
      "error",
      ...input,
      "-vf",
      "fps=30,crop=760:620:340:280,scale=570:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=96[p];[b][p]paletteuse=dither=sierra2_4a",
      gif,
    ]);
    console.log(`wrote ${gif}`);
  } else {
    fs.mkdirSync(path.dirname(out), { recursive: true });
    execFileSync("ffmpeg", [
      "-y",
      "-v",
      "error",
      ...input,
      "-c:v",
      "libx264",
      "-preset",
      "slow",
      "-crf",
      flag("crf", "24"),
      "-pix_fmt",
      "yuv420p",
      "-movflags",
      "+faststart",
      out,
    ]);
    console.log(`wrote ${out} (${(fs.statSync(out).size / 1e6).toFixed(2)} MB)`);
  }
  if (keyframes) {
    fs.mkdirSync(keyframes, { recursive: true });
    for (const f of fs.readdirSync(dir)) fs.copyFileSync(path.join(dir, f), path.join(keyframes, f));
  }
  fs.rmSync(dir, { recursive: true, force: true });
})();
