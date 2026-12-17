#!/usr/bin/env node
// The onboarding motion study (design/app/MOTION.md §5, §11): the real onboarding scenes from onboarding.cjs,
// driven by a deterministic timeline at 30 fps and encoded to design/app/motion/onboarding-study.mp4.
// Springs are MOTION.md's (closed-form, response/damping); the painting uses textures.js (dither develop, Bayer
// crossfade) and drifts as specified.
//   NODE_PATH=$(npm root -g) node design/app/v4/onboarding-motion.cjs [--mode dark|light] [--seconds 13.5]
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const { chromium } = require("playwright");
const M = require("./mockups.cjs");
const { BUILD } = require("./onboarding.cjs");

const ROOT = M.ROOT;
const FPS = 30;
const arg = (k, d) => (process.argv.includes(k) ? process.argv[process.argv.indexOf(k) + 1] : d);
const MODE = arg("--mode", "dark");

// [scene, start s, kind]: "step" slides the column (direction-aware) and crossfades the painting; "state" swaps
// only the stage and footer (a blur crossfade), as a state change inside a step.
const TIMELINE = [
  ["1-welcome", 0, "first"],
  ["2-microphone-ask", 1.6, "step"],
  ["2-microphone-asking", 2.7, "state"],
  ["2-microphone-allowed", 3.3, "grant"],
  ["3-accessibility-waiting", 4.5, "step"],
  ["3-accessibility-allowed", 6.4, "grant"],
  ["4-model-scanning", 7.3, "step"],
  ["4-model-found", 8.0, "state"],
  ["5-try-ready", 9.0, "step"],
  ["5-try-listening", 9.5, "state"],
  ["5-try-card", 10.5, "card"],
  ["5-try-inserted", 11.4, "state"],
  ["6-done", 12.1, "step"],
];
const LENGTH = Number(arg("--seconds", "13.8"));
const IMAGE_OF = (scene) =>
  ({
    1: "onboard-1-welcome",
    2: "onboard-2-microphone",
    3: "onboard-3-accessibility",
    4: "onboard-4-dictation",
    5: "onboard-5-ready",
    6: "onboard-1-welcome",
  })[scene[0][0]];

const tokens = JSON.parse(fs.readFileSync(path.join(ROOT, "design/tokens.json"), "utf8"));
const SPRINGS = Object.fromEntries(
  Object.entries(tokens.spring)
    .filter(([k]) => !k.startsWith("$"))
    .map(([k, v]) => [k, { response: v.$value.duration, damping: 1 - v.$value.bounce }]),
);

// Every scene's column, stacked in one window; the painting is a canvas the timeline draws.
const scenes = TIMELINE.map(([name]) => {
  const html = BUILD[name]();
  const col = html.slice(html.indexOf('<div class="col">'), html.lastIndexOf("</div>"));
  const two = html.startsWith('<div class="ob two">') ? " two" : "";
  return `<div class="scene ob${two}" data-name="${name}">${col}</div>`;
});
const first = BUILD["1-welcome"]();
const shell = first
  .slice(0, first.indexOf('<div class="slot framed">'))
  .replace('class="ob two"', 'class="ob"');
const body = `${shell}<canvas id="paint" class="paint"></canvas>${scenes.join("")}</div>`;
const extra = `<style>
  .ob .paint { position: absolute; left: var(--l-panel-inset); top: var(--l-panel-inset); width: var(--l-onboarding-painting);
    height: calc(var(--l-onboarding-height) - 2 * var(--l-panel-inset)); border-radius: var(--r-lg); }
  .ob .scene.ob { position: absolute; inset: 0; pointer-events: none; background: transparent; border-radius: 0; }
  .ob .scene .col { will-change: transform; }
</style>`;

