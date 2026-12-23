// The animated textures of TEXTURES.md §4, as deterministic scenes: frame(name, t) draws scene `name` at t seconds,
// so record.cjs can step them at 30 fps. Open textures.html?scene=<name> in Chromium (started with
// --allow-file-access-from-files) to watch one loop in real time.
/* global SottoTextures */
const T = SottoTextures;
const DPR = 2;
const css = (name) => T.css(getComputedStyle(document.documentElement).getPropertyValue(name));

/** A slot `w` x `h` points of design/images/<image>.jpg, focal point `pos`. */
async function slot(image, w, h, pos) {
  const img = new Image();
  img.src = `../../images/${image}.jpg`;
  await img.decode();
  return { img, w: w * DPR, h: h * DPR, pos };
}
const cellsOf = (s, cell, glyph = false) =>
  T.prepare(s.img, s.w, s.h, (glyph ? 0.6 : 1) * cell * DPR, cell * DPR, s.pos);

/** Piecewise timeline helper: progress of t through [a, b], eased. */
const span = (t, a, b, ease = T.easeOut) => ease((t - a) / (b - a));

const SCENES = {
  // Onboarding develops: the step's painting starts as a 3 pt dither and dissolves into the raw painting.
  "dissolve-load": {
    image: ["onboard-1-welcome", 380, 506, "50% 60%"],
    length: 2.6,
    what: "Onboarding: 3 pt dither dissolves into the painting, 900 ms ease-out (held 450 ms here)",
    async setup(s) {
      this.cells = cellsOf(s, 3);
    },
    draw(ctx, t, p) {
      const progress = span(t, 0.45, 1.35);
      T.dither(ctx, this.cells, { palette: p.palette, dissolve: progress });
      return t < 0.45 ? "dither" : progress < 1 ? `${Math.round(progress * 100)}% painting` : "painting";
    },
  },
  // Set-up cover: hover reveals the painting (320 ms), leaving re-dithers (240 ms); finishing the step reveals it for good.
  "hover-setup": {
    image: ["setup-2-model", 220, 124, "50% 62%"],
    length: 3.2,
    what: "Set-up cover: hover 320 ms in, 240 ms out; done reveals the painting, 600 ms",
    async setup(s) {
      this.cells = cellsOf(s, 2);
    },
    draw(ctx, t, p) {
      let d = 0;
      let label = "rest";
      if (t >= 0.3 && t < 1.3) [d, label] = [span(t, 0.3, 0.62), "hover"];
      else if (t >= 1.3 && t < 1.8) [d, label] = [1 - span(t, 1.3, 1.54), "hover ends"];
      else if (t >= 2.1) [d, label] = [span(t, 2.1, 2.7), "step done"];
      T.dither(ctx, this.cells, { palette: p.palette, dissolve: d });
      return label;
    },
  },
  // Agent header: hover turns the dithered painting into glyphs (420 ms), leaving turns it back (300 ms).
  "hover-agent-ascii": {
    image: ["agent-codex", 360, 154, "50% 58%"],
    length: 3,
    what: "Agent header: hover dissolves the 2 pt dither into 6 pt glyphs, 420 ms in, 300 ms out",
    async setup(s, p) {
      const dc = cellsOf(s, 2);
      this.dithered = T.layer(dc, T.dither, { palette: p.palette });
      this.cells = cellsOf(s, 6, true);
    },
    draw(ctx, t, p) {
      let g = 0;
      let label = "rest";
      if (t >= 0.3 && t < 1.8) [g, label] = [span(t, 0.3, 0.72), "hover"];
      else if (t >= 1.8) [g, label] = [1 - span(t, 1.8, 2.1), "hover ends"];
      T.glyphs(ctx, this.cells, {
        low: p.low,
        high: p.high,
        paper: css("--bg-raised"),
        under: this.dithered,
        dissolve: 1 - g,
      });
      return label;
    },
  },
  // Listening: while the microphone test hears you, the onboarding painting grains up with your voice and the
  // threshold drifts, one turn per 4 s; when you stop it settles back to the painting.
  "drift-listening": {
    image: ["onboard-2-microphone", 380, 300, "50% 55%"],
    length: 6,
    what: "Mic test: drift, one turn per 4 s; spread 0.03 + 0.10 × level; settles in 600 ms",
    async setup(s) {
      this.cells = cellsOf(s, 3);
    },
    draw(ctx, t, p) {
      // a speech-like level: syllables under a phrase envelope, from 0.4 s to 4.6 s
      const on = t > 0.4 && t < 4.6;
      const phrase = on ? Math.sin((Math.PI * (t - 0.4)) / 4.2) ** 0.5 : 0;
      const level = phrase * (0.55 + 0.45 * Math.abs(Math.sin(t * 9.1) * Math.sin(t * 3.7 + 1)));
      const settle = t >= 4.6 ? span(t, 4.6, 5.2) : 0;
      const spread = on ? 0.03 + 0.1 * level : 0.03 * (1 - settle);
      const listen = span(t, 0.1, 0.5);
      const dissolve = t < 0.5 ? 1 - listen : settle;
      T.dither(ctx, this.cells, { palette: p.palette, spread, drift: (t / 4) % 1, dissolve });
      return on
        ? `listening, level ${level.toFixed(2)}`
        : t < 0.4
          ? "idle"
          : settle < 1
            ? "settling"
            : "idle";
    },
  },
  // Empty History: the glyphs type themselves in, in Bayer order, 900 ms.
  "empty-ascii-load": {
    image: ["empty-history", 360, 202, "50% 50%"],
    length: 2.4,
    what: "Empty History: 7 pt glyphs appear in Bayer order, 900 ms ease-out",
    async setup(s) {
      this.cells = cellsOf(s, 7, true);
      this.paper = document.createElement("canvas");
      this.paper.width = s.w;
      this.paper.height = s.h;
      const g = this.paper.getContext("2d");
      g.fillStyle = getComputedStyle(document.documentElement).getPropertyValue("--bg-raised");
      g.fillRect(0, 0, s.w, s.h);
    },
    draw(ctx, t, p) {
      const progress = span(t, 0.3, 1.2);
      T.glyphs(ctx, this.cells, {
        low: p.low,
        high: p.high,
        paper: css("--bg-raised"),
        under: this.paper,
        dissolve: 1 - progress,
      });
      return progress < 1 ? `${Math.round(progress * 100)}% typed` : "rest";
    },
  },
};

