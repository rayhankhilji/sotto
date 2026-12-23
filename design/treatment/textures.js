// Sotto's image textures, the browser reference (design/treatment/TEXTURES.md). The same arithmetic as the Metal
// functions in apps/mac/Shaders/Textures.metal and TextureSpec in SottoKit: an ordered dither to the image's own
// palette, a halftone of rings and dots, and the image redrawn in glyphs, each able to dissolve in Bayer order
// into whatever is under it. It draws per cell on a 2D canvas, so one cell = one fillRect or one glyph.
//
// Used by the mockups (still frames: design/app/v4/mockups.cjs) and the motion prototype
// (design/treatment/proto/textures.html). Plain script: it sets globalThis.SottoTextures.

(() => {
  // The 8 x 8 Bayer matrix, row-major.
  const BAYER8 = [
    0, 32, 8, 40, 2, 34, 10, 42, 48, 16, 56, 24, 50, 18, 58, 26, 12, 44, 4, 36, 14, 46, 6, 38, 60, 28, 52, 20,
    62, 30, 54, 22, 3, 35, 11, 43, 1, 33, 9, 41, 51, 19, 59, 27, 49, 17, 57, 25, 15, 47, 7, 39, 13, 45, 5, 37,
    63, 31, 55, 23, 61, 29, 53, 21,
  ];
  /** The threshold of cell (x, y), in (0, 1). */
  const bayer = (x, y) => (BAYER8[(y & 7) * 8 + (x & 7)] + 0.5) / 64;
  const fract = (v) => v - Math.floor(v);
  const clamp01 = (v) => Math.min(Math.max(v, 0), 1);
  /** The glyphs by brightness, darkest first. */
  const GLYPHS = " .·:-=+*%#@";

  /** Standard easing for every dissolve: cubic ease-out, p = 1 - (1 - x)^3. */
  const easeOut = (x) => 1 - (1 - clamp01(x)) ** 3;

  const hex = (h) => {
    const v = Number.parseInt(h.replace("#", ""), 16);
    return [((v >> 16) & 255) / 255, ((v >> 8) & 255) / 255, (v & 255) / 255];
  };
  /** A CSS colour (any syntax the page understands) as r, g, b in 0...1. */
  function css(colour) {
    const c = document.createElement("canvas").getContext("2d");
    c.fillStyle = colour;
    c.fillRect(0, 0, 1, 1);
    const d = c.getImageData(0, 0, 1, 1).data;
    return [d[0] / 255, d[1] / 255, d[2] / 255];
  }
  const rgb = (c) => `rgb(${Math.round(c[0] * 255)} ${Math.round(c[1] * 255)} ${Math.round(c[2] * 255)})`;

  /**
   * The source drawn to `w` x `h` device pixels the way CSS object-fit: cover with `position` ("50% 62%") would, then
   * box-averaged into cells of `cw` x `ch` device pixels (cells at the right and bottom edge may be partial).
   */
  function prepare(img, w, h, cw, ch, position = "50% 50%") {
    const painting = document.createElement("canvas");
    painting.width = w;
    painting.height = h;
    const g = painting.getContext("2d", { willReadFrequently: true });
    const s = Math.max(w / img.naturalWidth, h / img.naturalHeight);
    const dw = img.naturalWidth * s;
    const dh = img.naturalHeight * s;
    const [px, py] = position.split(" ").map((p) => Number.parseFloat(p) / 100);
    g.imageSmoothingQuality = "high";
    g.drawImage(img, (w - dw) * px, (h - dh) * py, dw, dh);
    const data = g.getImageData(0, 0, w, h).data;
    const cols = Math.ceil(w / cw);
    const rows = Math.ceil(h / ch);
    const colour = new Float32Array(cols * rows * 3);
    for (let j = 0; j < rows; j++)
      for (let i = 0; i < cols; i++) {
        let r = 0;
        let gg = 0;
        let b = 0;
        let n = 0;
        const x1 = Math.min(w, Math.round((i + 1) * cw));
        const y1 = Math.min(h, Math.round((j + 1) * ch));
        for (let y = Math.round(j * ch); y < y1; y++)
          for (let x = Math.round(i * cw); x < x1; x++) {
            const k = (y * w + x) * 4;
            r += data[k];
            gg += data[k + 1];
            b += data[k + 2];
            n++;
          }
        const o = (j * cols + i) * 3;
        colour[o] = r / n / 255;
        colour[o + 1] = gg / n / 255;
        colour[o + 2] = b / n / 255;
      }
    return { painting, w, h, cw, ch, cols, rows, colour };
  }

  /** Rec. 601 luminance stretched so `low` maps to 0 and `high` to 1. */
  const stretched = (c, low, high) =>
    clamp01((0.299 * c[0] + 0.587 * c[1] + 0.114 * c[2] - low) / Math.max(high - low, 0.001));

  /** Cells whose (undrifted) threshold is under `dissolve` show `under` (a canvas the size of the slot). */
  function reveal(ctx, under, dissolve) {
    if (dissolve <= 0 || !under) return;
    ctx.drawImage(under, 0, 0);
  }

  /**
   * Ordered dither: each cell's colour pushed by its threshold, (fract(t + drift) - 0.5) * spread on every channel,
   * then the nearest palette colour (squared RGB distance).
   */
  function dither(
    ctx,
    cells,
    { palette, spread = 20 / 255, drift = 0, dissolve = 0, under = cells.painting },
  ) {
    const pal = palette.map((p) => (typeof p === "string" ? hex(p) : p));
    const fills = pal.map(rgb);
    reveal(ctx, under, dissolve);
    const { cols, rows, cw, ch, colour } = cells;
    for (let j = 0; j < rows; j++)
      for (let i = 0; i < cols; i++) {
        const t = bayer(i, j);
        if (t < dissolve) continue;
        const o = (j * cols + i) * 3;
        const push = (fract(t + drift) - 0.5) * spread;
        const r = colour[o] + push;
        const g = colour[o + 1] + push;
        const b = colour[o + 2] + push;
        let best = 0;
        let near = Number.POSITIVE_INFINITY;
        for (let k = 0; k < pal.length; k++) {
          const dr = r - pal[k][0];
          const dg = g - pal[k][1];
          const db = b - pal[k][2];
          const d = dr * dr + dg * dg + db * db;
          if (d < near) {
            near = d;
            best = k;
          }
        }
        ctx.fillStyle = fills[best];
        ctx.fillRect(
          Math.round(i * cw),
          Math.round(j * ch),
          Math.round((i + 1) * cw) - Math.round(i * cw),
          Math.round((j + 1) * ch) - Math.round(j * ch),
        );
      }
  }

  /**
   * Halftone: darkness 1 - stretched luminance in four steps, a hollow ring (under 0.35), then dots at 0.55, 0.8 and 1
   * of the full radius (0.34 cell) up to 0.55, 0.72 and above. Ink on paper.
   */
  function halftone(
    ctx,
    cells,
    { low = 0, high = 1, invert = false, ink, paper, dissolve = 0, under = cells.painting },
  ) {
    const { cols, rows, cw, colour } = cells;
    ctx.fillStyle = rgb(paper);
    ctx.fillRect(0, 0, cells.w, cells.h);
    reveal(ctx, under, dissolve);
    ctx.fillStyle = rgb(ink);
    ctx.strokeStyle = rgb(ink);
    ctx.lineWidth = Math.max(0.045 * cw, 1);
    const full = 0.34 * cw;
    for (let j = 0; j < rows; j++)
      for (let i = 0; i < cols; i++) {
        if (bayer(i, j) < dissolve) continue;
        const o = (j * cols + i) * 3;
        if (dissolve > 0) {
          ctx.fillStyle = rgb(paper);
          ctx.fillRect(i * cw, j * cw, cw, cw);
          ctx.fillStyle = rgb(ink);
        }
        let l = stretched([colour[o], colour[o + 1], colour[o + 2]], low, high);
        if (invert) l = 1 - l;
        const dark = 1 - l;
        const step = dark < 0.35 ? 0 : dark < 0.55 ? 1 : dark < 0.72 ? 2 : 3;
        ctx.beginPath();
        if (step === 0) {
          ctx.arc((i + 0.5) * cw, (j + 0.5) * cw, full, 0, Math.PI * 2);
          ctx.stroke();
        } else {
          ctx.arc((i + 0.5) * cw, (j + 0.5) * cw, full * [0.55, 0.8, 1][step - 1], 0, Math.PI * 2);
          ctx.fill();
        }
      }
  }

  /**
   * Glyphs: cells 0.6 as wide as tall. Stretched luminance ^ 1.4 picks the glyph (brightest last on dark paper,
   * reversed on light paper); the glyph wears the cell's own colour with saturation lifted 1.8 times, scaled by
   * 0.55 + 0.75 v on dark paper and 0.75 on light. JetBrains Mono Medium at the cell height.
   */
  function glyphs(
    ctx,
    cells,
    { low = 0, high = 1, paper, dissolve = 0, under = cells.painting, family = "JetBrains Mono" },
  ) {
    const { cols, rows, cw, ch, colour } = cells;
    const darkPaper = paper[0] + paper[1] + paper[2] < 384 / 255;
    ctx.fillStyle = rgb(paper);
    ctx.fillRect(0, 0, cells.w, cells.h);
    reveal(ctx, under, dissolve);
    ctx.font = `500 ${ch}px "${family}"`;
    ctx.textBaseline = "top";
    for (let j = 0; j < rows; j++)
      for (let i = 0; i < cols; i++) {
        if (bayer(i, j) < dissolve) continue;
        if (dissolve > 0) {
          ctx.fillStyle = rgb(paper);
          ctx.fillRect(Math.round(i * cw), Math.round(j * ch), Math.ceil(cw), Math.ceil(ch));
        }
        const o = (j * cols + i) * 3;
        const c = [colour[o], colour[o + 1], colour[o + 2]];
        const l = stretched(c, low, high) ** 1.4;
        const v = darkPaper ? l : 1 - l;
        const g = GLYPHS[Math.min(GLYPHS.length - 1, Math.floor(v * GLYPHS.length))];
        if (g === " ") continue;
        const grey = (c[0] + c[1] + c[2]) / 3;
        const k = darkPaper ? 0.55 + 0.75 * v : 0.75;
        ctx.fillStyle = rgb(c.map((x) => clamp01(clamp01(grey + (x - grey) * 1.8) * k)));
        ctx.fillText(g, i * cw, j * ch + ch * 0.06);
      }
  }

  /** A canvas holding one texture drawn over `cells` (so another texture can dissolve into it). */
  function layer(cells, draw, opts) {
    const c = document.createElement("canvas");
    c.width = cells.w;
    c.height = cells.h;
    draw(c.getContext("2d"), cells, opts);
    return c;
  }

  // ---------- the slot presets (TEXTURES.md §3): cells in points ----------
  const PRESETS = {
    dither: { kind: "dither", cell: 2 },
    "dither-onboarding": { kind: "dither", cell: 3 },
    halftone: { kind: "halftone", cell: 9 },
    glyphs: { kind: "glyphs", cell: 7 },
    "glyphs-hover": { kind: "glyphs", cell: 6 },
    raw: { kind: "raw", cell: 2 },
  };

  /**
   * Replace every <img data-tx> in `root` with a canvas drawn at the image's laid-out size and the page's device
   * pixel ratio. data-tx names a preset; data-image the palettes.json key. Colours for paper and ink come from CSS
   * custom properties on the slot (--tx-paper, --tx-ink), so the page decides them per theme.
   */
  async function applyAll(root, palettes) {
    const dpr = globalThis.devicePixelRatio || 1;
    await document.fonts.load('500 14px "JetBrains Mono"');
    for (const img of root.querySelectorAll("img[data-tx]")) {
      await img.decode();
      const preset = PRESETS[img.dataset.tx];
      if (!preset || preset.kind === "raw") continue;
      const box = img.getBoundingClientRect();
      const w = Math.round(box.width * dpr);
      const h = Math.round(box.height * dpr);
      const cellH = preset.cell * dpr;
      const cellW = preset.kind === "glyphs" ? cellH * 0.6 : cellH;
      const cells = prepare(img, w, h, cellW, cellH, getComputedStyle(img).objectPosition);
      const p = palettes[img.dataset.image] ?? { palette: ["000000", "FFFFFF"], low: 0, high: 1 };
      const style = getComputedStyle(img.parentElement);
      const paper = css(style.getPropertyValue("--tx-paper") || "black");
      const ink = css(style.getPropertyValue("--tx-ink") || "white");
      const canvas = document.createElement("canvas");
      canvas.width = w;
      canvas.height = h;
      canvas.className = img.className;
      canvas.style.cssText = "display:block;width:100%;height:100%";
      const ctx = canvas.getContext("2d");
      if (preset.kind === "dither") dither(ctx, cells, { palette: p.palette });
      if (preset.kind === "halftone") halftone(ctx, cells, { low: p.low, high: p.high, ink, paper });
      if (preset.kind === "glyphs") glyphs(ctx, cells, { low: p.low, high: p.high, paper });
      img.replaceWith(canvas);
    }
  }

  globalThis.SottoTextures = {
    BAYER8,
    GLYPHS,
    PRESETS,
    bayer,
    easeOut,
    hex,
    css,
    prepare,
    dither,
    halftone,
    glyphs,
    layer,
    applyAll,
  };
})();
