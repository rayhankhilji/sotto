// Sotto overlay v3.2 prototype (design/DIRECTION-v3.md §1–3, §6, §15). One virtual clock drives real spring
// integrators (token values from data.generated.js). The pill/card is ONE container on ONE spring: its frame
// (x, height, width, radius) is a single vector spring whose velocity survives every reversal. The shape is built
// from slices that only move by transform (corner discs, edge rects, hairline arcs), and the content sits at its
// final position, revealed through a counter-scaled clip: nothing reflows and nothing animates layout. Blur-in is
// a cross-fade between the sharp element and a pre-blurred copy, so only transform and opacity change per frame.
// §15: content is never outside its container. Card content rides the container (scaled from the anchor corner)
// on the pill-card morph; inside the card, what is about to be too big for its box leaves before the box shrinks,
// and new content arrives only into a box that already holds it.
//
// ?autoplay plays the tour; ?capture freezes the clock so record.cjs can step it frame by frame;
// ?camera frames the action (on by default with autoplay+capture); ?theme=light|dark forces the desktop.
(() => {
  const M = globalThis.SottoMotion;
  const D = globalThis.SOTTO_DATA;
  const qs = new URLSearchParams(location.search);
  const CAPTURE = qs.has("capture");
  const AUTOPLAY = qs.has("autoplay");
  const CAMERA = qs.has("camera") || (AUTOPLAY && CAPTURE && !qs.has("nocamera"));
  const FORCE_THEME = qs.get("theme");
  const NOHUD = qs.has("nohud"); // trace runs: no captions or key hints, only the product
  let reduce = matchMedia("(prefers-reduced-motion: reduce)").matches || qs.has("reduce");

  const SP = D.springs; // morph 0.42/0.12, appear 0.32/0.18, settle 0.32/0 (duration/bounce)
  const BAR = SP.meter; // critically damped: a bar never overshoots, never jitters, never snaps
  const CAM = { response: 1.1, dampingFraction: 1 };
  const FADE = { response: 0.15, dampingFraction: 1 }; // Reduce Motion
  const EASE_IN = M.bezier(0.4, 0, 1, 1);
  const EASE_OUT = M.bezier(0.22, 1, 0.36, 1);
  const clamp = (v, a, b) => Math.max(a, Math.min(b, v));

  // Geometry (points). The panel is fixed; the shape's bottom-left corner sits at (AX, AY) in it.
  const PW = 560;
  const PH = 660;
  const AX = 48;
  const AY = 612;
  const PILL_W = 40;
  const PILL_H = 112;
  const LOCK_H = 140;
  const CARD_W = 440;
  const ERR_W = 380;
  const SCREEN_H = 900;
  // Meter, tuned against the reference pill at the same scale (SPEC §3.2).
  const ICON = 20;
  // Meter (§15, tokens meter.*): eight bars, each a critically damped spring towards a smoothed band of the signal.
  const MT = D.meter;
  const DOT = MT.thickness;
  const PITCH = MT.pitch;
  const BARS = MT.bars;
  const COL = (BARS - 1) * PITCH + DOT;
  const ENV = [0.52, 0.72, 0.9, 1, 1, 0.9, 0.72, 0.52];
  // the wake's mark: the logo's own path, 0.42 of its 64-unit drawing
  const WAKE_K = 0.42;
  const WAKE_WAVE = `data:image/svg+xml,${encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" width="27" height="15" viewBox="5 15 64 35"><path d="M8 36 C12 12 20 12 24 36 C26.5 50 32 50 35 36 L40 36" fill="none" stroke="#fff" stroke-width="6.5" stroke-linecap="round" stroke-linejoin="round"/></svg>')}`;
  const WAKE_PX = (54 - 5) * WAKE_K; // the point's centre in the image
  const WAKE_PY = (36 - 15) * WAKE_K;
  const WAKE_SPLIT = 0.36; // when the point becomes the meter
  const SWING = SP.swing; // one swing past rest, then settled (tokens spring.swing)
  const AUDIO_HZ = 30; // the app gets ~30 level samples a second; the meter interpolates to display rate
  // Card content: blurs in over the morph's last 60%, 24 ms apart, at most 5 groups (§6).
  const STAGGER = 0.024;
  // §15: content leaves in OUT before its container gets smaller than it, and arrives only once the container is
  // larger than it; LEAD lets the appear spring start a frame early, while its opacity is still near zero.
  const OUT = 0.09;
  const LEAD = 1 / 60;
  const AGENTS = ["claude-code", "codex", "cursor", "gemini-cli"];
  const AGENT_NAME = {
    "claude-code": "Claude Code",
    codex: "Codex",
    cursor: "Cursor",
    "gemini-cli": "Gemini",
  };

  const $ = (s) => document.querySelector(s);
  const el = (tag, cls, html) => {
    const n = document.createElement(tag);
    if (cls) n.className = cls;
    if (html !== undefined) n.innerHTML = html;
    return n;
  };
  const esc = (s) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
  const byId = (id) => D.examples.find((e) => e.id === id);
  const px = (n) => `${n.toFixed(2)}px`;
  /** Composited layer for anything that moves per frame (not while capturing: stills re-raster at the camera's zoom). */
  const promote = (n, what = "transform") => {
    if (!CAPTURE) n.style.willChange = what;
    return n;
  };

  const screen = $("#screen");
  const panel = $("#panel");
  const clipEl = $("#clip");
  const clipIn = $("#clip-in");
  const pillEl = $("#pill");
  const cardEl = $("#card");
  const appEl = $("#app");
  panel.style.transformOrigin = `${AX}px ${AY}px`;
  if (CAPTURE) document.body.classList.add("capture");
  promote(panel, "transform, opacity");
  promote(clipEl);
  promote(clipIn);
  promote(cardEl);
  if (!CAPTURE) promote(screen);

  // ---------- icons: Sotto's own UI set and Simple Icons brand marks (design/icons) ----------
  // App tiles stand in for the installed app icons the Mac app shows. A brand Simple Icons doesn't carry (Apple's
  // Terminal) gets the neutral tile with a Sotto glyph, never a drawing of its logo.
  const uiIcon = (name, size, width = 1.6) =>
    `<svg width="${size}" height="${size}" viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="${width}" stroke-linecap="round" stroke-linejoin="round"><path d="${D.icons[name]}"/></svg>`;
  const markSvg = (slug, size, fill) =>
    `<svg width="${size}" height="${size}" viewBox="0 0 24 24"><path fill="${fill}" d="${D.marks[slug].path}"/></svg>`;
  const tile = (bg, inner) =>
    `<svg width="24" height="24" viewBox="0 0 48 48"><rect x="1" y="1" width="46" height="46" rx="11" fill="${bg}"/><rect x="1.5" y="1.5" width="45" height="45" rx="10.5" fill="none" stroke="rgb(255 255 255 / .18)"/><svg x="12" y="12" width="24" height="24" viewBox="0 0 24 24">${inner}</svg></svg>`;
  const ICONS = {
    ghostty: tile("#3551f3", `<path fill="#fff" d="${D.marks.ghostty.path}"/>`),
    cursor: tile("#0b0b0c", `<path fill="#fff" d="${D.marks.cursor.path}"/>`),
    terminal: tile(
      "#2c2c2e",
      `<g transform="scale(1.2)" fill="none" stroke="#e5e5ea" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><path d="${D.icons.agents}"/></g>`,
    ),
  };
  /** The agent's mark in the card's footer, mono in the text colour; Codex (no Simple Icons mark) is its tint ring. */
  const AGENT_MARK = { "claude-code": "claude", cursor: "cursor", "gemini-cli": "googlegemini" };
  const agentMark = (agent) =>
    AGENT_MARK[agent]
      ? markSvg(AGENT_MARK[agent], 16, "currentColor")
      : '<svg width="16" height="16" viewBox="0 0 16 16"><circle cx="8" cy="8" r="5.2" fill="none" stroke="var(--agent-codex)" stroke-width="2"/></svg>';
  const G = {
    chevL: uiIcon("chevronLeft", 15, 1.8),
    chevR: uiIcon("chevronRight", 15, 1.8),
    x: uiIcon("close", 14, 1.9),
    ret: uiIcon("returnKey", 13, 1.7),
    tab: uiIcon("tab", 14, 1.7),
    copy: uiIcon("copy", 18),
    redo: uiIcon("retry", 18),
    quote: uiIcon("said", 18),
    lock: '<svg width="14" height="16" viewBox="0 0 18 20"><path d="M4.5 8V5.8a4.5 4.5 0 0 1 9 0V8" fill="none" stroke="var(--overlay-accent)" stroke-width="2.2"/><rect x="1.5" y="8" width="15" height="11" rx="3" fill="var(--overlay-accent)"/></svg>',
    check:
      '<svg width="20" height="16" viewBox="0 0 20 16"><path d="M2.5 8.5l5 5L17.5 2.5" fill="none" stroke="var(--overlay-accent)" stroke-width="2.8" stroke-linecap="round" stroke-linejoin="round"/></svg>',
    micOff:
      '<svg width="20" height="22" viewBox="0 0 20 22" fill="none" stroke="var(--overlay-danger)" stroke-width="1.8" stroke-linecap="round"><rect x="6.5" y="1.5" width="7" height="12" rx="3.5"/><path d="M3 10.5a7 7 0 0 0 14 0M10 17.5v3M6.5 20.5h7"/><path d="M2 2l16 18" stroke-width="2"/></svg>',
    play: '<svg width="11" height="12" viewBox="0 0 11 12"><path d="M1.5 1.2v9.6c0 .5.5.8.9.5l7.6-4.8a.6.6 0 0 0 0-1L2.4.7c-.4-.3-.9 0-.9.5z" fill="#000"/></svg>',
  };

  /**
   * Inline SVG repaints whenever an ancestor's scale changes (the reveal scales every frame), so glyphs and icons
   * become <img> data URIs once their colours are resolved: an image layer is only moved by the compositor.
   */
  const cssVar = (name) => getComputedStyle(document.documentElement).getPropertyValue(name).trim();
  function svgToImg(root) {
    for (const s of root.querySelectorAll("svg")) {
      const color = getComputedStyle(s).color;
      let src = s.outerHTML
        .replace(/currentColor/g, color)
        .replace(/var\((--[a-z0-9-]+)\)/g, (_, v) => cssVar(v));
      if (!/xmlns=/.test(src)) src = src.replace("<svg", '<svg xmlns="http://www.w3.org/2000/svg"');
      const img = document.createElement("img");
      img.alt = "";
      img.className = "gi";
      img.width = s.width.baseVal.value;
      img.height = s.height.baseVal.value;
      img.src = `data:image/svg+xml,${encodeURIComponent(src)}`;
      s.replaceWith(img);
    }
  }

  // ---------- clock and timers ----------
  let now = 0;
  const timers = [];
  function after(sec, fn, keep = false) {
    timers.push({ at: now + sec, fn, keep });
  }
  function runTimers() {
    for (;;) {
      let best = -1;
      for (let i = 0; i < timers.length; i++)
        if (timers[i].at <= now && (best < 0 || timers[i].at < timers[best].at)) best = i;
      if (best < 0) return;
      const [t] = timers.splice(best, 1);
      t.fn();
    }
  }
  function clearTimers() {
    for (let i = timers.length - 1; i >= 0; i--) if (!timers[i].keep) timers.splice(i, 1);
  }

  // ---------- blur-in / blur-out, transform and opacity only ----------
  /**
   * Appears from blur `blur`, opacity 0, scale `scale` to rest on a spring; leaves to blur 6, opacity 0, scale
   * 0.96 over 160 ms ease-in. The blur is a cross-fade with a pre-blurred copy of the node (its filter never
   * changes, so it is rasterised once): per frame only the two opacities and one transform move.
   */
  class Fx {
    constructor(node, { blur = 10, scale = 0.97, shown = false, params = SP.appear, ghost = true } = {}) {
      this.node = node;
      this.blur = blur;
      this.scale = scale;
      this.params = params;
      this.p = new M.Spring(shown ? 1 : 0, params);
      this.shown = shown;
      this.pending = -1;
      this.out = null;
      this.extra = "";
      this.ghost = null;
      promote(node, "transform, opacity");
      if (ghost && blur > 0 && node.parentNode) {
        const g = node.cloneNode(true);
        g.removeAttribute("id");
        g.classList.add("ghost");
        g.setAttribute("aria-hidden", "true");
        g.style.filter = `blur(${(blur * 0.8).toFixed(1)}px)`;
        g.style.opacity = "0";
        node.after(promote(g, "transform, opacity"));
        this.ghost = g;
      }
    }
    in(delay = 0, params) {
      if (params) this.params = params;
      this.p.set(reduce ? FADE : this.params);
      if (this.out) {
        this.p.snap(this.out.o);
        this.out = null;
      }
      this.shown = true;
      this.pending = now + delay;
      return this;
    }
    snapIn() {
      this.shown = true;
      this.out = null;
      this.pending = -1;
      this.p.snap(1);
      return this;
    }
    leave(delay = 0, dur = OUT) {
      if (!this.shown && !this.out) return this;
      const cur = this.state();
      this.shown = false;
      this.pending = -1;
      this.out = { t0: now + delay, d: dur, o: cur.o, b: cur.b, s: cur.s };
      return this;
    }
    snapOut() {
      this.shown = false;
      this.out = null;
      this.pending = -1;
      this.p.snap(0);
      return this;
    }
    remove() {
      this.node.remove();
      this.ghost?.remove();
      fxs.delete(this);
    }
    get visible() {
      return this.shown || !!this.out;
    }
    step(dt) {
      if (this.pending >= 0 && now >= this.pending) {
        this.pending = -1;
        this.p.to(1);
      }
      if (!this.out) this.p.step(dt);
    }
    state() {
      if (this.out) {
        const k = clamp((now - this.out.t0) / (reduce ? 0.15 : this.out.d), 0, 1);
        const e = EASE_IN(k);
        if (k >= 1) {
          this.out = null;
          this.p.snap(0);
          return { o: 0, b: 0, s: 1 };
        }
        const tb = reduce ? 0 : 6;
        const ts = reduce ? 1 : 0.96;
        return {
          o: this.out.o * (1 - e),
          b: this.out.b + (tb - this.out.b) * e,
          s: this.out.s + (ts - this.out.s) * e,
        };
      }
      const p = this.p.value;
      const b = reduce ? 0 : this.blur;
      const s = reduce ? 1 : this.scale;
      return { o: clamp(p, 0, 1), b: Math.max(0, b * (1 - p)), s: s + (1 - s) * p };
    }
    apply() {
      const { o, b, s } = this.state();
      const k = this.ghost && this.blur > 0 ? clamp(b / this.blur, 0, 1) : 0;
      const tf = `${this.extra} scale(${s.toFixed(4)})`;
      this.node.style.opacity = (o * (1 - k)).toFixed(3);
      this.node.style.transform = tf;
      if (this.ghost) {
        // a blurred layer costs the compositor a filter pass every frame it is drawn, even nearly transparent:
        // below 2% it is not drawn at all
        const go = clamp(o * k * 1.25, 0, 1);
        this.ghost.style.opacity = go < 0.02 ? "0" : go.toFixed(3);
        this.ghost.style.transform = tf;
      }
    }
  }
  const fxs = new Set();
  const track = (fx) => {
    fxs.add(fx);
    return fx;
  };
  // Nodes that left are removed only once nothing is moving: a removal is a layout, and layout never runs mid-morph.
  const graveyard = new Set();
  let clearCard = false;
  function bury(fx) {
    if (!fx) return;
    fx.leave();
    graveyard.add(fx);
  }
  function retireCard() {
    card = null;
    clearCard = true;
  }
  function sweepGraveyard() {
    for (const f of graveyard)
      if (!f.visible) {
        f.remove();
        graveyard.delete(f);
      }
    if (clearCard && phase === "idle") {
      cardEl.innerHTML = "";
      clearCard = false;
    }
  }

  // ---------- one container, one spring ----------
  /**
   * The shape's frame as ONE vector spring: x, w, h and r share one stiffness and damping and are integrated
   * together, so size, position and radius can never drift onto different curves. `to()` changes only the
   * target: position and velocity carry through any reversal.
   */
  class FrameSpring {
    constructor(v, params) {
      this.keys = Object.keys(v);
      this.value = { ...v };
      this.target = { ...v };
      this.velocity = Object.fromEntries(this.keys.map((k) => [k, 0]));
      this.set(params);
    }
    set(params) {
      this.k = ((2 * Math.PI) / params.response) ** 2;
      this.c = (4 * Math.PI * params.dampingFraction) / params.response;
      return this;
    }
    to(target, params) {
      if (params) this.set(params);
      Object.assign(this.target, target);
      return this;
    }
    snap(v) {
      Object.assign(this.value, v);
      Object.assign(this.target, v);
      for (const k of Object.keys(v)) this.velocity[k] = 0;
      return this;
    }
    clone() {
      const c = Object.create(FrameSpring.prototype);
      Object.assign(c, this, {
        value: { ...this.value },
        target: { ...this.target },
        velocity: { ...this.velocity },
      });
      return c;
    }
    get resting() {
      return this.keys.every(
        (k) => Math.abs(this.target[k] - this.value[k]) < 0.05 && Math.abs(this.velocity[k]) < 0.5,
      );
    }
    step(dt) {
      if (this.resting) {
        Object.assign(this.value, this.target);
        for (const k of this.keys) this.velocity[k] = 0;
        return;
      }
      const n = Math.max(1, Math.ceil(dt * 1000));
      const h = dt / n;
      for (let i = 0; i < n; i++)
        for (const k of this.keys) {
          const a = -this.k * (this.value[k] - this.target[k]) - this.c * this.velocity[k];
          this.velocity[k] += a * h;
          this.value[k] += this.velocity[k] * h;
        }
    }
  }

  // ---------- §15: the container decides when content may show ----------
  /** True when box b (panel points) lies inside the rounded rect of frame f, corners included, with a margin. */
  function contains(f, b, m = 2) {
    const L = f.x;
    const R = f.x + f.w;
    const B = AY;
    const T = AY - f.h;
    const rr = Math.max(0, Math.min(f.r, f.w / 2, f.h / 2));
    const x0 = b.x - m;
    const x1 = b.x + b.w + m;
    const y0 = b.y - m;
    const y1 = b.y + b.h + m;
    if (x0 < L || x1 > R || y0 < T || y1 > B) return false;
    for (const [qx, qy] of [
      [x0, y0],
      [x1, y0],
      [x0, y1],
      [x1, y1],
    ]) {
      const cx = clamp(qx, L + rr, R - rr);
      const cy = clamp(qy, T + rr, B - rr);
      if ((qx - cx) ** 2 + (qy - cy) ** 2 > rr * rr) return false;
    }
    return true;
  }
  /** The container's future: the same spring run ahead from its current position and velocity. */
  function predict(target, params, T = 1.2) {
    const s = shape.clone().to(target, params);
    const out = [];
    const dt = 1 / 240;
    for (let t = 0; t <= T; t += dt) {
      out.push({ t, ...s.value });
      s.step(dt);
    }
    return out;
  }
  /** A node's laid-out box in panel points (offsets ignore transforms), shifted by dy. */
  function boundsOf(node, dy = 0) {
    let x = 0;
    let y = 0;
    let n = node;
    while (n && n !== clipIn) {
      x += n.offsetLeft;
      y += n.offsetTop;
      n = n.offsetParent;
    }
    return { x, y: y + dy, w: node.offsetWidth, h: node.offsetHeight };
  }
  /** Card content rides the container: it is scaled from the anchor corner by the container's width over the
   *  card's, so it is inside the shape on every frame (§15). Each group arrives, in order and STAGGER apart, once
   *  that scale is past ARRIVE, when the text is close to its size and the container is nearly the card. */
  const ARRIVE = 0.8;
  function arriveWith(groups, frames, W, tMin = 0) {
    const f = frames.find((q) => q.w / W >= ARRIVE);
    const t0 = Math.max(tMin, (f ? f.t : 0) - LEAD);
    groups.forEach((g, i) => {
      g.fx.in(t0 + STAGGER * i);
    });
    // the fade over the prompt's overflow is surface on surface: fully there before any prompt line can show
    after(t0, () => setBfade(true));
  }
  function setBfade(on) {
    if (card) card.bfadeOn = on;
  }
  /** Moves the container, but only once every visible group is out: each leaves now (OUT), and the spring is held
   *  just long enough that it never gets smaller than a group that is still showing. Returns the hold. */
  let shapeTicket = 0;
  let holdUntil = 0;
  function moveShape(target, params, leaving = [], name = null) {
    const vis = leaving.filter((g) => g.fx.visible && g.fx.state().o > 0.01);
    for (const g of leaving) g.fx.leave(0, OUT);
    let hold = 0;
    if (vis.length && !reduce) {
      const frames = predict(target, params);
      let tx = Number.POSITIVE_INFINITY;
      for (const g of vis) {
        const f = frames.find((fr) => !contains(fr, g.b, 0));
        if (f) tx = Math.min(tx, f.t);
      }
      hold = Math.max(0, OUT - tx);
    }
    const ticket = ++shapeTicket;
    if (name) startMorph(name); // the morph (and the trace's window) starts with the hold, not after it
    const go = () => {
      if (ticket !== shapeTicket) return;
      shape.to(target, params);
    };
    holdUntil = now + hold;
    if (hold > 0) after(hold, go);
    else go();
    return hold;
  }
  function setShape(target, params) {
    shapeTicket++;
    shape.to(target, params);
  }

  // ---------- slices: a rounded rect that changes size by transform alone ----------
  const R0 = 24; // slice radius; smaller radii scale the corner pieces down
  /** Opaque fill: four corner discs and two crossing rects. Overlaps are invisible because the colour is solid. */
  class SliceFill {
    constructor(parent, color, cls = "") {
      this.root = el("div", `slices ${cls}`);
      this.discs = [0, 1, 2, 3].map(() => promote(el("i", "disc")));
      this.rects = [0, 1].map(() => promote(el("i", "rect")));
      for (const n of [...this.discs, ...this.rects]) n.style.background = color;
      this.root.append(...this.rects, ...this.discs);
      parent.append(this.root);
    }
    set(x, y, w, h, r) {
      const rr = Math.max(0.01, Math.min(r, w / 2, h / 2));
      const s = rr / R0;
      const c = [
        [x + rr, y + rr],
        [x + w - rr, y + rr],
        [x + rr, y + h - rr],
        [x + w - rr, y + h - rr],
      ];
      this.discs.forEach((d, i) => {
        d.style.transform = `translate(${px(c[i][0] - R0)}, ${px(c[i][1] - R0)}) scale(${s.toFixed(4)})`;
      });
      // the rects reach 0.5 pt into the discs, so no antialiased seam shows where they meet at a fractional pixel
      const o = Math.min(0.5, rr);
      this.rects[0].style.transform = `translate(${px(x)}, ${px(y + rr - o)}) scale(${(w / 100).toFixed(4)}, ${(Math.max(0, h - 2 * rr + 2 * o) / 100).toFixed(4)})`;
      this.rects[1].style.transform = `translate(${px(x + rr - o)}, ${px(y)}) scale(${(Math.max(0, w - 2 * rr + 2 * o) / 100).toFixed(4)}, ${(h / 100).toFixed(4)})`;
    }
  }
  /** 1 pt hairline: four quarter arcs and four edge lines that meet without overlapping. */
  class SliceEdge {
    constructor(parent, color) {
      this.root = el("div", "slices");
      // a quarter arc is a 24 pt box with two borders and one fully rounded corner: no clipping, so moving it
      // never repaints
      this.arcs = ["tl", "tr", "bl", "br"].map((c) => {
        const a = promote(el("i", `arc ${c}`));
        a.style.borderColor = color;
        return a;
      });
      this.lines = ["hl", "hl", "vl", "vl"].map((c) => promote(el("i", c)));
      for (const n of this.lines) n.style.background = color;
      this.root.append(...this.arcs, ...this.lines);
      parent.append(this.root);
    }
    set(x, y, w, h, r) {
      const rr = Math.max(0.01, Math.min(r, w / 2, h / 2));
      const s = (rr / R0).toFixed(4);
      const at = [
        [x, y],
        [x + w - rr, y],
        [x, y + h - rr],
        [x + w - rr, y + h - rr],
      ];
      this.arcs.forEach((a, i) => {
        a.style.transform = `translate(${px(at[i][0])}, ${px(at[i][1])}) scale(${s})`;
      });
      const lw = (Math.max(0, w - 2 * rr) / 100).toFixed(4);
      const lh = (Math.max(0, h - 2 * rr) / 100).toFixed(4);
      this.lines[0].style.transform = `translate(${px(x + rr)}, ${px(y)}) scaleX(${lw})`;
      this.lines[1].style.transform = `translate(${px(x + rr)}, ${px(y + h - 1)}) scaleX(${lw})`;
      this.lines[2].style.transform = `translate(${px(x)}, ${px(y + rr)}) scaleY(${lh})`;
      this.lines[3].style.transform = `translate(${px(x + w - 1)}, ${px(y + rr)}) scaleY(${lh})`;
    }
  }
  /** A box whose visible height changes by a counter-scaled mask (a static mask-image, not overflow clipping:
   *  a scaled overflow clip repaints every frame, a mask layer is only scaled): content is laid out once. */
  function reveal(parent, x, y, w, hMax, cls = "") {
    const wrap = promote(el("div", `rv ${cls}`));
    Object.assign(wrap.style, { left: `${x}px`, top: `${y}px`, width: `${w}px`, height: `${hMax}px` });
    const inner = promote(el("div", "rv-in"));
    Object.assign(inner.style, { width: `${w}px`, height: `${hMax}px` });
    wrap.append(inner);
    parent.append(wrap);
    return {
      wrap,
      inner,
      hMax,
      set(h) {
        const s = clamp(h / hMax, 1e-3, 1);
        wrap.style.transform = `scaleY(${s.toFixed(5)})`;
        inner.style.transform = `scaleY(${(1 / s).toFixed(5)})`;
      },
    };
  }

  // ---------- the shape (drawn under and over the content), rim, camera ----------
  const shape = new FrameSpring({ x: AX, w: PILL_W, h: PILL_W, r: 20 }, SP.morph);
  const shadowFill = new SliceFill($("#sh-shadow"), "#000");
  const fill = new SliceFill($("#sh-fill"), "var(--overlay-surface)");
  const edge = new SliceEdge($("#sh-edge"), "var(--overlay-stroke)");
  const edgeRoot = promote($("#sh-edge"), "opacity");
  // The rim exists only at the pill's size: a rotating conic square seen through a capsule ring, plus a blurred
  // copy behind the fill. Rotation is a transform; level changes only its opacity.
  const ringEl = promote($("#sh-ring"), "opacity");
  const glowEl = promote($("#sh-glow"), "opacity");
  const ringConic = promote($("#sh-ring .conic"));
  const glowConic = promote($("#sh-glow .conic"));
  const panelFx = track(new Fx(panel, { blur: 0, scale: 0.96, ghost: false }));
  const rim = { op: new M.Spring(0, SP.settle), angle: 0, speed: 1 };
  const cam = {
    x: new M.Spring(720, CAM),
    y: new M.Spring(450, CAM),
    z: new M.Spring(1, CAM),
  };
  /** Lays the rim out for a pill of height h (once, when the pill arms; never per frame). */
  function sizeRim(h) {
    Object.assign(ringEl.style, { left: `${AX}px`, top: `${AY - h}px`, height: `${h}px` });
    Object.assign(glowEl.style, { left: `${AX - 3}px`, top: `${AY - h - 3}px`, height: `${h + 6}px` });
    rimH = h;
  }
  let rimH = PILL_H;

  // morph bookkeeping for the performance trace (performance.mark → the trace's user timing)
  let morphName = null;
  function startMorph(name) {
    if (morphName) performance.mark(`${morphName}-end`);
    morphName = name;
    performance.mark(`${name}-start`);
  }

  // ---------- state ----------
  let theme = "dark";
  let scene = null;
  let anchor = { left: 0, bottom: 0 };
  let phase = "idle"; // idle | listening | compiling | card | question | error | inserting | leaving
  let locked = false;
  let ph = PILL_H;
  let speakAt = -1;
  let voiceEnv = null;
  let voiceOn = false;
  let compileAt = -1;
  let maxCard = 520;
  const dots = [];
  const meter = { env: 0, hist: [] };
  const BAND_HZ = [1.9, 2.6, 1.3, 2.2, 1.7, 2.9, 1.5, 2.4]; // per-band texture, slow and incommensurate
  const pill = { icon: null, dots: null, lock: null, check: null };
  let card = null; // the open card's parts

  // ---------- scenes (backdrops + where the pill anchors) ----------
  const SCENES = {
    ghostty: {
      app: "Ghostty",
      icon: "ghostty",
      example: "pool-hall",
      history: ["platformer-jump", "pool-hall-followup"],
      ax: false,
    },
    cursor: {
      app: "Cursor",
      icon: "cursor",
      example: "platformer-jump",
      history: ["pool-hall-followup", "pool-hall"],
      ax: true,
    },
    terminal: {
      app: "Terminal",
      icon: "terminal",
      example: "share-question",
      history: [],
      ax: false,
      light: true,
    },
    silent: {
      app: "Ghostty",
      icon: "ghostty",
      example: null,
      history: [],
      ax: false,
      silent: true,
    },
  };

  function termWindow({ x, y, w, h, title, lightProfile, body }) {
    const n = el("div", `win term${lightProfile ? " light-profile" : ""}`);
    Object.assign(n.style, {
      left: `${x}px`,
      top: `${y}px`,
      width: `${w}px`,
      height: `${h}px`,
    });
    n.innerHTML = `<div class="bar"><div class="lights"><i></i><i></i><i></i></div>${esc(title)}</div><div class="out">${body}</div><div class="inbox"><span class="pre">&gt; </span><span class="caret"></span></div>`;
    return n;
  }

  function buildBackdrop(name) {
    appEl.innerHTML = "";
    const light = FORCE_THEME ? FORCE_THEME === "light" : !!SCENES[name].light;
    theme = light ? "light" : "dark";
    document.body.classList.toggle("light", light);
    $("#mb-app").textContent = SCENES[name].app;
    if (name === "ghostty" || name === "silent") {
      const win = { x: 250, y: 96, w: 940, h: 690 };
      appEl.append(
        termWindow({
          ...win,
          title: "pool-hall — claude — 118×34",
          lightProfile: light,
          body: `<span class="acc">~/code/pool-hall</span> <span class="grn">main</span> $ claude

<span class="dim">› add table lamps over each table and a cue rack on the back wall</span>

  Added TableLamp.ts (one SpotLight per table, warm 2700 K) and CueRack.ts,
  wired both into scene.ts. Dev build passes; no type errors.

<span class="dim">› the lamps should cast real shadows on the felt</span>

  Turned on castShadow for the table lamps and receiveShadow for the felt,
  shadow map 1024 per lamp. Frame time on the dev machine: unchanged.
`,
        }),
      );
      return {
        left: win.x + 16,
        bottom: win.y + win.h - 16,
        inbox: appEl.querySelector(".inbox"),
        kind: "term",
      };
    }
    if (name === "terminal") {
      const win = { x: 300, y: 130, w: 860, h: 600 };
      appEl.append(
        termWindow({
          ...win,
          title: "listkeeper — codex — 104×30",
          lightProfile: light,
          body: `<span class="acc">~/code/listkeeper</span> <span class="grn">main</span> % codex

<span class="dim">› the lists page should load faster</span>

  Added an index on lists(owner_id, updated_at) and paginated the query
  to 50 rows. Lists page p50 went from 840 ms to 120 ms locally.
`,
        }),
      );
      return {
        left: win.x + 16,
        bottom: win.y + win.h - 16,
        inbox: appEl.querySelector(".inbox"),
        kind: "term",
      };
    }
    // cursor: an editor with an agent panel; AX knows the chat input's frame
    const win = { x: 110, y: 70, w: 1220, h: 770 };
    const n = el("div", "win editor");
    Object.assign(n.style, {
      left: `${win.x}px`,
      top: `${win.y}px`,
      width: `${win.w}px`,
      height: `${win.h}px`,
    });
    const code = [
      '<span class="k">export class</span> <span class="f">Player</span> <span class="k">extends</span> Phaser.Physics.Arcade.Sprite {',
      '  <span class="k">private</span> jumpVelocity = <span class="n">-420</span>;',
      '  <span class="k">private</span> grounded = <span class="k">false</span>;',
      "",
      '  <span class="f">update</span>(keys: Controls) {',
      '    <span class="k">this</span>.grounded = <span class="k">this</span>.body.blocked.down;',
      '    <span class="k">if</span> (keys.jump.isDown && <span class="k">this</span>.grounded) {',
      '      <span class="k">this</span>.<span class="f">setVelocityY</span>(<span class="k">this</span>.jumpVelocity);',
      "    }",
      '    <span class="c">// TODO: jumps right at the ledge get eaten</span>',
      '    <span class="k">const</span> dir = keys.left.isDown ? <span class="n">-1</span> : keys.right.isDown ? <span class="n">1</span> : <span class="n">0</span>;',
      '    <span class="k">this</span>.<span class="f">setVelocityX</span>(dir * <span class="n">180</span>);',
      "  }",
      "}",
    ]
      .map((l, i) => `<span class="ln">${i + 12}</span>${l}`)
      .join("\n");
    n.innerHTML = `<div class="bar"><div class="lights"><i></i><i></i><i></i></div>moss-runner — Player.ts</div>
      <div class="tree"><div>▾ moss-runner</div><div>&nbsp;&nbsp;▸ assets</div><div>&nbsp;&nbsp;▾ src</div><div>&nbsp;&nbsp;&nbsp;&nbsp;Game.ts</div><div class="on">&nbsp;&nbsp;&nbsp;&nbsp;Player.ts</div><div>&nbsp;&nbsp;&nbsp;&nbsp;Level.ts</div><div>&nbsp;&nbsp;&nbsp;&nbsp;Controls.ts</div><div>&nbsp;&nbsp;package.json</div><div>&nbsp;&nbsp;vite.config.ts</div></div>
      <div class="code">${code}</div>
      <div class="chat"><div class="msg">make the level 2 platforms a bit wider</div><div class="reply">Widened the level 2 platforms from 96 to 128 px in Level.ts and moved the
two spike rows so the gaps stay the same.</div><div class="inbox">Message the agent</div></div>`;
    appEl.append(n);
    const inbox = n.querySelector(".inbox");
    // AX: 12 pt left of the focused input's frame, bottom-aligned
    const ibLeft = win.x + win.w - 400 + 16;
    const ibBottom = win.y + win.h - 16;
    return {
      left: ibLeft - 12 - PILL_W,
      bottom: ibBottom,
      inbox,
      kind: "chat",
    };
  }

  function setScene(name) {
    clearTimers();
    scene = { name, ...SCENES[name] };
    const a = buildBackdrop(name);
    anchor = a;
    panel.style.left = `${a.left - AX}px`;
    panel.style.top = `${a.bottom - AY}px`;
    maxCard = Math.min(520, 0.6 * SCREEN_H, a.bottom - 36);
    resetOverlay();
    camTo("pill", true);
  }

  function resetOverlay() {
    phase = "idle";
    locked = false;
    voiceOn = false;
    speakAt = -1;
    panelFx.snapOut();
    rim.op.snap(0);
    shape.snap({ x: AX, w: PILL_W, h: PILL_W, r: 20 });
    pillEl.innerHTML = "";
    cardEl.innerHTML = "";
    for (const f of [...fxs]) if (f !== panelFx && !f.aid) fxs.delete(f);
    graveyard.clear();
    clearCard = false;
    card = null;
    lines.length = 0;
    dots.length = 0;
  }

  // ---------- the pill ----------
  function dotsTop() {
    // centred between the icon and the bottom padding (or the lock)
    const bottom = locked ? ph - 12 - 16 : ph - 10;
    return (10 + ICON + bottom) / 2 - COL / 2;
  }
  /** Pill content sits at its final place in panel coordinates; the growing shape reveals it. */
  function buildPill() {
    pillEl.innerHTML = "";
    Object.assign(pillEl.style, { left: `${AX}px`, top: `${AY - ph}px`, height: `${ph}px` });
    const icon = el("div", "icon", ICONS[scene.icon]);
    icon.style.top = "11px";
    const col = el("div", "glyph meter");
    Object.assign(col.style, { top: "0px", height: `${ph}px` });
    dots.length = 0;
    const top = dotsTop();
    for (let i = 0; i < BARS; i++) {
      // a bar is two caps and a middle: only the middle stretches, so its ends stay round at any zoom
      const bar = promote(el("div", "bar"), "transform, opacity");
      bar.style.top = `${top + i * PITCH}px`;
      const glow = promote(el("i", "bglow"), "transform, opacity");
      const mid = promote(el("i", "bmid"));
      const cl = promote(el("i", "bcap l"));
      const cr = promote(el("i", "bcap r"));
      bar.append(glow, mid, cl, cr);
      col.append(bar);
      dots.push({ node: bar, glow, mid, cl, cr, w: new M.Spring(MT.rest, BAR), o: 0.5, y: 0 });
    }
    // the wake: the Settle line swings once and settles into its point, and the point becomes the meter
    const wake = promote(el("div", "wake"), "transform, opacity");
    wake.style.top = `${top + COL / 2 - WAKE_PY}px`;
    const wave = promote(el("img", "wave"), "transform, opacity");
    wave.src = WAKE_WAVE;
    wave.alt = "";
    const pt = promote(el("i", "wpt"), "transform, opacity");
    wake.append(wave, pt);
    const lock = el("div", "glyph", G.lock);
    lock.style.top = `${ph - 12 - 16}px`;
    const check = el("div", "glyph", G.check);
    check.style.top = `${top + COL / 2 - 8}px`;
    pillEl.append(icon, col, lock, check, wake);
    svgToImg(pillEl);
    pill.wakeEl = { root: wake, wave, pt, t0: -1 };
    pill.icon = track(new Fx(icon));
    pill.dots = track(new Fx(col, { ghost: false }));
    pill.lock = track(new Fx(lock, { scale: 0.7 }));
    pill.check = track(new Fx(check, { scale: 0.5 }));
  }
  const PILL_FRAME = () => ({ x: AX, w: PILL_W, h: ph, r: 20 });
  const CIRCLE = { x: AX, w: PILL_W, h: PILL_W, r: 20 };

  function arm(lock) {
    if (phase !== "idle") return;
    clearTimers();
    phase = "listening";
    locked = lock;
    ph = lock ? LOCK_H : PILL_H;
    cardEl.innerHTML = "";
    card = null;
    buildPill();
    sizeRim(ph);
    // a 40 pt circle at the anchor stretches to full height (small-part spring: a hint of give)
    shape.snap(CIRCLE);
    setShape(PILL_FRAME(), reduce ? SP.settle : SP.appear);
    startMorph("arm");
    panelFx.in(0, SP.settle);
    pill.icon.in(0.08);
    if (reduce) pill.dots.in(0.104);
    else {
      startWake(0.06);
      pill.dots.in(WAKE_SPLIT, SP.settle);
    }
    if (lock) pill.lock.in(0.128);
    const ex = scene.example ? byId(scene.example) : null;
    voiceEnv = ex ? M.speechEnvelope(ex.utterance, { rate: 1.45, hz: AUDIO_HZ, seed: 11 }) : null;
    voiceOn = true;
    speakAt = now + 0.35;
    rim.speed = 1;
    camTo("pill");
  }

  // ---------- the wake (§15): the Settle line swings once and settles into the point, which becomes the meter ----
  const wakeSwing = new M.Spring(0, SWING);
  const fan = new M.Spring(1, SP.appear);
  function startWake(delay) {
    const w = pill.wakeEl;
    w.t0 = now + delay;
    wakeSwing.snap(-18);
    fan.snap(0);
    after(delay, () => wakeSwing.to(0));
    after(delay + WAKE_SPLIT, () => fan.to(1));
  }
  function renderWake() {
    const w = pill.wakeEl;
    if (!w || w.t0 < 0) return;
    const t = now - w.t0;
    if (t > 0.7) {
      w.wave.style.opacity = "0";
      w.pt.style.opacity = "0";
      w.t0 = -1;
      return;
    }
    const a = clamp(t / 0.06, 0, 1);
    // the line pulls into its point from the left: scaleX about the point
    const pull = EASE_IN(clamp((t - 0.24) / 0.14, 0, 1));
    // (never scale 0: a layer scaled to nothing is re-rastered when it comes back)
    w.wave.style.transform = `rotate(${wakeSwing.value.toFixed(2)}deg) scaleX(${Math.max(0.04, 1 - pull).toFixed(4)})`;
    // as the line pulls in, the point slides to the pill's centre line, where the meter will be
    w.root.style.transform = `translateX(${px((PILL_W / 2 - 8.5 - WAKE_PX) * EASE_OUT(clamp((t - 0.24) / 0.16, 0, 1)))})`;
    w.wave.style.opacity = (a * (1 - pull)).toFixed(3);
    // the point holds, then gives itself to the meter's two middle bars
    const give = clamp((t - WAKE_SPLIT) / 0.12, 0, 1);
    w.pt.style.transform = `scale(${(1 - 0.45 * give).toFixed(3)})`;
    w.pt.style.opacity = (a * (1 - give)).toFixed(3);
  }

  function cancelPill() {
    phase = "leaving";
    voiceOn = false;
    rim.op.to(0);
    closePill("cancel");
    after(0.32, () => {
      phase = "idle";
    });
  }

  function release() {
    if (phase !== "listening") return;
    voiceOn = false;
    const ex = scene.example ? byId(scene.example) : null;
    if (!ex) {
      // nothing came through the microphone: say so right away
      phase = "compiling";
      compileAt = now;
      after(0.28, () => toCard("error"));
      after(0.05, () => camTo("card", false, [ERR_W, 250]));
      return;
    }
    phase = "compiling";
    compileAt = now;
    rim.speed = 2;
    const kind = ex.kind === "question" ? "question" : "prompt";
    after(0.9, () => camTo("card", false, kind === "question" ? [CARD_W, 300] : [CARD_W, estimateCardH(ex)]));
    after(1.6, () => toCard(kind));
  }

  // ---------- camera ----------
  function camTo(what, snap = false, size) {
    if (!CAMERA) return;
    let fx;
    let fy;
    let z;
    if (what === "pill") {
      fx = anchor.left + 20 + 60;
      fy = anchor.bottom - 70;
      z = 2.3;
    } else {
      const [w, h] = size;
      fx = anchor.left + w / 2;
      fy = anchor.bottom - h / 2;
      z = clamp(Math.min((0.86 * 900) / (h + 40), (0.62 * 1440) / w), 1.2, 2.1);
    }
    const hx = 720 / z;
    const hy = 450 / z;
    fx = clamp(fx, hx, 1440 - hx);
    fy = clamp(fy, hy, 900 - hy);
    for (const [s, v] of [
      [cam.x, fx],
      [cam.y, fy],
      [cam.z, z],
    ]) {
      if (snap) s.snap(v);
      else s.to(v);
    }
  }

  // ---------- voice ----------
  function levelAt(t) {
    if (!voiceOn || speakAt < 0 || now < speakAt) return 0;
    if (scene.silent || !voiceEnv) return 0.015 + 0.01 * Math.sin(t * 13.1);
    const x = (t - speakAt) * voiceEnv.hz;
    const i = Math.floor(x);
    const s = voiceEnv.samples;
    if (i < 0 || i + 1 >= s.length) return 0.02;
    return s[i] + (s[i + 1] - s[i]) * (x - i);
  }

  // ---------- the card ----------
  const lines = []; // underline tweens of the visible page
  function measureText(text, font) {
    measureText.c ??= document.createElement("canvas").getContext("2d");
    measureText.c.font = font;
    return measureText.c.measureText(text).width;
  }

  /** The prompt as rendered for the agent, in plain SF text: real line breaks, hanging "- " bullets,
   *  each added term's words in spans so their underline can be measured per line. */
  function promptHtml(text, terms) {
    const lower = text.toLowerCase();
    const ranges = [];
    for (const t of terms) {
      const at = lower.indexOf(t.term.toLowerCase());
      if (at >= 0) ranges.push({ a: at, b: at + t.term.length });
    }
    const indent = measureText("- ", '400 15px "SF Stand-in"');
    let off = 0;
    let html = "";
    for (const line of text.split("\n")) {
      const base = off;
      off += line.length + 1;
      if (!line.trim()) {
        html += '<span class="gap"></span>';
        continue;
      }
      let inner = "";
      let i = 0;
      while (i < line.length) {
        const r = ranges.find((x) => base + i >= x.a && base + i < x.b);
        if (r) {
          const end = Math.min(line.length, r.b - base);
          const words = line.slice(i, end).split(/(\s+)/);
          inner += `<span class="tm" data-t="${ranges.indexOf(r)}">${words
            .map((w) => (/^\s+$/.test(w) ? w : `<span class="tw">${esc(w)}</span>`))
            .join("")}</span>`;
          i = end;
        } else {
          let end = line.length;
          for (const x of ranges) if (x.a > base + i && x.a < base + end) end = x.a - base;
          inner += esc(line.slice(i, end));
          i = end;
        }
      }
      const bullet = /^- /.test(line);
      html += `<div style="${bullet ? `padding-left:${indent}px;text-indent:${-indent}px` : ""}">${inner}</div>`;
    }
    return html;
  }

  function estimateCardH(ex) {
    // only for camera framing before the card exists; the card measures itself
    const said = Math.min(3, Math.ceil(ex.utterance.length / 52));
    const body = Math.ceil(ex.renders[ex.agent].length / 50) * 21;
    const t = 28 + said * 21;
    return Math.min(maxCard, 68 + t + 16 + body + 100);
  }

  function pagesFor() {
    const ids = [...scene.history, scene.example];
    return ids.map((id) => ({ ex: byId(id), agent: byId(id).agent }));
  }

  // ---------- the card ----------
  // Layout happens once per state change (card built, page swapped, Show all). Between those, only springs move:
  //   shape  – the container frame (one vector spring)
  //   top    – where the top group (header, what you said, the prompt) sits; it follows the top edge on every
  //            height change, so the edge nearest the pill (the bottom) stays put
  //   sayH   – the transcript box height; the prompt rides below it
  // The bottom group (hint, footer, the fade that hides prompt overflow) never moves.
  const SAY_MAX = 360;
  const BODY_TOP = 68; // header 20 + 32 + 16
  const FOOT_SPACE = 100; // 12 + hint 18 + 12 + footer 36 + 20 + the 2 pt the hint needs

  function newCardShell(W) {
    cardEl.innerHTML = "";
    cardEl.style.width = `${W}px`;
    const gtop = promote(el("div", "gtop"));
    const gbot = el("div", "gbot");
    cardEl.append(gtop, gbot);
    return { gtop, gbot };
  }
  /** Positions the card for height H: its box top, the bottom group, the body. Absolute positions on screen stay. */
  function placeCard(H) {
    card.H = H;
    card.layoutTop = AY - H;
    cardEl.style.top = `${card.layoutTop}px`;
    cardEl.style.height = `${H}px`;
  }

  function buildPromptCard() {
    const pages = pagesFor();
    const idx = pages.length - 1;
    const { gtop, gbot } = newCardShell(CARD_W);
    cardEl.style.left = `${AX}px`;
    // header
    const hdr = el("div", "blk");
    Object.assign(hdr.style, { top: "20px", width: "400px", height: "32px" });
    const count = el("div", "count");
    const pager = el("div", "pager");
    pager.innerHTML = G.chevL;
    pager.append(count);
    pager.insertAdjacentHTML("beforeend", G.chevR);
    const close = el("div", "close", G.x);
    Object.assign(close.style, { right: "0px", top: "2px" });
    hdr.append(pager, close);
    // what you said: a slice box whose height springs, the text revealed through a clip
    const saidG = el("div", "blk saidg");
    Object.assign(saidG.style, { top: `${BODY_TOP}px`, width: "400px", height: "91px" });
    const saidBg = new SliceFill(saidG, "var(--overlay-raised)");
    const saidRv = reveal(saidG, 16, 14, 368, SAY_MAX, "said-rv");
    const more = promote(el("div", "more", "Show all"), "transform, opacity");
    // a soft edge on the reveal: lines being uncovered fade in instead of showing sliced glyphs
    const feather = promote(el("i", "feather"));
    saidG.append(feather, more);
    // the prompt
    const body = promote(el("div", "body"));
    body.style.height = `${maxCard}px`;
    gtop.append(hdr, saidG, body);
    // bottom group
    const bfade = promote(el("div", "bfade"), "opacity");
    const hint = el("div", "hint", "Press Return to insert");
    const foot = el("div", "foot");
    foot.style.width = "400px";
    const agentBg = new SliceFill(foot, "var(--overlay-raised)");
    const name = el("div", "name");
    name.style.left = "36px";
    // the agent's brand mark: it flips edge-on and back when the agent changes
    const markEl = promote(el("div", "amark"));
    const tabKc = promote(el("span", "kc", G.tab));
    const icons = promote(el("div", "icons"));
    const ibs = [G.copy, G.redo, G.quote].map((g) => {
      const b = el("div", "ib", g);
      const hov = promote(el("i", "hov"), "opacity");
      b.prepend(hov);
      return b;
    });
    icons.append(...ibs);
    const primBg = new SliceFill(foot, "var(--overlay-primary)");
    const lab = promote(el("div", "lab"));
    const retKc = el("span", "kc on-primary", G.ret);
    foot.append(markEl, name, tabKc, icons, lab, retKc);
    gbot.append(bfade, hint, foot);
    svgToImg(cardEl);
    // every agent's mark, resolved to an image once, so the flip only swaps a source
    const markSrc = {};
    for (const a of Object.keys(AGENT_NAME)) {
      const probe = el("div", "", agentMark(a));
      foot.append(probe);
      svgToImg(probe);
      markSrc[a] = probe.firstChild;
      probe.remove();
    }

    card = {
      kind: "prompt",
      w: CARD_W,
      x: AX,
      pages,
      idx,
      gtop,
      gbot,
      hdr,
      count,
      saidG,
      saidBg,
      saidRv,
      more,
      feather,
      body,
      bfade,
      hint,
      foot,
      agentBg,
      name,
      tabKc,
      icons,
      ibs,
      flashAt: ibs.map(() => -9),
      primBg,
      lab,
      retKc,
      expanded: false,
      textFx: null,
      page: null,
      pageFx: null,
      sayLayout: 0,
      top: new M.Spring(0, SP.morph),
      sayH: new M.Spring(0, SP.morph),
      nameW: new M.Spring(0, SP.settle),
      markEl,
      markSrc,
      markAgent: null,
      flip: new M.Spring(0, { response: 0.26, dampingFraction: 0.86 }),
      flipTo: null,
      primW: new M.Spring(0, SP.settle),
      fx: {
        hdr: track(new Fx(hdr)),
        said: track(new Fx(saidG, { ghost: false })),
        foot: track(new Fx(foot, { ghost: false })),
        hint: track(new Fx(hint, { scale: 1 })),
      },
      countFx: null,
      nameFx: null,
      labFx: null,
      sendLabel: false,
    };
    setCount(true);
    setAgentName(true);
    setPrimary(false, true);
    showPage("initial");
    return card;
  }

  /** Swaps a label: the old one is out (OUT) before the new one arrives at `delay`. */
  function swapText(container, text, oldFx, snap, delay = OUT) {
    const span = el("span", "", esc(text));
    container.append(span);
    if (oldFx) {
      bury(oldFx);
    }
    const fx = track(new Fx(span, { blur: 6, scale: 1 }));
    if (snap) fx.snapIn();
    else fx.in(delay, SP.settle);
    return fx;
  }
  function setCount(snap) {
    card.countFx = swapText(card.count, `${card.idx + 1} / ${card.pages.length}`, card.countFx, snap);
  }
  function setAgentName(snap) {
    const agent = card.pages[card.idx].agent;
    const label = AGENT_NAME[agent];
    if (!snap && card.nameFx?.node.textContent === label) return; // same agent: nothing to swap
    const w = 22 + measureText(label, '500 15px "SF Stand-in"');
    swapChip(card.name, label, "nameFx", card.nameW, w, snap);
    setMark(agent, snap);
  }
  /** The brand mark flips once on an agent switch: edge-on, the new mark, back (§15). Swapped in place under Reduce
   *  Motion. */
  function setMark(agent, snap) {
    if (snap || reduce || !card.markAgent) {
      card.markEl.replaceChildren(card.markSrc[agent].cloneNode());
      card.markAgent = agent;
      card.flip.snap(0);
      card.flipTo = null;
      return;
    }
    card.flip.snap(0).to(180);
    card.flipTo = agent;
  }
  function setPrimary(send, snap) {
    card.sendLabel = send;
    const label = send ? "Insert and send" : "Insert";
    const w = 18 + measureText(label, '500 15px "SF Stand-in"') + 12 + 26 + 8;
    swapChip(card.lab, label, "labFx", card.primW, w, snap);
  }
  /** A chip whose label changes: a wider chip grows first and the label arrives once it fits; a narrower one waits
   *  until the old label is out, then shrinks. The label is never outside its chip. */
  function swapChip(node, label, key, width, w, snap) {
    if (snap) {
      card[key] = swapText(node, label, card[key], true);
      width.snap(w);
      return;
    }
    const grow = w > width.target + 0.5;
    card[key] = swapText(node, label, card[key], false, grow ? 0.13 : OUT);
    if (grow || reduce) width.to(w);
    else after(OUT * 0.8, () => card && width.to(w));
  }

  /** The transcript box height for the current page: three lines, or all of them after Show all. */
  function saidHeight() {
    const lineCount = Math.max(1, Math.round(card.textNode.offsetHeight / 21));
    return 28 + (card.expanded ? lineCount : Math.min(3, lineCount)) * 21;
  }

  /** Builds the current page (what you said + the prompt for the chosen agent) and lays the card out for it.
   *  "initial": measured but left hidden, for the card's own blur-in. `said`: also swap the transcript. */
  function showPage(mode, { said = true } = {}) {
    const initial = mode === "initial";
    const { ex, agent } = card.pages[card.idx];
    if (said) {
      const txt = el("div", "txt", esc(M.cleanDictation(ex.utterance)));
      card.saidRv.inner.append(txt);
      card.textNode = txt;
      if (card.textFx) {
        const old = card.textFx;
        bury(old);
      }
      card.textFx = track(new Fx(txt, { blur: 6, scale: 1 }));
      card.expanded = false;
    }
    const lineCount = Math.round(card.textNode.offsetHeight / 21);
    // the prompt
    const page = el("div", "page");
    page.innerHTML = `<div class="prompt">${promptHtml(ex.renders[agent], ex.terms)}</div>`;
    card.body.append(page);
    if (card.pageFx) {
      const old = card.pageFx;
      bury(old);
    }
    card.page = page;
    card.pageFx = track(new Fx(page, { blur: 6, scale: 1 }));
    // underlines, measured from layout (offsets ignore every transform)
    lines.length = 0;
    const prompt = page.firstChild;
    for (const [ti, t] of [...prompt.querySelectorAll(".tm")].entries()) {
      const segs = [];
      for (const w of t.querySelectorAll(".tw")) {
        const s = segs[segs.length - 1];
        if (s && Math.abs(s.top - w.offsetTop) < 4) s.right = w.offsetLeft + w.offsetWidth;
        else segs.push({ top: w.offsetTop, left: w.offsetLeft, right: w.offsetLeft + w.offsetWidth });
      }
      for (const [si, s] of segs.entries()) {
        const u = promote(el("div", "uline"));
        Object.assign(u.style, {
          left: `${s.left}px`,
          top: `${s.top + 17}px`,
          width: `${s.right - s.left}px`,
        });
        prompt.append(u);
        lines.push({ node: u, tw: new M.Tween(initial && !reduce ? 0 : 1), ti, si, n: segs.length });
      }
    }
    card.more.style.display = lineCount > 3 ? "" : "none";
    layoutPrompt(initial, mode === "swap" ? (said ? "height-pager" : "height-agent") : "height");
    if (!initial) {
      if (said) card.textFx.in(card.arriveAt);
      card.pageFx.in(card.arriveAt + (said ? STAGGER : 0));
    }
  }

  /** Lays the prompt card out for its current page and transcript state, then springs to it. */
  function layoutPrompt(snap, why = "height") {
    const tH = saidHeight();
    const pH = card.page.offsetHeight;
    const maxBody = maxCard - (BODY_TOP + tH + 16 + FOOT_SPACE);
    const bodyH = Math.min(pH, maxBody);
    const H = BODY_TOP + tH + 16 + bodyH + FOOT_SPACE;
    placeCard(H);
    card.sayLayout = tH;
    card.saidG.style.height = `${tH}px`;
    card.more.style.top = `${tH - 14 - 21}px`;
    card.body.style.top = `${BODY_TOP + tH + 16}px`;
    const overflow = pH > bodyH + 2;
    card.bfade.style.top = `${H - FOOT_SPACE - (overflow ? 28 : 0)}px`;
    card.hint.style.top = `${H - 68 - 18}px`;
    card.foot.style.top = `${H - 56}px`;
    if (snap) {
      card.top.snap(AY - H);
      card.sayH.snap(tH);
      card.arriveAt = 0;
    } else {
      const moves = Math.abs(card.top.target - (AY - H)) > 0.5 || Math.abs(card.sayH.target - tH) > 0.5;
      // §15: when the card or the transcript box gets smaller, what it holds leaves first (OUT), then it moves
      const shrinking = H < card.H0 - 0.5 || tH < card.sayH.target - 0.5;
      // and the hint over the prompt's last lines is gone before those lines move under it
      const hintOut = card.fx.hint?.visible ? 0.07 : 0;
      const hold = reduce ? 0 : Math.max(shrinking ? OUT : 0, hintOut);
      const ticket = ++shapeTicket;
      if (moves) startMorph(why);
      const go = () => {
        if (ticket !== shapeTicket || !card) return;
        card.top.to(AY - H);
        card.sayH.to(tH);
        shape.to({ h: H }, SP.morph);
      };
      holdUntil = now + hold;
      if (hold) after(hold, go);
      else go();
      // new content arrives as soon as the old is out: the box it lands in is already larger than it (a smaller
      // box only shrinks to it), and lines a growing box has not reached yet fade in under its soft edge
      card.arriveAt = OUT;
    }
    card.H0 = H;
  }

  function sweepUnderlines(delay) {
    let t = delay;
    let last = -1;
    for (const l of lines) {
      if (l.ti !== last && last >= 0) t += 0.08;
      last = l.ti;
      const dur = 0.24 / l.n;
      l.tw.to(1, now, dur, EASE_OUT, t);
      t += dur;
    }
  }

  function buildQuestionCard() {
    const ex = byId(scene.example);
    const q = ex.question;
    const { gtop } = newCardShell(CARD_W);
    cardEl.style.left = `${AX}px`;
    const close = el("div", "close", G.x);
    Object.assign(close.style, { right: "20px", top: "20px" });
    const title = el("div", "blk q-title", esc(q.question));
    Object.assign(title.style, { top: "22px", width: "340px" });
    gtop.append(close, title);
    const why = el("div", "blk q-why", esc(q.why));
    why.style.width = "360px";
    gtop.append(why);
    why.style.top = `${22 + title.offsetHeight + 4}px`;
    let y = 22 + title.offsetHeight + 4 + why.offsetHeight + 14;
    const opts = q.options.map((o, i) => {
      const row = el(
        "div",
        "blk q-opt",
        `<div class="fill"></div><span class="kc">${i + 1}</span><span class="t">${esc(o)}</span>`,
      );
      Object.assign(row.style, { top: `${y}px`, width: "400px", marginTop: "0" });
      promote(row.firstChild, "opacity");
      gtop.append(row);
      y += 44 + 6;
      return row;
    });
    const hint = el("div", "hint", "Say it or press 1–3");
    hint.style.top = `${y + 8}px`;
    gtop.append(hint);
    const H = y + 8 + 18 + 20;
    svgToImg(cardEl);
    card = {
      kind: "question",
      w: CARD_W,
      x: AX,
      gtop,
      opts,
      fills: opts.map(() => new M.Tween(0)),
      top: new M.Spring(AY - H, SP.morph),
      fx: {
        close: track(new Fx(close)),
        title: track(new Fx(title)),
        why: track(new Fx(why)),
        ...Object.fromEntries(opts.map((o, i) => [`o${i}`, track(new Fx(o))])),
        hint: track(new Fx(hint, { scale: 1 })),
      },
    };
    placeCard(H);
    return card;
  }

  function buildErrorCard() {
    const { gtop } = newCardShell(ERR_W);
    cardEl.style.left = `${AX}px`;
    const close = el("div", "close", G.x);
    Object.assign(close.style, { right: "16px", top: "16px" });
    const head = el(
      "div",
      "blk e-head",
      `${G.micOff}<div class="e-title">Sotto didn't hear anything</div><div class="e-body">Nothing came through the microphone. Play the recording back, then check which input Sotto is using.</div>`,
    );
    Object.assign(head.style, { top: "20px", width: "340px" });
    gtop.append(close, head);
    const bars = [];
    // the recording was near-silent: mostly floor dots with a few small bumps of room noise
    for (let i = 0; i < 46; i++) {
      const n = Math.sin(i * 1.7) * 0.5 + Math.sin(i * 0.43 + 1) * 0.5;
      const h = n > 0.55 ? 8 + 6 * (n - 0.55) * 4 : n > 0.2 ? 6 : 3;
      bars.push(`<i style="height:${h.toFixed(1)}px"></i>`);
    }
    const play = el(
      "div",
      "blk e-play",
      `<div class="btn">${G.play}</div><div class="e-wave">${bars.join("")}</div>`,
    );
    play.style.width = "340px";
    gtop.append(play);
    play.style.top = `${20 + head.offsetHeight + 18}px`;
    play.style.marginTop = "0";
    const fix = el("div", "blk e-fix", "Check microphone");
    Object.assign(fix.style, { width: "340px", marginTop: "0" });
    gtop.append(fix);
    const fy = 20 + head.offsetHeight + 18 + 28 + 18;
    fix.style.top = `${fy}px`;
    const H = fy + 44 + 20;
    svgToImg(cardEl);
    card = {
      kind: "error",
      w: ERR_W,
      x: AX,
      gtop,
      top: new M.Spring(AY - H, SP.morph),
      fx: {
        close: track(new Fx(close)),
        head: track(new Fx(head)),
        play: track(new Fx(play)),
        fix: track(new Fx(fix)),
      },
    };
    placeCard(H);
    return card;
  }

  /** The open card's content groups with their laid-out boxes (panel points, at the card's current offset). */
  function cardGroups() {
    if (!card) return [];
    const dy = card.top.value - card.layoutTop;
    if (card.kind === "prompt") {
      const bodyBox = boundsOf(card.body, dy);
      bodyBox.h = Math.min(card.page.offsetHeight, card.H - FOOT_SPACE - (bodyBox.y - dy - card.layoutTop));
      return [
        { fx: card.fx.hdr, b: boundsOf(card.hdr, dy) },
        { fx: both(card.fx.said, card.textFx), b: boundsOf(card.saidG, dy) },
        { fx: card.pageFx, b: bodyBox },
        { fx: card.fx.foot, b: boundsOf(card.foot) },
      ];
    }
    return Object.entries(card.fx)
      .filter(([k]) => k !== "hint")
      .map(([, fx]) => ({ fx, b: boundsOf(fx.node, fx.node.closest(".gtop") ? dy : 0) }));
  }
  /** Two Fx that arrive and leave as one group. */
  function both(a, b) {
    return {
      in: (t, p) => {
        a.in(t, p);
        b.in(t, p);
      },
      leave: (t, d) => {
        a.leave(t, d);
        b.leave(t, d);
      },
      get visible() {
        return a.visible || b.visible;
      },
      state: () => (a.state().o >= b.state().o ? a.state() : b.state()),
    };
  }

  function toCard(kind) {
    phase = kind === "prompt" ? "card" : kind;
    rim.op.to(0);
    if (kind === "prompt") buildPromptCard();
    else if (kind === "question") buildQuestionCard();
    else buildErrorCard();
    // the pill's glyphs are gone before anything of the card can arrive over them
    for (const f of [pill.icon, pill.dots, pill.lock, pill.check, pill.wake]) f?.leave(0, 0.08);
    const W = card.w;
    const overflow = anchor.left + W - (1440 - 12);
    card.x = overflow > 0 ? AX - overflow : AX;
    cardEl.style.left = `${card.x}px`;
    // one container, one spring: frame and radius together
    const target = { x: card.x, w: W, h: card.H, r: 24 };
    const frames = predict(target, SP.morph);
    setShape(target, SP.morph);
    startMorph(`expand-${kind}`);
    // content rides the container and arrives once it is nearly the card (§15), 24 ms apart
    arriveWith(cardGroups(), frames, W, 0.07);
    if (kind === "prompt") {
      sweepUnderlines(0.5);
      after(0.84, () => card?.kind === "prompt" && phase === "card" && card.fx.hint.in(0, SP.settle));
    } else if (card.fx.hint) {
      after(0.84, () => card?.fx.hint && card.fx.hint.in(0, SP.settle));
    }
    camTo("card", false, [W, card.H]);
  }

  function hideHint() {
    if (card?.fx.hint?.shown) card.fx.hint.leave(0, 0.08);
  }

  function cycleAgent(dir) {
    if (phase !== "card") return;
    hideHint();
    const p = card.pages[card.idx];
    p.agent = AGENTS[(AGENTS.indexOf(p.agent) + dir + AGENTS.length) % AGENTS.length];
    setAgentName(false);
    showPage("swap", { said: false });
  }

  function stepPage(dir) {
    if (phase !== "card") return;
    const n = clamp(card.idx + dir, 0, card.pages.length - 1);
    if (n === card.idx) return;
    hideHint();
    card.idx = n;
    setCount(false);
    setAgentName(false);
    showPage("swap");
  }

  function showAll() {
    if (phase !== "card" || card.expanded || card.more.style.display === "none") return;
    hideHint();
    card.expanded = true;
    card.moreOut = now;
    const before = card.sayLayout;
    layoutPrompt(false, "height-show-all");
    card.moreShift = before - card.sayLayout; // Show all keeps its place on screen while it goes
  }

  function setSend(on) {
    if (phase !== "card" || card.sendLabel === on) return;
    setPrimary(on, false);
  }

  function flashIcon(i) {
    if (phase !== "card") return;
    card.flashAt[i] = now;
  }

  // ---------- insert, leave ----------
  const CARET = '<i class="caret"></i>';
  function typeInto(text, send) {
    const ib = anchor.inbox;
    if (!ib) return;
    if (anchor.kind === "chat") {
      if (send) {
        ib.classList.remove("has");
        ib.innerHTML = `${CARET}Message the agent`;
        const msg = el("div", "msg", esc(text.split("\n")[0]));
        msg.style.cssText = "max-height:57px;overflow:hidden";
        ib.parentNode.insertBefore(msg, ib);
      } else {
        ib.classList.add("has");
        ib.innerHTML = `<span class="typed"><span>${esc(text)}${CARET}</span></span>`;
      }
    } else {
      ib.innerHTML = `<span class="typed"><span>&gt; ${esc(text)}${CARET}</span></span>`;
    }
  }

  // ---------- the point flies to the caret (§15) ----------
  const flyEl = $("#fly");
  const flyRing = $("#fly-ring");
  const flyCaret = $("#fly-caret");
  for (const n of [flyEl, flyRing, flyCaret]) promote(n, "transform, opacity");
  let fly = null;
  const FLY = 0.46;
  function screenBox(node) {
    let x = 0;
    let y = 0;
    let n = node;
    while (n && n !== screen) {
      x += n.offsetLeft;
      y += n.offsetTop;
      n = n.offsetParent;
    }
    return { x, y, w: node.offsetWidth, h: node.offsetHeight };
  }
  /** The yellow point leaves the pill's check on an arc and lands on the caret, which glints once. */
  function flyToCaret() {
    const c = anchor.inbox?.querySelector(".caret");
    if (!c || reduce) return;
    const ox = anchor.left - AX;
    const oy = anchor.bottom - AY;
    const p0 = { x: ox + AX + PILL_W / 2, y: oy + AY - ph + dotsTop() + COL / 2 };
    const b = screenBox(c);
    const p2 = { x: b.x + b.w / 2, y: b.y + b.h / 2 };
    const p1 = { x: (p0.x + p2.x) / 2, y: Math.min(p0.y, p2.y) - 40 - 0.12 * Math.abs(p2.x - p0.x) };
    fly = { t0: now, p0, p1, p2, caret: b };
    pill.check.leave(0, 0.06);
  }
  const EASE_FLY = M.bezier(0.45, 0, 0.2, 1);
  function renderFly() {
    if (!fly) return;
    const t = now - fly.t0;
    const k = clamp(t / FLY, 0, 1);
    const e = EASE_FLY(k);
    const u = 1 - e;
    const x = u * u * fly.p0.x + 2 * u * e * fly.p1.x + e * e * fly.p2.x;
    const y = u * u * fly.p0.y + 2 * u * e * fly.p1.y + e * e * fly.p2.y;
    // it leaves at full size, stretches a little along the flight at speed, and melts into the caret
    const land = clamp((t - FLY) / 0.14, 0, 1);
    const sc = (1 - 0.18 * Math.sin(Math.PI * k)) * (1 - land);
    flyEl.style.transform = `translate(${px(x - 5)}, ${px(y - 5)}) scale(${sc.toFixed(3)})`;
    flyEl.style.opacity = (k > 0 && land < 1 ? 1 : 0).toString();
    const r = clamp((t - FLY) / 0.36, 0, 1);
    flyRing.style.transform = `translate(${px(fly.p2.x - 12)}, ${px(fly.p2.y - 12)}) scale(${(0.4 + 1.2 * EASE_OUT(r)).toFixed(3)})`;
    flyRing.style.opacity = (r > 0 && r < 1 ? 0.55 * (1 - r) : 0).toFixed(3);
    const g = clamp((t - FLY) / 0.5, 0, 1);
    flyCaret.style.transform = `translate(${px(fly.caret.x)}, ${px(fly.caret.y)})`;
    flyCaret.style.opacity = (g > 0 && g < 1 ? 1 - EASE_IN(g) : 0).toFixed(3);
    if (t > FLY + 0.5) {
      fly = null;
      flyEl.style.opacity = "0";
      flyRing.style.opacity = "0";
      flyCaret.style.opacity = "0";
    }
  }

  function cardFxs() {
    if (!card) return [];
    return [...Object.values(card.fx), card.textFx, card.pageFx].filter(Boolean);
  }

  /** Folds the card back into the pill: the exact reverse of the expand, from wherever the spring is. Content is
   *  out before the container gets smaller than it (§15). Returns the predicted frames of the fold, from now. */
  function foldToPill(name) {
    // the content shrinks with the container (it rides it, see arriveWith), so it can leave as the fold starts:
    // no hold, and the spring keeps its velocity
    for (const f of cardFxs()) f.leave(0, OUT);
    after(OUT, () => setBfade(false));
    locked = false;
    ph = PILL_H;
    const frames = predict(PILL_FRAME(), SP.morph);
    setShape(PILL_FRAME(), SP.morph);
    startMorph(name);
    buildPill();
    return frames;
  }
  /** When the folding container is close enough to the pill for its glyphs to read as the pill's again. */
  function pillTime(frames) {
    const f = frames.find((q) => q.w < PILL_W + 20 && q.h < ph + 60);
    return (f ? f.t : frames[frames.length - 1].t) - LEAD;
  }
  const pillGroups = () =>
    [pill.icon, pill.dots, pill.lock, pill.check, pill.wake]
      .filter(Boolean)
      .map((fx) => ({ fx, b: boundsOf(fx.node) }));
  /** The pill closes to its circle once its glyphs are out, then the panel goes. */
  function closePill(name = "shrink") {
    const hold = moveShape(CIRCLE, SP.settle, pillGroups(), name);
    after(hold + 0.12, () => panelFx.leave());
    return hold;
  }

  function insert({ send = false, said = false } = {}) {
    if (phase !== "card") return;
    const { ex, agent } = card.pages[card.idx];
    // paste first, then animate
    typeInto(said ? M.cleanDictation(ex.utterance) : ex.renders[agent], send);
    phase = "inserting";
    after(0.12, () => camTo("pill"));
    const frames = foldToPill("collapse-insert");
    const tp = pillTime(frames);
    pill.icon.in(tp);
    pill.check.in(tp + 0.05);
    // the yellow point leaves the check for the caret, and the pill folds away behind it
    const tFly = tp + 0.42;
    after(tFly, () => {
      flyToCaret();
      closePill();
    });
    after(tFly + 0.6, () => {
      phase = "idle";
      retireCard();
    });
  }

  /** Esc: the card folds back into the pill, the pill shrinks to its circle and goes. Mid-expand, the same spring
   *  reverses from its current position and velocity. */
  function dismiss() {
    if (!["card", "question", "error"].includes(phase)) return;
    phase = "leaving";
    after(0.1, () => camTo("pill"));
    const frames = foldToPill("collapse-dismiss");
    const tp = pillTime(frames);
    pill.icon.in(tp);
    after(tp + 0.16, () => closePill());
    after(tp + 0.62, () => {
      phase = "idle";
      retireCard();
    });
  }

  function answer(i) {
    if (phase !== "question" || !card.opts[i]) return;
    card.fills[i].to(1, now, 0.12, EASE_OUT);
    phase = "answered";
    after(0.32, () => {
      const tp = pillTime(foldToPill("collapse-answer"));
      pill.icon.in(tp);
      pill.dots.in(tp + STAGGER);
      phase = "compiling";
      compileAt = now;
      rim.speed = 2;
      camTo("pill");
      // no compile is recorded for this answer, so the prototype stops here rather than invent one
      if (!AUTOPLAY) after(1.6, () => cancelPill());
    });
  }

  function retry() {
    if (phase !== "card") return;
    hideHint();
    flashIcon(1);
    const tp = pillTime(foldToPill("collapse-retry"));
    pill.icon.in(tp);
    pill.dots.in(tp + STAGGER);
    phase = "compiling";
    compileAt = now;
    rim.speed = 2;
    after(1.4, () => toCard("prompt"));
  }

  // ---------- presentation aids ----------
  const keysEl = $("#keys");
  const capEl = $("#caption");
  let capFx = null;
  function caption(text) {
    if (!AUTOPLAY || NOHUD) return;
    capFx = swapCaption(text);
  }
  function swapCaption(text) {
    if (capFx) {
      const old = capFx;
      old.leave();
      after(
        0.2,
        () => {
          old.remove();
        },
        true,
      );
    }
    if (!text) return null;
    const s = el("div", "", esc(text));
    s.style.position = "absolute";
    s.style.whiteSpace = "nowrap";
    s.style.left = "50%";
    capEl.style.position = "relative";
    capEl.style.width = "100%";
    capEl.append(s);
    const fx = track(new Fx(s, { blur: 8, scale: 1 }));
    fx.aid = true;
    fx.extra = "translateX(-50%)";
    fx.in(0.05, SP.settle);
    return fx;
  }
  const heldKeys = new Map();
  function keyDown(label) {
    if (NOHUD) return;
    const k = el("div", "key", esc(label));
    keysEl.append(k);
    const fx = track(new Fx(k, { blur: 6, scale: 0.8, ghost: false }));
    fx.aid = true;
    fx.in(0);
    heldKeys.set(label, fx);
  }
  function keyUp(label) {
    const fx = heldKeys.get(label);
    if (!fx) return;
    heldKeys.delete(label);
    fx.leave();
    after(
      0.2,
      () => {
        fx.remove();
      },
      true,
    );
  }
  function tapKey(label, hold = 0.35) {
    keyDown(label);
    after(hold, () => keyUp(label), true);
  }

  // ---------- frame ----------
  function step(dt) {
    shape.step(dt);
    rim.op.step(dt);
    for (const s of Object.values(cam)) s.step(dt);
    for (const f of fxs) f.step(dt);
    if (card) {
      card.top.step(dt);
      if (card.kind === "prompt") {
        card.sayH.step(dt);
        card.nameW.step(dt);
        card.primW.step(dt);
        card.flip.step(dt);
      }
    }
    rim.angle += dt * (360 / 5) * rim.speed; // one turn per Overlay.rimTurn (5 s), twice as fast compiling
    wakeSwing.step(dt);
    fan.step(dt);
    // meter (§15): levels arrive at 30 Hz; an attack/release follower smooths them into an envelope; each bar
    // reads its own band of it (a little later outward from the middle, so a wave travels between neighbours,
    // with a slow per-band texture) and chases that on its own critically damped spring. At silence the bars
    // breathe, a slow swell that passes down the column.
    const listening = phase === "listening";
    const compiling = phase === "compiling";
    const raw = listening ? levelAt(now) : 0;
    const k = raw > meter.env ? 1 - Math.exp(-dt / MT.attack) : 1 - Math.exp(-dt / MT.release);
    meter.env += (raw - meter.env) * k;
    meter.hist.push(meter.env);
    if (meter.hist.length > 120) meter.hist.shift(); // one second at 120 Hz
    let peak = 0;
    for (let i = 0; i < dots.length; i++) {
      const d = dots[i];
      const back = Math.round(Math.abs(i - (BARS - 1) / 2) * MT.travel * 120);
      const e = meter.hist[Math.max(0, meter.hist.length - 1 - back)] ?? 0;
      const tex = 0.7 + 0.3 * Math.sin(2 * Math.PI * (BAND_HZ[i] * now + i * 0.61));
      const lv = clamp(e * ENV[i] * tex * MT.gain, 0, 1) ** 1.15;
      peak = Math.max(peak, lv);
      const breath = reduce ? 0 : 0.5 - 0.5 * Math.cos(2 * Math.PI * (now / MT.breath - i * 0.07));
      const quiet = clamp(1 - lv * 6, 0, 1);
      d.w.to(MT.rest + (MT.max - MT.rest) * lv + MT.breathe * breath * quiet);
      d.w.step(dt);
      if (compiling) {
        const ph2 = ((((now - compileAt - i * 0.09) / 1.1) % 1) + 1) % 1;
        d.o = 0.35 + 0.65 * (0.5 - 0.5 * Math.cos(2 * Math.PI * ph2)) ** 1.6;
      } else {
        d.o = 0.5 + 0.12 * breath * quiet + 0.5 * clamp(1.4 * lv, 0, 1);
      }
    }
    if (listening) rim.op.to(reduce ? 0.6 : 0.35 + 0.65 * clamp(peak * 1.15, 0, 1));
    else if (compiling) rim.op.to(0.6);
    else if (rim.op.target !== 0) rim.op.to(0);
    if (card?.kind === "question") for (const t of card.fills) t.sample(now);
    for (const l of lines) l.tw.sample(now);
  }

  function render() {
    for (const f of fxs) f.apply();
    const { x, r } = shape.value;
    const w = Math.max(1, shape.value.w);
    const h = Math.max(1, shape.value.h);
    const top = AY - h;
    // the container: shadow, fill and hairline slices, all transforms
    shadowFill.set(x, top, w, h, r);
    fill.set(x, top, w, h, r);
    edge.set(x, top, w, h, r);
    // the reveal: a clip the size of the shape, its content counter-scaled back to where it was laid out
    const sx = w / PW;
    const sy = h / PH;
    clipEl.style.transform = `translate(${px(x)}, ${px(top)}) scale(${sx.toFixed(5)}, ${sy.toFixed(5)})`;
    clipIn.style.transform = `scale(${(1 / sx).toFixed(5)}, ${(1 / sy).toFixed(5)}) translate(${px(-x)}, ${px(-top)})`;
    // the rim, only while the shape is the pill it was laid out for
    const fit = clamp(1 - Math.abs(h - rimH) / 10, 0, 1) * clamp(1 - Math.abs(w - PILL_W) / 10, 0, 1);
    const ro = clamp(rim.op.value, 0, 1) * fit;
    ringEl.style.opacity = (ro * 0.88).toFixed(3);
    glowEl.style.opacity = reduce ? "0" : (ro * 0.3).toFixed(3);
    edgeRoot.style.opacity = (1 - ro).toFixed(3);
    const spin = `translate(-50%, -50%) rotate(${(rim.angle % 360).toFixed(2)}deg)`;
    if (ro > 0.002) {
      ringConic.style.transform = spin;
      glowConic.style.transform = spin;
    }
    const f1 = fan.value;
    // the bars are only written while the meter can be seen: a hidden layer that moves still costs the compositor
    const meterOn = pill.dots?.visible;
    for (let i = 0; meterOn && i < dots.length; i++) {
      const d = dots[i];
      const bw = Math.max(DOT, d.w.value);
      const half = (bw - DOT) / 2;
      // fanned out from the wake's point at the column's centre
      const dy = (1 - f1) * ((BARS - 1) / 2 - i) * PITCH;
      d.node.style.transform = `translateY(${px(dy)})`;
      d.node.style.opacity = d.o.toFixed(3);
      d.mid.style.transform = `scaleX(${(bw - DOT + 1).toFixed(3)})`; // 0.5 pt under each cap: no seam
      d.cl.style.transform = `translateX(${px(-half)})`;
      d.cr.style.transform = `translateX(${px(half)})`;
      d.glow.style.transform = `scaleX(${(bw / 24).toFixed(4)})`;
      d.glow.style.opacity = clamp((bw - MT.rest) / (MT.max - MT.rest), 0, 1).toFixed(3);
    }
    renderWake();
    if (card) {
      // content rides the container: scaled from the anchor corner, never outside the shape
      const cs = clamp(w / card.w, 0.02, 1);
      if (cs !== card.cs) {
        cardEl.style.transform = cs < 1 ? `scale(${cs.toFixed(4)})` : "";
        card.cs = cs;
      }
      card.gtop.style.transform = `translateY(${px(card.top.value - card.layoutTop)})`;
      if (card.kind === "prompt") {
        const sayH = card.sayH.value;
        const dy = sayH - card.sayLayout;
        card.saidBg.set(0, 0, 400, sayH, 14);
        card.saidRv.set(sayH - 28);
        // Show all stays where it was and is gone in 80 ms: it never rides over the lines it uncovers
        const moreO = card.expanded ? clamp(1 - (now - card.moreOut) / 0.08, 0, 1) : 1;
        card.more.style.transform = `translateY(${px(card.expanded ? card.moreShift : dy)})`;
        card.more.style.opacity = moreO.toFixed(3);
        const bf = card.bfadeOn && cs >= 0.66 ? "1" : "0";
        if (card.bfade.style.opacity !== bf) card.bfade.style.opacity = bf;
        card.feather.style.transform = `translateY(${px(sayH - 14 - 8)})`;
        card.body.style.transform = `translateY(${px(dy)})`;
        const nw = card.nameW.value;
        const fr = card.flip.value;
        if (card.flipTo && fr > 90) {
          card.markEl.replaceChildren(card.markSrc[card.flipTo].cloneNode());
          card.markAgent = card.flipTo;
          card.flipTo = null;
        }
        const turn = fr > 90 ? fr - 180 : fr;
        const mt = Math.abs(turn) < 0.05 ? "none" : `perspective(80px) rotateY(${turn.toFixed(2)}deg)`;
        if (card.markEl.style.transform !== mt) card.markEl.style.transform = mt;
        const aw = 14 + nw + 10 + 26 + 6;
        card.agentBg.set(0, 0, aw, 36, 18);
        card.tabKc.style.transform = `translateX(${px(14 + nw + 10)})`;
        const pw = card.primW.value;
        card.primBg.set(400 - pw, 0, pw, 36, 18);
        card.lab.style.transform = `translateX(${px(400 - pw + 18)})`;
        card.icons.style.transform = `translateX(${px(400 - pw - 14 - 102)})`;
        card.ibs.forEach((b, i) => {
          const t = now - card.flashAt[i];
          const o = t < 0 ? 0 : t < 0.08 ? t / 0.08 : clamp(1 - (t - 0.08) / 0.27, 0, 1);
          b.firstChild.style.opacity = o.toFixed(3);
        });
      } else if (card.kind === "question") {
        card.fills.forEach((t, i) => {
          card.opts[i].firstChild.style.opacity = t.value.toFixed(3);
        });
      }
    }
    for (const l of lines) l.node.style.transform = `scaleX(${clamp(l.tw.value, 0, 1).toFixed(4)})`;
    renderFly();
    if (CAMERA) {
      const z = cam.z.value;
      screen.style.transform = `translate(${(720 - cam.x.value * z).toFixed(2)}px, ${(450 - cam.y.value * z).toFixed(2)}px) scale(${z.toFixed(4)})`;
    }
    if (
      morphName &&
      now >= holdUntil &&
      shape.resting &&
      (!card || (card.top.resting && (!card.sayH || card.sayH.resting)))
    ) {
      performance.mark(`${morphName}-end`);
      morphName = null;
    }
    if (!morphName) sweepGraveyard();
  }

  function advance(dt) {
    let left = dt;
    while (left > 1e-9) {
      const h = Math.min(left, 1 / 120);
      now += h;
      runTimers();
      step(h);
      left -= h;
    }
    render();
  }

  // ---------- the tour ----------
  const marks = {};
  function tour() {
    let t = 0.4;
    const at = (dt, fn) => {
      t += dt;
      after(t, fn, true);
    };
    const mark = (name, dt = 0) => {
      marks[name] = +(t + dt).toFixed(3);
    };
    // 1. Ghostty, hold to talk, the card, another agent, the pager, insert
    at(0, () => setScene("ghostty"));
    at(0.3, () => caption("Hold fn and talk. The pill shows up where the prompt will land."));
    at(0.7, () => {
      keyDown("fn");
      arm(false);
    });
    mark("pill-silence", 0.3);
    mark("listening", 2.6);
    at(5.0, () => {
      keyUp("fn");
      release();
      caption("Let go, and Sotto writes the prompt for the agent you're in.");
    });
    mark("compiling", 0.9);
    mark("morph", 1.6 + 0.13);
    at(1.6 + 1.0, () => caption("Terms Sotto added are underlined. Your words stay yours."));
    mark("card", 0.6);
    at(1.7, () => {
      tapKey("Show all", 0.25);
      showAll();
      caption("Show all opens what you said. The prompt makes room below.");
    });
    mark("card-show-all", 0.7);
    at(2.0, () => {
      tapKey("⇥");
      cycleAgent(1);
      caption("⇥ rewrites it for another agent. No model call.");
    });
    mark("card-codex", 1.0);
    at(1.8, () => {
      tapKey("⇧⇥");
      cycleAgent(-1);
    });
    at(1.4, () => {
      tapKey("←");
      stepPage(-1);
      caption("Step back through recent prompts.");
    });
    mark("card-page", 1.0);
    at(1.7, () => {
      tapKey("→");
      stepPage(1);
    });
    at(1.2, () => {
      keyDown("⌘");
      setSend(true);
      caption("Hold ⌘ to insert and send.");
    });
    mark("card-send", 0.7);
    at(1.2, () => {
      keyUp("⌘");
      setSend(false);
    });
    at(0.5, () => {
      tapKey("↵");
      insert();
      caption("Return pastes it first, then the card folds away.");
    });
    mark("inserted", 0.45);
    // 1b. change of mind: esc while the card is still opening reverses the same spring
    at(2.0, () => {
      caption("Changed your mind? Esc reverses it from wherever it is.");
      keyDown("fn");
      arm(false);
    });
    at(1.6, () => {
      keyUp("fn");
      release();
    });
    mark("reverse-open", 1.6 + 0.16);
    at(1.6 + 0.16, () => {
      tapKey("esc", 0.2);
      dismiss();
    });
    mark("reverse-back", 0.12);
    // 2. Cursor, hands-free
    at(2.1, () => {
      caption("");
      setScene("cursor");
    });
    at(0.5, () => caption("Double-tap fn for hands-free. Tap once when you're done."));
    at(0.5, () => {
      tapKey("fn", 0.12);
      after(0.18, () => tapKey("fn", 0.12), true);
      after(0.3, () => arm(true), true);
    });
    mark("locked", 2.4);
    at(4.6, () => {
      tapKey("fn", 0.15);
      release();
      caption("It anchors beside the input when the app tells Sotto where that is.");
    });
    mark("card-cursor", 1.6 + 1.4);
    at(1.6 + 2.6, () => {
      keyDown("⌘");
      setSend(true);
    });
    at(0.9, () => {
      tapKey("↵");
      insert({ send: true });
      after(0.3, () => keyUp("⌘"));
    });
    // 3. Terminal (light desktop), one question
    at(2.3, () => {
      caption("");
      setScene("terminal");
    });
    at(0.4, () => {
      keyDown("fn");
      arm(false);
    });
    at(2.4, () => {
      keyUp("fn");
      release();
      caption("When one choice changes what gets built, Sotto asks once.");
    });
    mark("question", 1.6 + 1.0);
    at(1.6 + 2.6, () => {
      tapKey("2");
      answer(1);
      caption("Say the answer or press its number.");
    });
    mark("answered", 0.12);
    // 4. silent microphone
    at(2.1, () => {
      caption("");
      setScene("silent");
    });
    at(0.4, () => {
      keyDown("fn");
      arm(false);
    });
    mark("pill-silent", 1.0);
    at(1.8, () => {
      keyUp("fn");
      release();
      caption("If nothing came through, it says so and offers the fix.");
    });
    mark("error", 1.1);
    at(3.4, () => {
      tapKey("esc");
      dismiss();
    });
    at(1.2, () => caption(""));
    return t + 0.2;
  }

  // ---------- keyboard (interactive) ----------
  let spaceDown = -1;
  let lastTap = -1;
  function onKey(e, down) {
    if (AUTOPLAY) return;
    const k = e.key;
    if (k === " ") {
      e.preventDefault();
      if (e.repeat) return;
      if (down) {
        if (phase === "listening" && locked) {
          release();
          return;
        }
        if (phase === "idle" && lastTap >= 0 && now - lastTap < 0.32) {
          // second tap: hands-free
          lastTap = -1;
          if (phase !== "idle") cancelPill();
          after(0.01, () => arm(true));
          return;
        }
        if (phase === "idle") {
          spaceDown = now;
          arm(false);
        }
      } else if (phase === "listening" && !locked) {
        if (now - spaceDown < 0.25) {
          lastTap = now;
          cancelPill();
        } else release();
      }
      return;
    }
    if (!down) {
      if (k === "Meta") setSend(false);
      return;
    }
    if (phase === "card") {
      if (k === "Tab") {
        e.preventDefault();
        cycleAgent(e.shiftKey ? -1 : 1);
      } else if (k === "ArrowLeft") stepPage(-1);
      else if (k === "ArrowRight") stepPage(1);
      else if (k === "Meta") setSend(true);
      else if (k === "Enter") insert({ send: e.metaKey, said: e.altKey });
      else if (k === "Escape") dismiss();
      else if (k === "c") {
        flashIcon(0);
        hideHint();
      } else if (k === "r") retry();
      else if (k === "s") showAll();
      else hideHint();
      return;
    }
    if (phase === "question") {
      if (/^[1-3]$/.test(k)) answer(Number(k) - 1);
      else if (k === "Escape") dismiss();
      return;
    }
    if (phase === "error") {
      if (k === "Escape" || k === "Enter") dismiss();
      return;
    }
    if (phase === "idle") {
      const map = { 1: "ghostty", 2: "cursor", 3: "terminal", 4: "silent" };
      if (map[k]) setScene(map[k]);
      else if (k === "l") {
        document.body.classList.toggle("light");
      } else if (k === "m") reduce = !reduce;
      else if (k === "h") document.body.classList.toggle("nolegend");
      else if (k === "a") location.search = "?autoplay";
    }
  }
  addEventListener("keydown", (e) => onKey(e, true));
  addEventListener("keyup", (e) => onKey(e, false));

  // ---------- boot ----------
  Promise.all([
    document.fonts.load('400 15px "SF Stand-in"'),
    document.fonts.load('600 15px "SF Stand-in"'),
    document.fonts.load('400 13px "Spline Sans Mono"'),
  ]).then(() => {
    setScene("ghostty");
    let end = 0;
    if (AUTOPLAY) end = tour();
    render();
    globalThis.__tourEnd = end;
    globalThis.__marks = marks;
    globalThis.__advance = (ms) => advance(ms / 1000);
    /** The panel's rect in viewport pixels (for stills). */
    globalThis.__frame = () => {
      const r = panel.getBoundingClientRect();
      return { x: r.left, y: r.top, w: r.width, h: r.height };
    };
    /** The shape's current rect in viewport pixels (no camera), for the mockup PNGs. */
    globalThis.__shape = () => {
      const r = panel.getBoundingClientRect();
      const { x, w, h } = shape.value;
      return { x: r.left + x, y: r.top + AY - h, w, h };
    };
    /** The shape spring's state, for the reversal check. */
    globalThis.__spring = () => ({
      value: { ...shape.value },
      velocity: { ...shape.velocity },
      target: { ...shape.target },
    });
    globalThis.__ready = true;
    if (!CAPTURE) {
      let last = performance.now();
      const loop = (t) => {
        advance(Math.min(0.05, (t - last) / 1000));
        last = t;
        requestAnimationFrame(loop);
      };
      requestAnimationFrame(loop);
    }
  });
})();
