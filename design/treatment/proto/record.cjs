#!/usr/bin/env node
// Records each scene of scenes.js at 30 fps to design/treatment/motion/<scene>.mp4 (H.264, under 5 MB each) and
// writes stills at the moments TEXTURES.md cites to design/treatment/stills/. Needs Playwright and ffmpeg.
//   NODE_PATH=$(npm root -g) node design/treatment/proto/record.cjs [scene ...]
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const { chromium } = require("playwright");

const DIR = path.join(__dirname, "..");
const FPS = 30;
const STILLS = {
  "dissolve-load": [0.2, 0.75],
  "hover-setup": [0.1, 0.45, 2.9],
  "hover-agent-ascii": [0.1, 0.5, 1.2],
  "drift-listening": [2.4],
  "empty-ascii-load": [0.6, 2.0],
};

(async () => {
  const palettes = JSON.parse(fs.readFileSync(path.join(DIR, "palettes.json"), "utf8"));
  const browser = await chromium.launch({ args: ["--allow-file-access-from-files"] });
  const page = await browser.newPage({ viewport: { width: 1000, height: 800 }, deviceScaleFactor: 2 });
  await page.goto(`file://${path.join(__dirname, "textures.html")}`);
  const names = process.argv.slice(2).length ? process.argv.slice(2) : Object.keys(STILLS);
  fs.mkdirSync(path.join(DIR, "motion"), { recursive: true });
  fs.mkdirSync(path.join(DIR, "stills"), { recursive: true });
  for (const name of names) {
    const length = await page.evaluate(([n, p]) => globalThis.Proto.load(n, p), [name, palettes]);
    const stage = await page.$("#stage");
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), `tx-${name}-`));
    const frames = Math.round(length * FPS);
    for (let i = 0; i < frames; i++) {
      await page.evaluate((t) => globalThis.Proto.frame(t), i / FPS);
      await stage.screenshot({ path: path.join(tmp, `${String(i).padStart(4, "0")}.png`) });
    }
    for (const [k, t] of STILLS[name].entries()) {
      await page.evaluate((x) => globalThis.Proto.frame(x), t);
      await stage.screenshot({ path: path.join(DIR, "stills", `${name}-${k + 1}.png`) });
    }
    const out = path.join(DIR, "motion", `${name}.mp4`);
    execFileSync("ffmpeg", [
      "-y",
      "-loglevel",
      "error",
      "-framerate",
      String(FPS),
      "-i",
      path.join(tmp, "%04d.png"),
      "-vf",
      "pad=ceil(iw/2)*2:ceil(ih/2)*2",
      "-c:v",
      "libx264",
      "-preset",
      "slow",
      "-crf",
      "20",
      "-pix_fmt",
      "yuv420p",
      "-movflags",
      "+faststart",
      out,
    ]);
    fs.rmSync(tmp, { recursive: true });
    console.log(
      `wrote ${path.relative(process.cwd(), out)} (${(fs.statSync(out).size / 1e6).toFixed(2)} MB)`,
    );
  }
  await browser.close();
})();