let current = null;
async function load(name, palettes) {
  const scene = SCENES[name];
  const [image, w, h, pos] = scene.image;
  const s = await slot(image, w, h, pos);
  await document.fonts.load('500 14px "JetBrains Mono"');
  const p = palettes[image];
  await scene.setup(s, p);
  const c = document.getElementById("c");
  c.width = s.w;
  c.height = s.h;
  c.style.width = `${s.w / DPR}px`;
  c.style.height = `${s.h / DPR}px`;
  document.getElementById("what").textContent = scene.what;
  current = { scene, ctx: c.getContext("2d"), p };
  return scene.length;
}
function frame(t) {
  const { scene, ctx, p } = current;
  ctx.clearRect(0, 0, ctx.canvas.width, ctx.canvas.height);
  const label = scene.draw(ctx, t, p);
  document.getElementById("when").textContent = `${t.toFixed(2)} s · ${label}`;
}
globalThis.Proto = { SCENES, load, frame };

// Watching in a browser: textures.html?scene=hover-setup loops the scene in real time.
const want = new URLSearchParams(location.search).get("scene");
if (want)
  fetch("../palettes.json")
    .then((r) => r.json())
    .then(async (pal) => {
      const length = await load(want, pal);
      const start = performance.now();
      const tick = () => {
        frame(((performance.now() - start) / 1000) % length);
        requestAnimationFrame(tick);
      };
      tick();
    });
