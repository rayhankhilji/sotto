// Sotto overlay v3 prototype (design/DIRECTION-v3.md). One virtual clock drives interruptible springs
// (token values from data.generated.js) and short tweens. The shape is drawn on a fixed canvas the size of
// the largest state, like the app's fixed transparent NSPanel; its frame (x, height, width, radius) springs,
// it is never a CSS clip-path. Content blurs in with transform + filter.
//
// ?autoplay plays the tour; ?capture freezes the clock so record.cjs can step it frame by frame;
// ?camera frames the action (on by default with autoplay+capture); ?theme=light|dark forces the desktop.
(() => {
  "use strict";
  const M = globalThis.SottoMotion;
  const D = globalThis.SOTTO_DATA;
  const qs = new URLSearchParams(location.search);
  const CAPTURE = qs.has("capture");
  const AUTOPLAY = qs.has("autoplay");
  const CAMERA = qs.has("camera") || (AUTOPLAY && CAPTURE && !qs.has("nocamera"));
  const FORCE_THEME = qs.get("theme");
  let reduce = qs.has("reduce") || matchMedia("(prefers-reduced-motion: reduce)").matches;

  const SP = D.springs;
  const LIQUID = { response: 0.2, dampingFraction: 0.5 }; // per-dot wobble
  const CAM = { response: 1.1, dampingFraction: 1 };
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
  // Meter, tuned against Willow's pill at the same scale (see SPEC): small round dots that stretch
  // into short ovals, not bars.
  const ICON = 20;
  const DOT = 2.5;
  const PITCH = 5;
  const GROW = 6;
  const COL = 7 * PITCH + DOT;
  const ENV = [0.45, 0.65, 0.85, 1, 1, 0.85, 0.65, 0.45];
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

  const screen = $("#screen");
  const panel = $("#panel");
  const canvas = $("#shape");
  const ctx = canvas.getContext("2d");
  const clipEl = $("#clip");
  const pillEl = $("#pill");
  const cardEl = $("#card");
  const appEl = $("#app");
  const S = Math.min(4, (window.devicePixelRatio || 1) * (CAMERA ? 2.4 : 1));
  canvas.width = PW * S;
  canvas.height = PH * S;
  panel.style.transformOrigin = `${AX}px ${AY}px`;
  if (CAPTURE) document.body.classList.add("capture");

  // ---------- icons (drawn for this prototype; not Apple or third-party artwork) ----------
  const squircle = (fill, inner) =>
    `<svg width="24" height="24" viewBox="0 0 48 48"><defs>${fill.defs || ""}</defs><rect x="1" y="1" width="46" height="46" rx="11" fill="${fill.bg}"/><rect x="1.5" y="1.5" width="45" height="45" rx="10.5" fill="none" stroke="rgb(255 255 255 / .18)"/>${inner}</svg>`;
  const ICONS = {
    ghostty: squircle(
      {
        defs: '<linearGradient id="gg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#3a4a73"/><stop offset="1" stop-color="#141a2b"/></linearGradient>',
        bg: "url(#gg)",
      },
      '<path d="M15 35V22a9 9 0 0 1 18 0v13l-3-2.4-3 2.4-3-2.4-3 2.4-3-2.4z" fill="#f4f6fb"/><path d="M20 22.5l3 2-3 2" fill="none" stroke="#25304d" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/><path d="M25 27h4" stroke="#25304d" stroke-width="1.8" stroke-linecap="round"/>',
    ),
    terminal: squircle(
      {
        defs: '<linearGradient id="tg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#5b5d63"/><stop offset="1" stop-color="#2a2b2f"/></linearGradient>',
        bg: "url(#tg)",
      },
      '<rect x="7" y="9" width="34" height="30" rx="4" fill="#0d0e10"/><path d="M13 18l5 4-5 4" fill="none" stroke="#f2f2f2" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"/><path d="M21 28h8" stroke="#f2f2f2" stroke-width="2.2" stroke-linecap="round"/>',
    ),
    cursor: squircle(
      { bg: "#101012" },
      '<path d="M24 9l13 7.5v15L24 39l-13-7.5v-15z" fill="#2b2b30"/><path d="M24 9l13 7.5L24 24 11 16.5z" fill="#e9e9ee"/><path d="M24 24l13-7.5v15L24 39z" fill="#8a8a93"/><path d="M24 24v15l-13-7.5v-15z" fill="#4a4a52"/>',
    ),
  };
  const svg = (w, h, inner, vb = `0 0 ${w} ${h}`) =>
    `<svg width="${w}" height="${h}" viewBox="${vb}" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round">${inner}</svg>`;
  const G = {
    chevL: svg(8, 13, '<path d="M6.5 1.5 1.5 6.5l5 5" stroke-width="1.8"/>'),
    chevR: svg(8, 13, '<path d="M1.5 1.5l5 5-5 5" stroke-width="1.8"/>'),
    x: svg(12, 12, '<path d="M2 2l8 8M10 2l-8 8" stroke-width="2"/>'),
    ret: svg(12, 10, '<path d="M10.5 1v4.2a1.3 1.3 0 0 1-1.3 1.3H2M4.6 4 2 6.5 4.6 9" stroke-width="1.4"/>'),
    tab: svg(13, 10, '<path d="M1 5h9M7 2l3 3-3 3M12 1.5v7" stroke-width="1.4"/>'),
    copy: svg(
      18,
      18,
      '<rect x="6" y="6" width="10" height="10" rx="2.4" stroke-width="1.5"/><path d="M12 3.6V3.4A1.9 1.9 0 0 0 10.1 1.5H4A2.5 2.5 0 0 0 1.5 4v6.1A1.9 1.9 0 0 0 3.4 12h.2" stroke-width="1.5"/>',
    ),
    redo: svg(
      18,
      18,
      '<path d="M15.2 9A6.2 6.2 0 1 1 13.4 4.6" stroke-width="1.5"/><path d="M14.2 1.6v3.6h-3.6" stroke-width="1.5"/>',
    ),
    quote: svg(
      18,
      18,
      '<path d="M2.5 4.5h13M6.5 9h9M6.5 13.5h9" stroke-width="1.5"/><path d="M2.6 8.2v2.4M2.6 12.7v2.4" stroke-width="1.7"/>',
    ),
    lock: '<svg width="14" height="16" viewBox="0 0 18 20"><path d="M4.5 8V5.8a4.5 4.5 0 0 1 9 0V8" fill="none" stroke="var(--overlay-accent)" stroke-width="2.2"/><rect x="1.5" y="8" width="15" height="11" rx="3" fill="var(--overlay-accent)"/></svg>',
    check:
      '<svg width="20" height="16" viewBox="0 0 20 16"><path d="M2.5 8.5l5 5L17.5 2.5" fill="none" stroke="var(--overlay-accent)" stroke-width="2.8" stroke-linecap="round" stroke-linejoin="round"/></svg>',
    micOff:
      '<svg width="20" height="22" viewBox="0 0 20 22" fill="none" stroke="var(--overlay-danger)" stroke-width="1.8" stroke-linecap="round"><rect x="6.5" y="1.5" width="7" height="12" rx="3.5"/><path d="M3 10.5a7 7 0 0 0 14 0M10 17.5v3M6.5 20.5h7"/><path d="M2 2l16 18" stroke-width="2"/></svg>',
    play: '<svg width="11" height="12" viewBox="0 0 11 12"><path d="M1.5 1.2v9.6c0 .5.5.8.9.5l7.6-4.8a.6.6 0 0 0 0-1L2.4.7c-.4-.3-.9 0-.9.5z" fill="#000"/></svg>',
  };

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

  // ---------- blur-in / blur-out ----------
  /** Appears with blur r → 0, opacity 0 → 1, scale s → 1 on a spring; leaves with blur 0 → 6 over 160 ms ease-in. */
  class Fx {
    constructor(node, { blur = 10, scale = 0.97, shown = false, params = SP.appear } = {}) {
      this.node = node;
      this.blur = blur;
      this.scale = scale;
      this.params = params;
      this.p = new M.Spring(shown ? 1 : 0, params);
      this.shown = shown;
      this.pending = -1;
      this.out = null;
      this.extra = "";
    }
    in(delay = 0, params) {
      if (params) this.params = params;
      this.p.set(reduce ? { response: 0.15, dampingFraction: 1 } : this.params);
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
    leave(delay = 0) {
      if (!this.shown && !this.out) return this;
      const cur = this.state();
      this.shown = false;
      this.pending = -1;
      this.out = { t0: now + delay, o: cur.o, b: cur.b, s: cur.s };
      return this;
    }
    snapOut() {
      this.shown = false;
      this.out = null;
      this.pending = -1;
      this.p.snap(0);
      return this;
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
        const k = clamp((now - this.out.t0) / (reduce ? 0.15 : 0.16), 0, 1);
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
      return {
        o: clamp(p, 0, 1),
        b: Math.max(0, b * (1 - p)),
        s: s + (1 - s) * p,
      };
    }
    apply() {
      const { o, b, s } = this.state();
      const st = this.node.style;
      st.opacity = o.toFixed(3);
      st.filter = b > 0.05 ? `blur(${b.toFixed(2)}px)` : "none";
      st.transform = `${this.extra} scale(${s.toFixed(4)})`;
      st.visibility = o <= 0.001 ? "hidden" : "visible";
    }
  }
  const fxs = new Set();
  const track = (fx) => {
    fxs.add(fx);
    return fx;
  };

  // ---------- shape, rim, camera ----------
  const sh = {
    x: new M.Spring(AX, SP.morph),
    w: new M.Spring(PILL_W, SP.morph),
    h: new M.Spring(PILL_W, SP.morph),
    r: new M.Spring(20, SP.morph),
  };
  const panelFx = track(new Fx(panel, { blur: 10, scale: 0.97 }));
  const rim = { op: new M.Spring(0, SP.settle), angle: 0, speed: 1 };
  const cam = {
    x: new M.Spring(720, CAM),
    y: new M.Spring(450, CAM),
    z: new M.Spring(1, CAM),
  };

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
    pillEl.innerHTML = "";
    cardEl.innerHTML = "";
    for (const f of [...fxs]) if (f !== panelFx && !f.aid) fxs.delete(f);
    card = null;
    lines.length = 0;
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

  // ---------- the pill ----------
  function dotsTop() {
    // centred between the icon and the bottom padding (or the lock)
    const bottom = locked ? ph - 12 - 16 : ph - 10;
    return (10 + ICON + bottom) / 2 - COL / 2;
  }
  function buildPill() {
    pillEl.innerHTML = "";
    pillEl.style.height = `${ph}px`;
    const icon = el("div", "icon", ICONS[scene.icon]);
    icon.style.top = "11px";
    const col = el("div", "glyph");
    Object.assign(col.style, { top: "0px", height: `${ph}px` });
    dots.length = 0;
    const top = dotsTop();
    for (let i = 0; i < 8; i++) {
      const d = el("i", "dot");
      d.style.top = `${top + i * PITCH}px`;
      col.append(d);
      dots.push({ node: d, w: new M.Spring(DOT, LIQUID), o: 0.45 });
    }
    const lock = el("div", "glyph", G.lock);
    lock.style.top = `${ph - 12 - 16}px`;
    const check = el("div", "glyph", G.check);
    check.style.top = `${top + COL / 2 - 8}px`;
    pillEl.append(icon, col, lock, check);
    pill.icon = track(new Fx(icon));
    pill.dots = track(new Fx(col));
    pill.lock = track(new Fx(lock, { scale: 0.7 }));
    pill.check = track(new Fx(check, { scale: 0.5 }));
  }

  function arm(lock) {
    if (phase !== "idle") return;
    clearTimers();
    phase = "listening";
    locked = lock;
    ph = lock ? LOCK_H : PILL_H;
    cardEl.innerHTML = "";
    card = null;
    buildPill();
    sh.x.snap(AX);
    sh.w.snap(PILL_W);
    sh.h.snap(PILL_W);
    sh.r.snap(20);
    sh.h.to(ph, reduce ? SP.settle : SP.appear);
    panelFx.in(0);
    pill.icon.in(0.06);
    pill.dots.in(0.09);
    if (lock) pill.lock.in(0.14);
    const ex = scene.example ? byId(scene.example) : null;
    voiceEnv = ex ? M.speechEnvelope(ex.utterance, { rate: 1.45, hz: 60, seed: 11 }) : null;
    voiceOn = true;
    speakAt = now + 0.35;
    rim.speed = 1;
    camTo("pill");
  }

  function cancelPill() {
    phase = "leaving";
    voiceOn = false;
    rim.op.to(0);
    for (const f of [pill.icon, pill.dots, pill.lock]) f?.leave();
    sh.h.to(PILL_W, SP.settle);
    panelFx.leave(0.1);
    after(0.3, () => {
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

  function buildPromptCard() {
    const pages = pagesFor();
    const idx = pages.length - 1;
    cardEl.innerHTML = "";
    cardEl.style.width = `${CARD_W}px`;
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

    const body = el("div", "body");
    const hint = el("div", "hint", "Press Return to insert");
    const foot = el("div", "foot");
    foot.style.width = "400px";
    const agent = el("div", "agent");
    const name = el("div", "name");
    agent.append(name, el("span", "kc", G.tab));
    const icons = el("div", "icons");
    const ibs = [G.copy, G.redo, G.quote].map((g) => el("div", "ib", g));
    icons.append(...ibs);
    const primary = el("div", "primary");
    const lab = el("div", "lab");
    primary.append(lab, el("span", "kc", G.ret));
    foot.append(agent, icons, primary);
    cardEl.append(hdr, body, hint, foot);

    card = {
      kind: "prompt",
      w: CARD_W,
      pages,
      idx,
      hdr,
      count,
      body,
      hint,
      foot,
      agent,
      name,
      icons,
      ibs,
      primary,
      lab,
      said: null,
      saidFx: null,
      page: null,
      pageFx: null,
      sayH: new M.Spring(0, SP.morph),
      nameW: new M.Spring(0, SP.settle),
      primW: new M.Spring(0, SP.settle),
      fx: {
        hdr: track(new Fx(hdr)),
        body: track(new Fx(body)),
        hint: track(new Fx(hint, { scale: 1 })),
        foot: track(new Fx(foot)),
      },
      countFx: null,
      nameFx: null,
      labFx: null,
      sendLabel: false,
      targetH: 0,
      pageH: 0,
    };
    setCount(true);
    setAgentName(true);
    setPrimary(false, true);
    showPage("initial", false);
    return card;
  }

  function swapText(container, text, oldFx, snap) {
    const span = el("span", "", esc(text));
    container.append(span);
    if (oldFx) {
      oldFx.leave();
      const node = oldFx.node;
      after(0.2, () => {
        node.remove();
        fxs.delete(oldFx);
      });
    }
    const fx = track(new Fx(span, { blur: 6, scale: 1 }));
    if (snap) fx.snapIn();
    else fx.in(0, SP.settle);
    return fx;
  }
  function setCount(snap) {
    card.countFx = swapText(card.count, `${card.idx + 1} / ${card.pages.length}`, card.countFx, snap);
  }
  function setAgentName(snap) {
    const label = AGENT_NAME[card.pages[card.idx].agent];
    card.nameFx = swapText(card.name, label, card.nameFx, snap);
    const w = measureText(label, '500 15px "SF Stand-in"');
    if (snap) card.nameW.snap(w);
    else card.nameW.to(w);
  }
  function setPrimary(send, snap) {
    card.sendLabel = send;
    const label = send ? "Insert and send" : "Insert";
    card.labFx = swapText(card.lab, label, card.labFx, snap);
    const w = 18 + measureText(label, '500 15px "SF Stand-in"') + 12 + 26 + 8;
    if (snap) card.primW.snap(w);
    else card.primW.to(w);
  }

  /** Builds the current page (what you said + the prompt for the chosen agent) and cross-fades to it.
   *  "initial": measured but left hidden, for the card's own blur-in. */
  function showPage(mode, sweep) {
    const initial = mode === "initial";
    const { ex, agent } = card.pages[card.idx];
    // what you said
    const said = el("div", "blk said");
    Object.assign(said.style, { top: "68px", width: "400px" });
    const words = M.cleanDictation(ex.utterance);
    said.innerHTML = `<div class="txt">${esc(words)}</div>`;
    cardEl.append(said);
    const txt = said.firstChild;
    if (txt.scrollHeight > txt.clientHeight + 2)
      said.insertAdjacentHTML("beforeend", '<div class="more">Show all</div>');
    const tH = said.offsetHeight;
    if (card.saidFx) {
      const old = card.saidFx;
      old.leave();
      after(0.2, () => {
        old.node.remove();
        fxs.delete(old);
      });
    }
    card.said = said;
    card.saidFx = track(new Fx(said, { blur: 6 }));
    // the prompt
    const page = el("div", "page");
    const text = ex.renders[agent];
    page.innerHTML = `<div class="prompt">${promptHtml(text, ex.terms)}</div>`;
    card.body.append(page);
    const pH = page.offsetHeight;
    if (card.pageFx) {
      const old = card.pageFx;
      old.leave();
      after(0.2, () => {
        old.node.remove();
        fxs.delete(old);
      });
    }
    card.page = page;
    card.pageFx = track(new Fx(page, { blur: 6, scale: 1 }));
    // underlines, measured from layout (offsets ignore the camera and blur-in transforms)
    lines.length = 0;
    const prompt = page.firstChild;
    const terms = [...prompt.querySelectorAll(".tm")];
    terms.forEach((t, ti) => {
      const segs = [];
      for (const w of t.querySelectorAll(".tw")) {
        const s = segs[segs.length - 1];
        if (s && Math.abs(s.top - w.offsetTop) < 4) s.right = w.offsetLeft + w.offsetWidth;
        else
          segs.push({
            top: w.offsetTop,
            left: w.offsetLeft,
            right: w.offsetLeft + w.offsetWidth,
          });
      }
      segs.forEach((s, si) => {
        const u = el("div", "uline");
        Object.assign(u.style, {
          left: `${s.left}px`,
          top: `${s.top + 17}px`,
          width: `${s.right - s.left}px`,
        });
        prompt.append(u);
        const tw = new M.Tween(sweep && !reduce ? 0 : 1);
        lines.push({ node: u, tw, ti, si, n: segs.length });
      });
    });
    const maxBody = maxCard - (68 + tH + 16 + 100);
    card.pageH = pH;
    card.bodyH = Math.min(pH, maxBody);
    card.targetH = 68 + tH + 16 + card.bodyH + 100;
    if (initial) {
      card.sayH.snap(tH);
    } else {
      card.sayH.to(tH);
      card.saidFx.in(0.04);
      card.pageFx.in(0.06);
      sh.h.to(card.targetH, SP.morph);
    }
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
    cardEl.innerHTML = "";
    cardEl.style.width = `${CARD_W}px`;
    const close = el("div", "close", G.x);
    Object.assign(close.style, { right: "20px", top: "20px" });
    const title = el("div", "blk q-title", esc(q.question));
    Object.assign(title.style, { top: "22px", width: "340px" });
    cardEl.append(close, title);
    const why = el("div", "blk q-why", esc(q.why));
    why.style.width = "360px";
    cardEl.append(why);
    why.style.top = `${22 + title.offsetHeight + 4}px`;
    let y = 22 + title.offsetHeight + 4 + why.offsetHeight + 14;
    const opts = q.options.map((o, i) => {
      const row = el(
        "div",
        "blk q-opt",
        `<div class="fill"></div><span class="kc">${i + 1}</span><span class="t">${esc(o)}</span>`,
      );
      Object.assign(row.style, {
        top: `${y}px`,
        width: "400px",
        marginTop: "0",
      });
      cardEl.append(row);
      y += 44 + 6;
      return row;
    });
    const hint = el("div", "hint", "Say it or press 1–3");
    hint.style.top = `${y + 8}px`;
    cardEl.append(hint);
    const H = y + 8 + 18 + 20;
    card = {
      kind: "question",
      w: CARD_W,
      targetH: H,
      opts,
      fills: opts.map(() => new M.Tween(0)),
      fx: {
        close: track(new Fx(close)),
        title: track(new Fx(title)),
        why: track(new Fx(why)),
        ...Object.fromEntries(opts.map((o, i) => [`o${i}`, track(new Fx(o))])),
        hint: track(new Fx(hint, { scale: 1 })),
      },
    };
    return card;
  }

  function buildErrorCard() {
    cardEl.innerHTML = "";
    cardEl.style.width = `${ERR_W}px`;
    const close = el("div", "close", G.x);
    Object.assign(close.style, { right: "16px", top: "16px" });
    const head = el(
      "div",
      "blk e-head",
      `${G.micOff}<div class="e-title">Sotto didn't hear anything</div><div class="e-body">Nothing came through the microphone. Play the recording back, then check which input Sotto is using.</div>`,
    );
    Object.assign(head.style, { top: "20px", width: "340px" });
    cardEl.append(close, head);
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
    cardEl.append(play);
    play.style.top = `${20 + head.offsetHeight + 18}px`;
    play.style.marginTop = "0";
    const fix = el("div", "blk e-fix", "Check microphone");
    Object.assign(fix.style, { width: "340px", marginTop: "0" });
    cardEl.append(fix);
    const fy = 20 + head.offsetHeight + 18 + 28 + 18;
    fix.style.top = `${fy}px`;
    const H = fy + 44 + 20;
    card = {
      kind: "error",
      w: ERR_W,
      targetH: H,
      fx: {
        head: track(new Fx(head)),
        close: track(new Fx(close)),
        play: track(new Fx(play)),
        fix: track(new Fx(fix)),
      },
    };
    return card;
  }

  function toCard(kind) {
    phase = kind === "prompt" ? "card" : kind;
    rim.op.to(0);
    if (kind === "prompt") buildPromptCard();
    else if (kind === "question") buildQuestionCard();
    else buildErrorCard();
    for (const f of [pill.icon, pill.dots, pill.lock, pill.check]) f?.leave();
    const W = card.w;
    const overflow = anchor.left + W - (1440 - 12);
    sh.x.to(overflow > 0 ? AX - overflow : AX, SP.morph);
    sh.w.to(W, SP.morph);
    sh.h.to(card.targetH, SP.morph);
    sh.r.to(24, SP.morph);
    cardEl.style.left = `${overflow > 0 ? -0 : 0}px`;
    // header, transcript, prompt, footer blur in, 30 ms apart from 80 ms
    const order = Object.values(card.fx).filter((f) => f !== card.fx.hint);
    order.forEach((f, i) => {
      f.in(0.08 + 0.03 * i);
    });
    if (kind === "prompt") {
      card.saidFx.in(0.11);
      card.pageFx.in(0.14);
      sweepUnderlines(0.62);
      after(0.9, () => card?.kind === "prompt" && phase === "card" && card.fx.hint.in(0, SP.settle));
    } else if (card.fx.hint) {
      after(0.9, () => card?.fx.hint && card.fx.hint.in(0, SP.settle));
    }
    camTo("card", false, [W, card.targetH]);
  }

  function hideHint() {
    if (card?.fx.hint?.shown) card.fx.hint.leave();
  }

  function cycleAgent(dir) {
    if (phase !== "card") return;
    hideHint();
    const p = card.pages[card.idx];
    p.agent = AGENTS[(AGENTS.indexOf(p.agent) + dir + AGENTS.length) % AGENTS.length];
    setAgentName(false);
    showPage(false, false);
  }

  function stepPage(dir) {
    if (phase !== "card") return;
    const n = clamp(card.idx + dir, 0, card.pages.length - 1);
    if (n === card.idx) return;
    hideHint();
    card.idx = n;
    setCount(false);
    setAgentName(false);
    showPage(false, false);
  }

  function setSend(on) {
    if (phase !== "card" || card.sendLabel === on) return;
    setPrimary(on, false);
  }

  function flashIcon(i) {
    if (phase !== "card") return;
    const b = card.ibs[i];
    b.classList.add("on");
    after(0.35, () => b.classList.remove("on"));
  }

  // ---------- insert, leave ----------
  function typeInto(text, send) {
    const ib = anchor.inbox;
    if (!ib) return;
    if (anchor.kind === "chat") {
      if (send) {
        ib.classList.remove("has");
        ib.textContent = "Message the agent";
        const msg = el("div", "msg", esc(text.split("\n")[0]));
        msg.style.cssText = "max-height:57px;overflow:hidden";
        ib.parentNode.insertBefore(msg, ib);
      } else {
        ib.classList.add("has");
        ib.innerHTML = `<span class="typed">${esc(text)}</span>`;
      }
    } else {
      ib.innerHTML = `<span class="typed">&gt; ${esc(text)}</span>`;
    }
  }

  function insert({ send = false, said = false } = {}) {
    if (phase !== "card") return;
    const { ex, agent } = card.pages[card.idx];
    // paste first, then animate
    typeInto(said ? M.cleanDictation(ex.utterance) : ex.renders[agent], send);
    phase = "inserting";
    // follow the fold back down to the pill so the check reads
    after(0.12, () => camTo("pill"));
    for (const f of [...Object.values(card.fx), card.saidFx, card.pageFx]) f?.leave();
    sh.x.to(AX, SP.morph);
    sh.w.to(PILL_W, SP.morph);
    sh.h.to(PILL_H, SP.morph);
    sh.r.to(20, SP.morph);
    locked = false;
    ph = PILL_H;
    buildPill();
    pill.icon.in(0.14);
    pill.check.in(0.2);
    after(0.2 + 0.6, () => {
      pill.check.leave();
      pill.icon.leave();
      sh.h.to(PILL_W, SP.settle);
    });
    after(1.05, () => panelFx.leave());
    after(1.3, () => {
      phase = "idle";
      cardEl.innerHTML = "";
      card = null;
    });
  }

  function dismiss() {
    if (!["card", "question", "error"].includes(phase)) return;
    phase = "leaving";
    panelFx.leave();
    after(0.25, () => {
      phase = "idle";
      cardEl.innerHTML = "";
      card = null;
    });
  }

  function answer(i) {
    if (phase !== "question" || !card.opts[i]) return;
    card.fills[i].to(1, now, 0.12, EASE_OUT);
    phase = "answered";
    after(0.32, () => {
      for (const f of Object.values(card.fx)) f.leave();
      sh.x.to(AX, SP.morph);
      sh.w.to(PILL_W, SP.morph);
      sh.h.to(PILL_H, SP.morph);
      sh.r.to(20, SP.morph);
      locked = false;
      ph = PILL_H;
      buildPill();
      pill.icon.in(0.12);
      pill.dots.in(0.15);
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
    for (const f of [...Object.values(card.fx), card.saidFx, card.pageFx]) f?.leave();
    sh.x.to(AX, SP.morph);
    sh.w.to(PILL_W, SP.morph);
    sh.h.to(PILL_H, SP.morph);
    sh.r.to(20, SP.morph);
    locked = false;
    ph = PILL_H;
    buildPill();
    pill.icon.in(0.12);
    pill.dots.in(0.15);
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
    if (!AUTOPLAY) return;
    capFx = swapCaption(text);
  }
  function swapCaption(text) {
    if (capFx) {
      const old = capFx;
      old.leave();
      after(
        0.2,
        () => {
          old.node.remove();
          fxs.delete(old);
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
    const k = el("div", "key", esc(label));
    keysEl.append(k);
    const fx = track(new Fx(k, { blur: 6, scale: 0.8 }));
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
        fx.node.remove();
        fxs.delete(fx);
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
    for (const s of Object.values(sh)) s.step(dt);
    rim.op.step(dt);
    for (const s of Object.values(cam)) s.step(dt);
    for (const f of fxs) f.step(dt);
    if (card?.kind === "prompt") {
      card.sayH.step(dt);
      card.nameW.step(dt);
      card.primW.step(dt);
    }
    rim.angle += dt * ((2 * Math.PI) / 5) * rim.speed;
    // meter
    const listening = phase === "listening";
    const compiling = phase === "compiling";
    let peak = 0;
    for (let i = 0; i < dots.length; i++) {
      const d = dots[i];
      let lv = 0;
      if (listening) {
        // a little delay outward from the middle and a slow per-dot phase: it ripples, not pumps
        const delay = 0.035 * Math.abs(i - 3.5);
        lv = levelAt(now - delay) * (0.86 + 0.14 * Math.sin(2 * Math.PI * (1.6 * now + i * 0.37)));
        peak = Math.max(peak, lv);
      }
      const e = ENV[i];
      d.w.to(DOT + GROW * lv * e);
      d.w.step(dt);
      if (compiling) {
        const ph2 = ((((now - compileAt - i * 0.09) / 1.1) % 1) + 1) % 1;
        d.o = 0.35 + 0.65 * (0.5 - 0.5 * Math.cos(2 * Math.PI * ph2)) ** 1.6;
      } else {
        d.o = 0.45 + 0.55 * clamp(1.6 * lv * e, 0, 1);
      }
    }
    if (listening) rim.op.to(reduce ? 0.6 : 0.35 + 0.65 * clamp(peak * 1.15, 0, 1));
    else if (compiling) rim.op.to(0.6);
    else if (rim.op.target !== 0) rim.op.to(0);
    if (card?.kind === "question") for (const t of card.fills) t.sample(now);
    for (const l of lines) l.tw.sample(now);
  }

  function drawShape(x, top, w, h, r, opacity) {
    ctx.setTransform(S, 0, 0, S, 0, 0);
    ctx.clearRect(0, 0, PW, PH);
    if (opacity <= 0.001 || w < 1 || h < 1) return;
    const rr = Math.min(r, w / 2, h / 2);
    const path = () => {
      ctx.beginPath();
      ctx.roundRect(x, top, w, h, rr);
    };
    const ro = clamp(rim.op.value, 0, 1);
    const grad = () => {
      const g = ctx.createConicGradient(rim.angle, x + w / 2, top + h / 2);
      const stops = ["#F58BD9", "#A88CFF", "#79D2F2", "#F4E8B8", "#F58BD9"];
      stops.forEach((c, i) => {
        g.addColorStop(i / 4, c);
      });
      return g;
    };
    // glow: the rim blurred 8 pt at 35%, drawn first so the fill hides its inner half
    if (ro > 0.01 && !reduce) {
      ctx.save();
      ctx.globalAlpha = 0.35 * ro * opacity;
      ctx.filter = `blur(${8 * S}px)`;
      ctx.lineWidth = 6;
      ctx.strokeStyle = grad();
      path();
      ctx.stroke();
      ctx.restore();
    }
    ctx.save();
    ctx.globalAlpha = opacity;
    ctx.shadowColor = "rgba(0,0,0,0.45)";
    ctx.shadowBlur = 24 * S;
    ctx.shadowOffsetY = 8 * S;
    ctx.fillStyle = "#000";
    path();
    ctx.fill();
    ctx.restore();
    // hairline, then the rim on top of it
    ctx.save();
    ctx.globalAlpha = opacity * (1 - ro);
    ctx.lineWidth = 1;
    ctx.strokeStyle = "rgba(255,255,255,0.14)";
    ctx.beginPath();
    ctx.roundRect(x + 0.5, top + 0.5, w - 1, h - 1, Math.max(0, rr - 0.5));
    ctx.stroke();
    ctx.restore();
    if (ro > 0.01) {
      ctx.save();
      // a touch under full strength keeps the pastel stops soft against pure black
      ctx.globalAlpha = opacity * ro * 0.88;
      ctx.lineWidth = 1.5;
      ctx.strokeStyle = grad();
      ctx.beginPath();
      ctx.roundRect(x + 0.75, top + 0.75, w - 1.5, h - 1.5, Math.max(0, rr - 0.75));
      ctx.stroke();
      ctx.restore();
    }
  }

  function render() {
    for (const f of fxs) f.apply();
    const x = sh.x.value;
    const w = Math.max(0, sh.w.value);
    const h = Math.max(0, sh.h.value);
    const r = sh.r.value;
    const top = AY - h;
    drawShape(x, top, w, h, r, 1);
    Object.assign(clipEl.style, {
      left: `${x}px`,
      top: `${top}px`,
      width: `${w}px`,
      height: `${h}px`,
      borderRadius: `${Math.min(r, w / 2, h / 2)}px`,
    });
    for (const d of dots) {
      const dw = Math.max(DOT, d.w.value);
      d.node.style.width = `${dw.toFixed(2)}px`;
      d.node.style.left = `${(20 - dw / 2).toFixed(2)}px`;
      d.node.style.opacity = d.o.toFixed(3);
    }
    if (card) {
      cardEl.style.height = `${h}px`;
      if (card.kind === "prompt") {
        const tH = card.sayH.value;
        const bodyTop = 68 + tH + 16;
        const bodyH = Math.max(0, h - bodyTop - 100);
        card.body.style.top = `${bodyTop}px`;
        card.body.style.height = `${bodyH}px`;
        card.body.classList.toggle("fade", card.page && card.page.offsetHeight > bodyH + 2);
        card.hint.style.top = `${h - 68 - 18}px`;
        card.foot.style.top = `${h - 20 - 36}px`;
        card.name.style.width = `${card.nameW.value.toFixed(2)}px`;
        const pw = card.primW.value;
        card.primary.style.width = `${pw.toFixed(2)}px`;
        card.primary.style.left = `${(400 - pw).toFixed(2)}px`;
        card.icons.style.right = `${(pw + 14 - 6).toFixed(2)}px`;
      } else if (card.kind === "question") {
        card.fills.forEach((t, i) => {
          card.opts[i].firstChild.style.opacity = t.value.toFixed(3);
        });
      }
    }
    for (const l of lines) l.node.style.transform = `scaleX(${clamp(l.tw.value, 0, 1).toFixed(4)})`;
    if (CAMERA) {
      const z = cam.z.value;
      screen.style.transform = `translate(${(720 - cam.x.value * z).toFixed(2)}px, ${(450 - cam.y.value * z).toFixed(2)}px) scale(${z.toFixed(4)})`;
    }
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
    // 2. Cursor, hands-free
    at(2.3, () => {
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
  canvas.addEventListener("wheel", () => {});
  clipEl.addEventListener(
    "wheel",
    (e) => {
      if (!card?.page || card.kind !== "prompt") return;
      const max = Math.max(0, card.page.offsetHeight - card.body.offsetHeight);
      const cur = -Number.parseFloat(card.page.style.top || "0");
      card.page.style.top = `${-clamp(cur + e.deltaY, 0, max)}px`;
    },
    { passive: true },
  );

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
    /** The shape's rect in viewport pixels (for stills). */
    globalThis.__frame = () => {
      const r = panel.getBoundingClientRect();
      return { x: r.left, y: r.top, w: r.width, h: r.height };
    };
    /** The shape's current rect in viewport pixels (no camera), for the mockup PNGs. */
    globalThis.__shape = () => {
      const r = panel.getBoundingClientRect();
      const h = sh.h.value;
      return { x: r.left + sh.x.value, y: r.top + AY - h, w: sh.w.value, h };
    };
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