const RUNTIME = `
const T = SottoTextures, DPR = 2;
const TL = ${JSON.stringify(TIMELINE)}, SPR = ${JSON.stringify(SPRINGS)}, IMG = ${JSON.stringify(TIMELINE.map(IMAGE_OF))};
// closed-form spring from 0 to 1 (response = period, damping fraction)
function spring(name, t) {
  if (t <= 0) return 0;
  const { response, damping } = SPR[name], w = (2 * Math.PI) / response;
  if (damping >= 1) return 1 - (1 + w * t) * Math.exp(-w * t);
  const wd = w * Math.sqrt(1 - damping * damping);
  return 1 - Math.exp(-damping * w * t) * (Math.cos(wd * t) + ((damping * w) / wd) * Math.sin(wd * t));
}
const clamp = (v) => Math.min(Math.max(v, 0), 1);
const ease = (x) => 1 - (1 - clamp(x)) ** 3;
const easeIn = (x) => clamp(x) ** 2;
const scenes = [...document.querySelectorAll(".scene")];
const canvas = document.getElementById("paint");
const ctx = canvas.getContext("2d");
let W, H, imgs = {}, cells = {};
async function setup(palettes) {
  const r = canvas.getBoundingClientRect();
  W = canvas.width = Math.round(r.width * DPR); H = canvas.height = Math.round(r.height * DPR);
  for (const name of new Set(IMG)) {
    const im = new Image(); im.src = "file://${path.join(ROOT, "design/images")}/" + name + ".jpg"; await im.decode(); imgs[name] = im;
  }
  // the first painting's dither cells, at the drift's start (scale 1.04)
  const c = document.createElement("canvas"); c.width = W; c.height = H; drawPainting(c.getContext("2d"), IMG[0], 0);
  const still = new Image(); still.src = c.toDataURL(); await still.decode();
  cells.first = T.prepare(still, W, H, 3 * DPR, 3 * DPR); cells.palette = palettes[IMG[0]].palette;
  await document.fonts.ready;
}
// drift: scale 1.04 -> 1.0 and x -4 -> +4 pt over 24 s, ease-in-out (MOTION.md 5.2); t is seconds since its step began
function drawPainting(g, name, t) {
  const im = imgs[name], leg = Math.min(t / 24, 1), e = 0.5 - 0.5 * Math.cos(Math.PI * leg);
  const scale = 1.04 - 0.04 * e, dx = (-4 + 8 * e) * DPR;
  const s = Math.max(W / im.naturalWidth, H / im.naturalHeight) * scale;
  const dw = im.naturalWidth * s, dh = im.naturalHeight * s;
  g.drawImage(im, (W - dw) / 2 + dx, (H - dh) * 0.55, dw, dh);
}
function painting(t) {
  // which step's painting, and the crossfade into it
  let cur = 0;
  for (let i = 0; i < TL.length; i++) if (TL[i][1] <= t && (TL[i][2] === "step" || TL[i][2] === "first")) cur = i;
  const since = t - TL[cur][1];
  ctx.clearRect(0, 0, W, H);
  if (TL[cur][2] === "first") {
    drawPainting(ctx, IMG[cur], since);
    const p = ease((since - 0.15) / 0.9);
    if (p < 1) { const layer = T.layer(cells.first, T.dither, { palette: cells.palette, dissolve: p, under: null });
      // cells under p show the drifting painting already drawn; the rest show the dither
      ctx.drawImage(layer, 0, 0); }
    return;
  }
  let prev = cur - 1; while (prev > 0 && TL[prev][2] !== "step" && TL[prev][2] !== "first") prev--;
  const p = ease(since / 0.7);
  drawPainting(ctx, IMG[prev], t - TL[prev][1]);
  if (p >= 1) { drawPainting(ctx, IMG[cur], since); return; }
  // Bayer crossfade on a 3 pt grid: cells whose threshold is under p show the new painting
  const cw = 3 * DPR, path = new Path2D();
  for (let y = 0, j = 0; y < H; y += cw, j++) for (let x = 0, i = 0; x < W; x += cw, i++) if (T.bayer(i, j) < p) path.rect(x, y, cw + 1, cw + 1); // 1 px overlap: no antialiased seams
  ctx.save(); ctx.clip(path); drawPainting(ctx, IMG[cur], since); ctx.restore();
}
const set = (el, { o = 1, x = 0, y = 0, s = 1, b = 0 }) => {
  el.style.opacity = o; el.style.transform = "translate(" + x + "px," + y + "px) scale(" + s + ")"; el.style.filter = b > 0.05 ? "blur(" + b + "px)" : "none";
};
const parts = (scene) => ["prog", "title", "lede", "stage", "foot"].map((c) => scene.querySelector("." + c));
function column(t) {
  let cur = 0; for (let i = 0; i < TL.length; i++) if (TL[i][1] <= t) cur = i;
  const since = t - TL[cur][1], kind = TL[cur][2];
  scenes.forEach((s, i) => (s.style.display = i === cur || i === cur - 1 ? "block" : "none"));
  const A = cur > 0 ? parts(scenes[cur - 1]) : null, B = parts(scenes[cur]);
  if (kind === "first") {
    B.forEach((el, k) => { const p = spring("step", since - 0.25 - k * 0.024); set(el, { o: clamp((since - 0.25 - k * 0.024) / 0.22), y: 8 * (1 - p), b: 10 * (1 - clamp((since - 0.25 - k * 0.024) / 0.22)) }); });
    return { cur, since };
  }
  if (kind === "step") {
    const out = clamp(since / 0.16);
    A.forEach((el, k) => k === 4 ? set(el, { o: 1 - clamp(since / 0.16) }) : set(el, { o: 1 - easeIn(out), x: -16 * easeIn(out), b: 6 * out }));
    if (out >= 1) scenes[cur - 1].style.display = "none";
    B.forEach((el, k) => {
      const d = since - 0.06 - (k === 4 ? 0 : k * 0.024), f = clamp(d / 0.22);
      if (k === 4) set(el, { o: clamp((since - 0.08) / 0.16) });
      else set(el, { o: f, x: 24 * (1 - spring("step", d)), b: 10 * (1 - f) });
    });
  } else {
    // state change: header stays; stage and footer crossfade with a short blur
    const out = clamp(since / 0.12), inn = clamp((since - 0.04) / 0.18);
    A.forEach((el, k) => set(el, k < 3 ? { o: 0 } : { o: 1 - out, b: 4 * out }));
    B.forEach((el, k) => set(el, k < 3 ? {} : { o: inn, b: 6 * (1 - inn), s: kind === "card" && k === 3 ? 1 : 1 }));
    if (since > 0.3) scenes[cur - 1].style.display = "none";
  }
  return { cur, since };
}
function live(t, { cur, since }) {
  const s = scenes[cur];
  // waiting dots wave (1.2 s), all chips
  for (const d of document.querySelectorAll(".schip .dots")) [...d.children].forEach((i, k) => (i.style.opacity = 0.3 + 0.7 * (0.5 + 0.5 * Math.cos(2 * Math.PI * (t / 1.2 - k * 0.17)))));
  // meter (allowed): a voice-like level
  for (const bars of s.querySelectorAll(".meter48.live")) [...bars.children].forEach((i, k) => {
    const env = Math.sin((Math.PI * (k + 0.5)) / 42) ** 0.7, lvl = 0.5 + 0.5 * Math.abs(Math.sin(t * 7.3 + k * 0.9) * Math.sin(t * 2.1 + k * 0.37));
    i.style.height = Math.max(4, 100 * env * lvl * clamp((since - 0.3) / 0.3)) + "%";
  });
  // the Accessibility diagram's switch: on for 1.2 s of every 2.4 s while waiting
  if (s.dataset.name === "3-accessibility-waiting") { const sw = s.querySelector(".mini .mr:last-child .switch"); if (sw) sw.classList.toggle("on", (since % 2.4) > 0.6 && (since % 2.4) < 1.8); }
  // the granted moment: the tile's one give and the chip's check (Springs.grant)
  if (TL[cur][2] === "grant") {
    const tile = s.querySelector(".tile.on"); if (tile) tile.style.transform = "scale(" + (1 + 0.04 * Math.sin(Math.PI * clamp(since / 0.36))) + ")";
    const chip = s.querySelector(".schip.allowed"); if (chip) { const p = spring("grant", since - 0.04); chip.style.transform = "scale(" + (0.85 + 0.15 * p) + ")"; }
  }
  // the pill's waveform
  for (const w of s.querySelectorAll(".pill .wave")) [...w.children].forEach((i, k) => (i.style.height = 20 + 80 * Math.abs(Math.sin(t * 9 + k * 1.1) * Math.cos(t * 3 + k * 0.5)) + "%"));
  for (const p of s.querySelectorAll(".pill")) { const a = spring("appear", since); p.style.transform = "scale(" + (0.6 + 0.4 * a) + ")"; p.style.transformOrigin = "left center"; }
  // the card: grows from the pill's corner with Springs.morph, content blurring in
  if (TL[cur][2] === "card") { const c = s.querySelector(".mini-card"); const m = spring("morph", since);
    c.style.transformOrigin = "left top"; c.style.transform = "scale(" + (0.3 + 0.7 * m) + ")"; c.style.opacity = clamp(since / 0.12);
    [...c.children].forEach((el, k) => { const f = clamp((since - 0.12 - k * 0.024) / 0.2); el.style.opacity = f; el.style.filter = f < 1 ? "blur(" + 8 * (1 - f) + "px)" : "none"; }); }
  // done: rows stagger in, 32 ms apart
  if (s.dataset.name === "6-done") [...s.querySelectorAll(".drow")].forEach((r, k) => { const f = clamp((since - 0.25 - k * 0.032) / 0.22); r.style.opacity = f; r.style.transform = "translateY(" + 6 * (1 - spring("settle", since - 0.25 - k * 0.032)) + "px)"; });
}
globalThis.Study = { setup, frame(t) { painting(t); live(t, column(t)); } };
`;

