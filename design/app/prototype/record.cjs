// Records the overlay tour frame by frame: the page runs with ?capture (no rAF), this script steps its
// clock 1/60 s at a time and screenshots each frame, so the video is a frame-exact 60 fps regardless of how
// fast the headless browser is (Playwright's recordVideo drops frames under load). The page's camera frames
// the action so the pill and card are large enough to judge.
//   node design/app/prototype/record.cjs [out.mp4] [--from=s --to=s --crf=n]
//   node design/app/prototype/record.cjs --gif=out.gif --from=s --to=s   (2x close-up around the panel)
//   --zoom appends 4x close-ups to the mp4: the meter in real time, then the pill-to-card morph at quarter speed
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
const out = args.find((a) => !a.startsWith("--")) ?? path.join(__dirname, "../motion/overlay-v3.mp4");
const FPS = Number(flag("fps", "60"));
const from = Number(flag("from", "0"));
const to = flag("to", "");
const gif = flag("gif", "");
const theme = flag("theme", "");
const zoom = args.includes("--zoom");
// 4x close-ups (CSS px clip of 360 x 225 shot at 4x = 1440 x 900): [label, from, to, speed, clip]
const ZOOMS = [
  [
    "4× · the meter: per-bar springs, a travelling wave, breathing at rest",
    1.3,
    5.8,
    1,
    { x: 106, y: 601.5 },
  ],
  [
    "4× at ¼ speed · the morph: the container owns clip, shadow and stroke",
    7.95,
    8.75,
    0.25,
    { x: 232, y: 560 },
  ],
];

(async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "sotto-rec-"));
  const browser = await chromium.launch();
  const page = await browser.newPage({
    viewport: { width: 1440, height: 900 },
    deviceScaleFactor: gif ? 2 : 1,
  });
  page.on("pageerror", (e) => console.error("pageerror:", e.message));
  const q = `?autoplay&capture${gif ? "&nocamera" : ""}${theme ? `&theme=${theme}` : ""}`;
  await page.goto(`file://${path.join(__dirname, "overlay.html")}${q}`);
  await page.waitForFunction(() => globalThis.__ready === true);
  const end = to ? Number(to) : await page.evaluate(() => globalThis.__tourEnd);
  // step up to the start one frame at a time too, so springs see the same clock as in the full recording
  for (let t = 0; t < from - 1e-6; t += 1 / FPS)
    await page.evaluate((ms) => globalThis.__advance(ms), 1000 / FPS);
  let clip;
  if (gif) {
    const f = await page.evaluate(() => globalThis.__frame());
    // the panel's top-left 520 x 640 holds the pill and the card as they grow from the anchor
    clip = { x: f.x + 8, y: f.y - 8, width: 520, height: 664 };
  }
  const frames = Math.round((end - from) * FPS);
  for (let i = 0; i < frames; i++) {
    if (i > 0) await page.evaluate((ms) => globalThis.__advance(ms), 1000 / FPS);
    await page.screenshot({
      path: path.join(dir, `f${String(i).padStart(5, "0")}.jpg`),
      type: "jpeg",
      quality: 92,
      ...(clip ? { clip } : {}),
    });
    if (i % 300 === 0) console.log(`frame ${i}/${frames}`);
  }
  let n = frames;
  if (zoom && !gif) {
    for (const [label, zFrom, zTo, speed, at] of ZOOMS) {
      const zp = await browser.newPage({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 4 });
      await zp.goto(
        `file://${path.join(__dirname, "overlay.html")}?autoplay&capture&nocamera${theme ? `&theme=${theme}` : ""}`,
      );
      await zp.waitForFunction(() => globalThis.__ready === true);
      await zp.addStyleTag({ content: "#hud { display: none !important; }" });
      const clipZ = { x: at.x, y: at.y, width: 360, height: 225 };
      await zp.evaluate(
        ({ label, x, y }) => {
          const d = document.createElement("div");
          d.textContent = label;
          Object.assign(d.style, {
            position: "fixed",
            left: `${x + 6}px`,
            top: `${y + 5}px`,
            zIndex: 99,
            font: "600 4px -apple-system, sans-serif",
            color: "rgb(255 255 255 / 0.72)",
            padding: "1.5px 3px",
            borderRadius: "3px",
            background: "rgb(0 0 0 / 0.55)",
          });
          document.body.append(d);
        },
        { label, x: at.x, y: at.y },
      );
      for (let t = 0; t < zFrom - 1e-6; t += 1 / FPS)
        await zp.evaluate((ms) => globalThis.__advance(ms), 1000 / FPS);
      const zFrames = Math.round(((zTo - zFrom) * FPS) / speed);
      for (let i = 0; i < zFrames; i++) {
        if (i > 0) await zp.evaluate((ms) => globalThis.__advance(ms), (1000 / FPS) * speed);
        await zp.screenshot({
          path: path.join(dir, `f${String(n++).padStart(5, "0")}.jpg`),
          type: "jpeg",
          quality: 92,
          clip: clipZ,
        });
      }
      await zp.close();
      console.log(`zoom "${label}": ${zFrames} frames`);
    }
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
      `fps=30,scale=${flag("gifw", "1040")}:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=128[p];[b][p]paletteuse=dither=sierra2_4a`,
      gif,
    ]);
    console.log(`wrote ${gif} (${(fs.statSync(gif).size / 1e6).toFixed(2)} MB)`);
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
      flag("crf", "22"),
      "-pix_fmt",
      "yuv420p",
      "-movflags",
      "+faststart",
      out,
    ]);
    console.log(`wrote ${out} (${(fs.statSync(out).size / 1e6).toFixed(2)} MB)`);
  }
  fs.rmSync(dir, { recursive: true, force: true });
})();