(async () => {
  const palettes = JSON.parse(fs.readFileSync(path.join(ROOT, "design/treatment/palettes.json"), "utf8"));
  const browser = await chromium.launch(M.LAUNCH);
  const page = await browser.newPage({ viewport: { width: 1000, height: 700 }, deviceScaleFactor: 2 });
  const tmp = path.join(os.tmpdir(), "sotto-onboarding-study.html");
  fs.writeFileSync(tmp, M.page(MODE, body, extra));
  await page.goto(`file://${tmp}`, { waitUntil: "load" });
  await page.addScriptTag({ path: path.join(ROOT, "design/treatment/textures.js") });
  await page.addScriptTag({ content: RUNTIME });
  await page.evaluate((p) => globalThis.Study.setup(p), palettes);
  const el = await page.$(".ob");
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "sotto-study-"));
  const frames = Math.round(LENGTH * FPS);
  for (let i = 0; i < frames; i++) {
    await page.evaluate((t) => globalThis.Study.frame(t), i / FPS);
    await el.screenshot({ path: path.join(dir, `${String(i).padStart(4, "0")}.png`) });
  }
  await browser.close();
  const out = path.join(
    ROOT,
    "design/app/motion",
    `onboarding-study${MODE === "dark" ? "" : `-${MODE}`}.mp4`,
  );
  fs.mkdirSync(path.dirname(out), { recursive: true });
  execFileSync("ffmpeg", [
    "-y",
    "-loglevel",
    "error",
    "-framerate",
    String(FPS),
    "-i",
    path.join(dir, "%04d.png"),
    "-vf",
    "pad=ceil(iw/2)*2:ceil(ih/2)*2:color=black",
    "-c:v",
    "libx264",
    "-preset",
    "slow",
    "-crf",
    "27",
    "-pix_fmt",
    "yuv420p",
    "-movflags",
    "+faststart",
    out,
  ]);
  fs.rmSync(dir, { recursive: true });
  console.log(
    `wrote ${path.relative(ROOT, out)} (${(fs.statSync(out).size / 1e6).toFixed(2)} MB, ${frames} frames)`,
  );
})();
