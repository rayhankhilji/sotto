// The Sotto instrument, prototyped at true macOS point scale. Everything that moves is driven from one
// clock by springs (motion.js, token response/damping) and short tweens, so it is interruptible and a
// recording is frame-exact. Keys: hold Space (the talk key), ↵, ⌥↵, ⌘↵, ⇥, ← →, esc, 1–3.
// URL: ?autoplay (the scripted tour), ?capture (no rAF; the recorder steps the clock),
//      ?state=<id>&theme=light|dark (a frozen frame for the mockups), ?screen=1024x640.
(() => {
  const D = globalThis.SOTTO_DATA;
  const M = globalThis.SottoMotion;
  const SP = D.springs;
  const EASE = {
    out: M.bezier(...D.easing.out),
    exit: M.bezier(...D.easing.exit),
    sine: (p) => 0.5 - 0.5 * Math.cos(Math.PI * p),
  };
  const q = new URLSearchParams(location.search);
  const AUTOPLAY = q.has("autoplay");
  const CAPTURE = q.has("capture");
  const STILL = q.get("state");
  const [SCREEN_W, SCREEN_H] = (q.get("screen") ?? "1440x900").split("x").map(Number);

  const $ = (sel, root = document) => root.querySelector(sel);
  const el = (tag, cls, html) => {
    const n = document.createElement(tag);
    if (cls) n.className = cls;
    if (html !== undefined) n.innerHTML = html;
    return n;
  };
  const esc = (s) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
  const clamp = (v, lo = 0, hi = 1) => Math.min(hi, Math.max(lo, v));
  const lerp = (a, b, t) => a + (b - a) * t;
  const ex = (id) => D.examples.find((e) => e.id === id);

  // ---------- geometry (points) ----------
  const PANEL = 600; // the fixed transparent panel: 600 × 600, bottom-centred, 28 pt above the screen edge
  const PILL_H = 36;
  const PILL_MIN = 132;
  const PAD = 14;
  const BARS = 13;
  const PITCH = 6;
  const BAR_W = 2;
  const METER_W = (BARS - 1) * PITCH + BAR_W; // 74
  const METER_H = 20;
  const DOT = 6;
  const SHEET_W = 600;
  const Q_W = 480;
  const TOP = 40;
  const FOOT = 40;
  const LINE = 19;
  const GAP = 10; // a blank line in the prompt renders as a 10 pt gap, not a full line
  const MAX_SHEET = Math.min(460, Math.round((SCREEN_H - 24) * 0.5));
  const MAX_BODY = Math.min(360, MAX_SHEET - TOP - FOOT - 16);
  const TARGETS = [
    ["claude-code", "Claude"],
    ["codex", "Codex"],
    ["cursor", "Cursor"],
    ["gemini-cli", "Gemini"],
  ];
  const APP = { "claude-code": "Claude Code", codex: "Codex", cursor: "Cursor", "gemini-cli": "Gemini CLI" };

  // ---------- clock, springs, tweens ----------
  let now = 0;
  const springs = [];
  const timers = [];
  const sp = (v, p = SP.morph) => {
    const s = new M.Spring(v, p);
    springs.push(s);
    return s;
  };
  const tw = (v) => new M.Tween(v);
  const after = (sec, fn) => {
    const t = { at: now + sec, fn };
    timers.push(t);
    return t;
  };
  // Clears the flow's pending steps; script steps (the tour, frozen states) are marked `keep`.
  const clearTimers = () => {
    for (let i = timers.length - 1; i >= 0; i--) if (!timers[i].keep) timers.splice(i, 1);
  };
  let reduce = matchMedia("(prefers-reduced-motion: reduce)").matches || q.has("reduce");
  const go = (s, target, p) => (reduce ? s.snap(target) : s.to(target, p));

  // ---------- DOM ----------
  const screen = $("#screen");
  const panel = $("#panel");
  const inst = $("#inst");
  const hl = $(".hl", inst);
  const surface = $(".surface", inst);
  const meter = $("#meter");
  const mctx = meter.getContext("2d");
  const labelBox = $("#label");
  const point = $("#point");
  const dot = $(".dot", point);
  const red = $(".red", point);
  const glow = $(".glow", point);
  const capsule = $("#capsule");
  const capClip = $(".cl", capsule);
  const capText = $(".clip", capsule);
  const words = $(".words", capsule);
  const sheetTop = $("#sheet-top");
  const tabsRow = $(".tabs", sheetTop);
  const tabPill = $(".tab-pill", sheetTop);
  const ctx = $(".ctx", sheetTop);
  const body = $(".body", sheetTop);
  const moreNote = $(".more-note", sheetTop);
  const foot = $("#sheet-foot");
  const qsheet = $("#qsheet");
  const gloss = $("#gloss");
  const term = $("#term");
  const measure = $("#measure");
  const mbPoint = $("#mb-mark circle");

  const DPR = Math.max(2, devicePixelRatio || 1);
  meter.width = 92 * DPR;
  meter.height = 24 * DPR;
  meter.style.width = "92px";
  meter.style.height = "24px";

  const lastStyle = new WeakMap();
  const css = (node, prop, value) => {
    let m = lastStyle.get(node);
    if (!m) {
      m = {};
      lastStyle.set(node, m);
    }
    if (m[prop] === value) return;
    m[prop] = value;
    node.style[prop] = value;
  };
  const place = (node, x, y, s = 1) =>
    css(
      node,
      "transform",
      `translate(${x.toFixed(2)}px, ${y.toFixed(2)}px)${s === 1 ? "" : ` scale(${s.toFixed(4)})`}`,
    );

  // ---------- instrument state ----------
  const S = {
    w: sp(PILL_MIN),
    h: sp(PILL_H),
    r: sp(18),
    instY: sp(14, SP.pop),
    instScale: sp(0.72, SP.pop),
    shakeX: sp(0, SP.pop),
    px: sp(0),
    py: sp(PANEL - PILL_H / 2),
    pScale: sp(1, SP.pop),
    meterX: sp(0),
    labelX: sp(0),
    capW: sp(0, SP.snappy),
    capScale: sp(0.9, SP.snappy),
    capY: sp(6, SP.snappy),
    wordsX: sp(0, SP.snappy),
    tabX: sp(0, SP.snappy),
    tabW: sp(0, SP.snappy),
    glossScale: sp(0.92, SP.pop),
    glossY: sp(4, SP.pop),
  };
  const T = {
    instOp: tw(0),
    meterOp: tw(1),
    capOp: tw(0),
    sheetOp: tw(0),
    footOp: tw(0),
    qOp: tw(0),
    red: tw(0),
    glow: tw(0),
    breathe: tw(0),
    glossOp: tw(0),
    hudFade: tw(0),
  };

  const shake = { start: -1 };
  let mode = "idle"; // idle · listening · converging · compiling · ready · question · error · leaving
  let scenario = { id: "pool-hall", outcome: "ready" };
  let example = ex("pool-hall");
  let target = "claude-code";
  let altHeld = false;
  let focusTerm = -1;
  let labelState = { text: "", w: 0, spans: [] };
  let pages = [];
  let sheetH = 0;
  let qLayout = null;

  // meter
  const ring = new Float32Array(BARS + 1);
  const conv = Array.from({ length: BARS }, () => sp(0, SP.snappy));
  let speech = null; // { env, t0, idx, wordIdx }

  // ---------- text measurement ----------
  const mcanvas = document.createElement("canvas").getContext("2d");
  const textW = (s, font) => {
    mcanvas.font = font;
    return mcanvas.measureText(s).width;
  };
  const MONO11 = '400 11px "Spline Sans Mono"';

  /**
   * Lays a prompt out into visual lines at the body width, keeping the string exact: hanging indent for
   * "- " bullets, blank lines as 10 pt gaps, "Done when:"-style labels dimmed, and each added term's
   * position per line so its underline can sweep.
   */
  function layoutText(text, terms, kind = "prompt", said = "") {
    const lower = text.toLowerCase();
    const yours = said ? M.verbatimRanges(said, text) : [];
    const isYours = (at) => yours.some(([a, b]) => at >= a && at < b);
    const ranges = [];
    terms.forEach((t, i) => {
      const at = lower.indexOf(t.term.toLowerCase());
      if (at >= 0) ranges.push({ start: at, end: at + t.term.length, i });
    });
    const lines = [];
    let y = 0;
    let offset = 0;
    measure.className = kind === "said" ? "said" : "";
    for (const src of text.split("\n")) {
      const base = offset;
      offset += src.length + 1;
      if (!src.trim()) {
        lines.push({ kind: "blank", y, h: GAP });
        y += GAP;
        continue;
      }
      const bullet = /^(- |\d+\. )/.exec(src);
      // pieces split at term boundaries
      const cuts = new Set([0, src.length]);
      for (const r of ranges) {
        if (r.start >= base && r.start < base + src.length) cuts.add(r.start - base);
        if (r.end > base && r.end <= base + src.length) cuts.add(r.end - base);
      }
      const sorted = [...cuts].sort((a, b) => a - b);
      let html = "";
      for (let c = 0; c < sorted.length - 1; c++) {
        const a = sorted[c];
        const b = sorted[c + 1];
        const piece = src.slice(a, b);
        const r = ranges.find((x) => base + a >= x.start && base + a < x.end);
        for (const m of piece.matchAll(/(\S+)(\s*)|(\s+)/g)) {
          const word = m[1] ?? "";
          const space = m[2] ?? m[3] ?? "";
          const v = word && isYours(base + a + m.index) ? " v" : "";
          const attr = r ? ` class="w t" data-t="${r.i}"` : ` class="w${v}"`;
          if (word) html += `<span${attr}>${esc(word)}</span>`;
          if (space) html += `<span class="s"${r ? ` data-t="${r.i}"` : ""}>${space}</span>`;
        }
      }
      const indentPx = bullet
        ? textW(bullet[0], kind === "said" ? '400 13px "SF Stand-in"' : '400 12.5px "Spline Sans Mono"')
        : 0;
      measure.innerHTML = `<div style="padding-left:${indentPx}px;text-indent:${-indentPx}px">${html}</div>`;
      const wrap = measure.firstChild;
      const spans = [...wrap.children];
      const rows = [];
      for (const s of spans) {
        const top = s.offsetTop;
        let row = rows[rows.length - 1];
        if (!row || Math.abs(row.top - top) > 4) {
          row = { top, spans: [] };
          rows.push(row);
        }
        row.spans.push(s);
      }
      rows.forEach((row, ri) => {
        while (row.spans.length && row.spans[row.spans.length - 1].className === "s") row.spans.pop();
        const x0 = row.spans[0]?.offsetLeft ?? 0;
        const segs = [];
        for (const s of row.spans) {
          if (!s.classList.contains("t")) continue;
          const ti = Number(s.dataset.t);
          const seg = segs[segs.length - 1];
          const x = s.offsetLeft - x0;
          const right = x + s.offsetWidth;
          if (seg && seg.term === ti) seg.w = right - seg.x;
          else segs.push({ term: ti, x, w: right - x });
        }
        const section = kind === "prompt" && rows.length === 1 && /^[A-Z][\w ]{1,24}:$/.test(src.trim());
        lines.push({
          kind: section ? "section" : kind,
          y,
          h: LINE,
          x: ri > 0 ? indentPx : 0,
          html: row.spans.map((s) => s.outerHTML).join(""),
          segs,
        });
        y += LINE;
      });
    }
    return { lines, height: y };
  }

  // ---------- pill layout ----------
  function pillLayout(meterOn, labelW) {
    const content = (meterOn ? METER_W + 6 : 0) + DOT + (labelW ? 10 + labelW : 0);
    const w = Math.max(PILL_MIN, content + PAD * 2);
    const left = PANEL / 2 - w / 2 + (w - content) / 2;
    const pointX = left + (meterOn ? METER_W + 6 : 0) + DOT / 2;
    return { w, meterX: left, pointX, labelX: pointX + DOT / 2 + 10 };
  }
  function toPill(meterOn, labelW, p = SP.morph) {
    const L = pillLayout(meterOn, labelW);
    go(S.w, L.w, p);
    go(S.h, PILL_H, p);
    go(S.r, 18, p);
    go(S.px, L.pointX, p);
    go(S.py, PANEL - PILL_H / 2, p);
    go(S.meterX, L.meterX, p);
    go(S.labelX, L.labelX, p);
    return L;
  }

  /** Rolls the pill label to new text (y −8 out, +8 in, 160 ms) and resizes the pill to fit. */
  function setLabel(text, { cls = "", hint = "" } = {}) {
    const hints = hint ? hint.split("|") : [];
    const full = esc(text) + hints.map((x) => `<span class="hint">${esc(x)}</span>`).join("");
    if (labelState.text === full) return labelState.w;
    const w = text
      ? Math.ceil(textW(text, MONO11) + hints.reduce((a, x) => a + 12 + textW(x, MONO11), 0))
      : 0;
    for (const s of labelState.spans) {
      s.op.to(0, now, 0.16, EASE.out);
      s.y.to(-8, now, 0.16, EASE.out);
      s.dead = true;
    }
    if (text) {
      const n = el("div", `label abs ${cls}`, full);
      labelBox.append(n);
      const span = {
        n,
        op: tw(0).to(1, now, 0.16, EASE.out, 0.04),
        y: tw(8).to(0, now, 0.16, EASE.out, 0.04),
      };
      if (reduce) span.y.snap(0);
      labelState.spans.push(span);
    }
    labelState.text = full;
    labelState.w = w;
    return w;
  }

  // ---------- live words ----------
  let wordSpans = [];
  function addWord(word) {
    const n = el("span", "", `${esc(word)} `);
    words.append(n);
    const s = { n, op: tw(0).to(0.55, now, 0.12, EASE.out), y: tw(3).to(0, now, 0.12, EASE.out), born: now };
    wordSpans.push(s);
    // Words older than the last two are confirmed.
    for (const w of wordSpans.slice(0, -2)) if (w.op.target < 0.85) w.op.to(0.85, now, 0.12, EASE.out);
    if (wordSpans.length === 1) {
      T.capOp.to(1, now, 0.12, EASE.out);
      go(S.capScale, 1, SP.snappy);
      go(S.capY, 0, SP.snappy);
    }
    fitCapsule();
  }
  function fitCapsule() {
    const tw_ = words.scrollWidth;
    const inner = 536;
    const cw = Math.min(560, tw_ + 24);
    go(S.capW, cw, SP.snappy);
    go(S.wordsX, tw_ <= inner ? (inner - tw_) / 2 : inner - tw_, SP.snappy);
    capText.classList.toggle("fade", tw_ > inner);
  }
  function clearWords() {
    words.innerHTML = "";
    wordSpans = [];
    S.capW.snap(0);
    S.wordsX.snap(0);
    S.capScale.snap(0.9);
    S.capY.snap(6);
    T.capOp.snap(0);
  }

  // ---------- terminal ----------
  const prompt = (repo) => `<span class="tp">~/code/${repo}</span> <span class="tg">main</span> $ `;
  const BACKDROP = {
    "pool-hall": (e) => `${prompt("pool-hall")}git log --oneline -3
4e1c2a9 Add table lamps and cue rack
b07d1f3 Load pool table GLB, felt material
91aa0e2 First person camera and room shell

${prompt("pool-hall")}claude
${
  e.lastAgentTurn
    ? `
<span class="td">&gt; ok so the pool hall scene, the lighting's all wrong, it's kind of flat? …</span>

  ${esc(e.lastAgentTurn)}
`
    : ""
}
&gt; `,
    "moss-runner": () => `${prompt("moss-runner")}git log --oneline -3
a71c0e4 Wall slide and double jump
5be2d18 Tilemap from Tiled export
0c93f7a Player controller, arcade physics

${prompt("moss-runner")}cursor-agent

&gt; `,
    listkeeper: () => `${prompt("listkeeper")}git log --oneline -3
8c41d07 Reorder items by drag
2f9e6b1 Lists page with Postgres storage
d03a7c5 Email sign-in

${prompt("listkeeper")}codex

&gt; `,
  };
  function setTerminal(e, pasted = "") {
    const cmd = { "claude-code": "claude", codex: "codex", cursor: "cursor-agent", "gemini-cli": "gemini" }[
      e.agent
    ];
    $(".term-bar span", term).textContent = `${e.repo.name} — ${cmd} — 132×36`;
    $("pre", term).innerHTML =
      `${BACKDROP[e.repo.name](e)}<span class="pasted">${esc(pasted)}</span><span class="caret"></span>`;
  }

  // ---------- sheet ----------
  function renderTabs() {
    for (const t of tabsRow.querySelectorAll(".tab")) t.remove();
    for (const [id, name] of TARGETS) {
      const t = el("span", `tab${id === target ? " on" : ""}`, name);
      t.dataset.id = id;
      tabsRow.append(t);
    }
    ctx.textContent = `${example.repo.name} · ${example.repo.stack[0]}`;
  }
  function moveTabPill(snap) {
    const on = tabsRow.querySelector(".tab.on");
    if (!on) return;
    const x = on.offsetLeft;
    const w = on.offsetWidth;
    if (snap || reduce) {
      S.tabX.snap(x);
      S.tabW.snap(w);
    } else {
      S.tabX.to(x, SP.snappy);
      S.tabW.to(w, SP.snappy);
    }
  }

  function footHtml() {
    const n = example.terms.length;
    const left = example.fidelityOk
      ? `${n === 0 ? "No terms added" : `${n} ${n === 1 ? "term" : "terms"} added`} · your words kept`
      : "One of your phrases changed · check before sending";
    return `<span>${left}</span><span class="sp"></span><span class="swap">
      <span class="v-main abs" style="position:relative;display:inline-flex;align-items:center"><span class="keycap"><kbd>↵</kbd>Insert</span><span class="k">⌘↵ send</span><span class="k">esc</span></span>
      <span class="v-alt abs" style="left:auto;right:0;top:0;display:inline-flex;align-items:center;opacity:0"><span class="keycap"><kbd>⌥↵</kbd>Insert what I said</span><span class="k">esc</span></span>
    </span>`;
  }
  const swapState = { main: tw(1), alt: tw(0) };

  /** Builds a page of lines for the body and returns its content height. */
  function buildPage(kind) {
    const text = kind === "said" ? M.cleanDictation(example.utterance) : example.renders[target];
    const lay =
      kind === "said"
        ? layoutText(text, [], "said")
        : layoutText(text, example.terms, "prompt", example.utterance);
    const page = { node: el("div", "page"), lines: [], op: tw(0), height: lay.height, kind };
    for (const L of lay.lines) {
      if (L.kind === "blank") continue;
      const n = el(
        "div",
        `line ${L.kind === "section" ? "section" : L.kind === "said" ? "said" : ""}`,
        L.html,
      );
      const ul = L.segs.map((s) => {
        const u = el("div", "uline");
        u.style.left = `${s.x}px`;
        u.style.width = `${s.w}px`;
        u.style.top = "17px";
        n.append(u);
        // one backing box per segment, behind the glyphs, so a two-word term focuses as one shape
        const f = el("div", "tfocus");
        f.style.left = `${s.x - 2}px`;
        f.style.width = `${s.w + 4}px`;
        n.prepend(f);
        return { node: u, focus: f, term: s.term, w: s.w, sx: tw(0) };
      });
      page.node.append(n);
      page.lines.push({ node: n, x: 18 + L.x, y: L.y, dy: sp(0, SP.snappy), op: tw(1), ul });
    }
    body.append(page.node);
    return page;
  }

  function bodyMetrics(page) {
    const h = Math.min(page.height, MAX_BODY);
    const hidden = page.lines.filter((l) => l.y + LINE > h + 1).length;
    return { h, hidden };
  }

  function showPage(kind, { stagger = false, sweep = false, delay = 0 } = {}) {
    for (const p of pages) {
      p.op.to(0, now, 0.12, EASE.out);
      p.dead = true;
    }
    const page = buildPage(kind);
    pages.push(page);
    page.op.to(1, now, stagger ? 0.001 : 0.12, EASE.out, stagger ? 0 : 0.03);
    const { h, hidden } = bodyMetrics(page);
    body.style.height = `${h}px`;
    body.classList.toggle("more", hidden > 0);
    moreNote.textContent = hidden ? `${hidden} more ${hidden === 1 ? "line" : "lines"} ↓` : "";
    moreNote.style.top = `${TOP + 4 + h - 16}px`;
    if (stagger) {
      page.lines.forEach((l, i) => {
        const d = delay + Math.min(i, 12) * 0.014;
        l.op = tw(0).to(1, now, 0.2, EASE.out, d);
        l.dy.snap(reduce ? 0 : 4);
        after(d, () => go(l.dy, 0, SP.snappy));
      });
    }
    const segsByTerm = new Map();
    for (const l of page.lines)
      for (const u of l.ul) {
        if (!segsByTerm.has(u.term)) segsByTerm.set(u.term, []);
        segsByTerm.get(u.term).push(u);
      }
    [...segsByTerm.keys()]
      .sort((a, b) => a - b)
      .forEach((t, k) => {
        const segs = segsByTerm.get(t);
        const total = segs.reduce((a, s) => a + s.w, 0);
        let start = delay + Math.min(page.lines.length, 12) * 0.014 + 0.33 + k * 0.22;
        for (const s of segs) {
          const dur = 0.18 * (s.w / total);
          if (sweep && !reduce) s.sx.to(1, now, dur, EASE.out, start);
          else s.sx.snap(1);
          start += dur;
        }
      });
    sheetH = TOP + 4 + h + 12 + FOOT;
    return sheetH;
  }

  function toSheet() {
    mode = "ready";
    target = example.agent;
    altHeld = false;
    renderTabs();
    foot.innerHTML = footHtml();
    swapState.main.snap(1);
    swapState.alt.snap(0);
    const H = showPage("prompt", { stagger: true, sweep: true, delay: 0.09 });
    moveTabPill(true);
    go(S.w, SHEET_W, SP.morph);
    go(S.h, H, SP.morph);
    go(S.r, 20, SP.morph);
    go(S.px, 16 + DOT / 2, SP.morph);
    go(S.py, PANEL - FOOT / 2, SP.morph);
    T.breathe.to(0, now, 0.2, EASE.out);
    setLabel("");
    T.sheetOp.to(1, now, 0.16, EASE.out, 0.09);
    T.footOp.to(1, now, 0.2, EASE.out, 0.16);
    caption("Your words, set for Claude Code", "yellow marks only what Sotto added");
  }

  function retarget(dir) {
    if (mode !== "ready" || altHeld) return;
    const i = TARGETS.findIndex(([id]) => id === target);
    target = TARGETS[(i + dir + TARGETS.length) % TARGETS.length][0];
    for (const t of tabsRow.querySelectorAll(".tab")) t.classList.toggle("on", t.dataset.id === target);
    moveTabPill(false);
    const H = showPage("prompt");
    go(S.h, H, SP.morph);
    hideGloss();
  }

  function setAlt(on) {
    if (mode !== "ready" || altHeld === on) return;
    altHeld = on;
    hideGloss();
    swapState.main.to(on ? 0 : 1, now, 0.12, EASE.out);
    swapState.alt.to(on ? 1 : 0, now, 0.12, EASE.out);
    const H = showPage(on ? "said" : "prompt");
    go(S.h, H, SP.morph);
    for (const t of tabsRow.querySelectorAll(".tab")) t.style.opacity = on ? "0.35" : "";
  }

  // ---------- gloss ----------
  function showGloss(i) {
    const page = pages.find((p) => !p.dead);
    if (!page || !example.terms.length) return;
    focusTerm = (i + example.terms.length) % example.terms.length;
    const t = example.terms[focusTerm];
    for (const L of page.lines) for (const u of L.ul) u.focus.classList.toggle("on", u.term === focusTerm);
    const line = page.lines.find((l) => l.ul.some((u) => u.term === focusTerm));
    if (!line) return;
    const seg = line.ul.find((u) => u.term === focusTerm);
    gloss.innerHTML = `<div class="g-term">${esc(t.term)}</div><div class="g-def">${esc(t.gloss)}</div><div class="g-why">${esc(t.settles)}</div>${
      t.replaces ? `<div class="g-why">You said “${esc(t.replaces)}”</div>` : ""
    }`;
    const gh = gloss.offsetHeight;
    const x = clamp(line.x + Number.parseFloat(seg.node.style.left) - 13, 12, PANEL - 292);
    const y = PANEL - S.h.target + TOP + 4 + line.y - gh - 8;
    gloss.dataset.x = String(x);
    gloss.dataset.y = String(y);
    T.glossOp.to(1, now, 0.12, EASE.out);
    S.glossScale.snap(reduce ? 1 : 0.92).to(1, SP.pop);
    S.glossY.snap(reduce ? 0 : 4).to(0, SP.pop);
  }
  function hideGloss() {
    if (focusTerm < 0) return;
    focusTerm = -1;
    for (const n of body.querySelectorAll(".tfocus.on")) n.classList.remove("on");
    T.glossOp.to(0, now, 0.1, EASE.out);
  }

  // ---------- question ----------
  function toQuestion() {
    mode = "question";
    const qd = example.question;
    qsheet.innerHTML = "";
    const title = el("div", "q-title", esc(qd.question));
    const why = el("div", "q-why", esc(qd.why));
    qsheet.append(title, why);
    const th = title.offsetHeight;
    why.style.top = `${18 + th + 6}px`;
    const wh = why.offsetHeight;
    let y = 18 + th + 6 + wh + 12;
    const opts = qd.options.map((o, i) => {
      const n = el("div", "q-opt", `<i class="bg"></i><b>${i + 1}</b><span>${esc(o)}</span>`);
      n.style.top = `${y}px`;
      y += 38;
      qsheet.append(n);
      return { n, bg: $(".bg", n), op: tw(0), dy: sp(4, SP.snappy), sel: tw(0) };
    });
    const H = y + 8 + FOOT;
    const qfoot = el(
      "div",
      "foot",
      `<span>One question</span><span class="sp"></span><span class="k">1–${opts.length} choose</span><span class="k">esc</span>`,
    );
    qfoot.style.width = `${Q_W}px`;
    qfoot.style.top = "0px";
    qfoot.style.bottom = "auto";
    qsheet.append(qfoot);
    qLayout = { H, opts, title, why, foot: qfoot };
    opts.forEach((o, i) => {
      o.op.to(1, now, 0.2, EASE.out, 0.14 + i * 0.03);
      if (reduce) o.dy.snap(0);
      else after(0.14 + i * 0.03, () => o.dy.to(0, SP.snappy));
    });
    go(S.w, Q_W, SP.morph);
    go(S.h, H, SP.morph);
    go(S.r, 20, SP.morph);
    go(S.px, (PANEL - Q_W) / 2 + 16 + DOT / 2, SP.morph);
    go(S.py, PANEL - FOOT / 2, SP.morph);
    T.breathe.to(0, now, 0.2, EASE.out);
    setLabel("");
    T.qOp.to(1, now, 0.16, EASE.out, 0.09);
    caption("One question, only when it changes the build", "say the answer or press 1–3");
  }
  function answer(n) {
    if (mode !== "question" || !qLayout || n > qLayout.opts.length) return;
    const o = qLayout.opts[n - 1];
    o.sel.to(1, now, 0.08, EASE.out);
    after(0.32, () => {
      T.qOp.to(0, now, 0.1, EASE.out);
      mode = "compiling";
      setLabel(`Writing for ${APP[example.agent]}`);
      toPill(false, labelState.w);
      T.breathe.to(1, now, 0.3, EASE.out);
      // examples.json records this question, not the compile that follows an answer: end the tour here.
      after(1.4, () => leave("cancel"));
    });
  }

  // ---------- the flow ----------
  function arm() {
    if (mode !== "idle" && mode !== "leaving") return;
    clearTimers();
    mode = "listening";
    example = ex(scenario.id);
    setTerminal(example);
    hideGloss();
    for (const p of pages) p.node.remove();
    pages = [];
    T.sheetOp.snap(0);
    T.footOp.snap(0);
    T.qOp.snap(0);
    T.red.snap(0);
    T.glow.snap(0);
    T.breathe.snap(0);
    T.meterOp.snap(1);
    S.pScale.snap(1);
    S.shakeX.snap(0);
    for (const c of conv) c.snap(0);
    ring.fill(0);
    clearWords();
    for (const s of labelState.spans) s.n.remove();
    labelState = { text: "", w: 0, spans: [] };
    // Appear in one spring: y +14 → 0, scale 0.72 → 1.
    const L = pillLayout(true, 0);
    for (const k of ["w", "h", "r", "px", "py", "meterX", "labelX"]) S[k].snap(0);
    S.w.snap(L.w);
    S.h.snap(PILL_H);
    S.r.snap(18);
    S.px.snap(L.pointX);
    S.py.snap(PANEL - PILL_H / 2);
    S.meterX.snap(L.meterX);
    S.labelX.snap(L.labelX);
    S.instY.snap(reduce ? 0 : 14).to(0, SP.pop);
    S.instScale.snap(reduce ? 1 : 0.72).to(1, SP.pop);
    T.instOp.snap(0).to(1, now, reduce ? 0.12 : 0.1, EASE.out);
    speech = {
      env: M.speechEnvelope(example.utterance, { rate: AUTOPLAY || STILL ? 1.75 : 1.15 }),
      t0: now + 0.05,
      idx: -1,
      word: 0,
    };
    after(0.3, () => {
      if (mode !== "listening") return;
      const w = setLabel(example.repo.name);
      toPill(true, w);
    });
    hud("fn", true);
    caption("Hold fn and ramble", "your voice, drawn as the mark: loose sound narrowing to a point");
  }

  function release() {
    hud("fn", false);
    if (mode !== "listening") return;
    mode = "converging";
    speech = null;
    conv.forEach((c, i) => {
      after(i * 0.01, () => go(c, 1, SP.snappy));
    });
    // The live words are swallowed into the pill.
    go(S.capScale, 0.92, SP.snappy);
    go(S.capY, 10, SP.snappy);
    T.capOp.to(0, now, 0.18, EASE.out);
    caption("Let go: it reads the repo and compiles", "one model call, about two seconds");
    after(0.24, () => {
      T.meterOp.to(0, now, 0.08, EASE.out);
      runCompile();
    });
  }

  function stageLabel(stage) {
    const n = example.terms?.length ?? 0;
    return {
      context: `Reading ${example.repo.name} · ${example.repo.stack[0]}`,
      lexicon: "Finding terms",
      intent: "Working out what you mean",
      question: "One question",
      render: `Writing for ${APP[example.agent]}`,
      fidelity: n ? `Checking your words · ${n} ${n === 1 ? "term" : "terms"}` : "Checking your words",
    }[stage];
  }
  const STAGE_TIME = { context: 0.2, lexicon: 0.26, intent: 1.1, render: 0.22, fidelity: 0.24, question: 0 };

  function runCompile() {
    mode = "compiling";
    T.breathe.to(1, now, 0.3, EASE.out);
    const stages = ["context", ...example.stages];
    let t = 0;
    for (const stage of stages) {
      after(t, () => {
        if (mode !== "compiling") return;
        if (stage === "question") return toQuestion();
        if (scenario.outcome === "error" && stage === "render") return fail();
        const w = setLabel(stageLabel(stage));
        toPill(false, w);
      });
      t += STAGE_TIME[stage];
    }
    if (example.kind === "question") return;
    after(t, () => {
      if (mode !== "compiling") return;
      if (scenario.outcome === "auto") autoInsert();
      else toSheet();
    });
  }

  function fail() {
    mode = "error";
    T.breathe.to(0, now, 0.12, EASE.out);
    T.red.to(1, now, 0.12, EASE.out);
    const w = setLabel("OpenRouter didn't answer in 20 s", { cls: "err", hint: "↵ retry|⌥↵ as said" });
    toPill(false, w);
    // Shake ±4 pt, two cycles, once the pill has its new width (a damped sine; SwiftUI: keyframeAnimator).
    after(0.3, () => {
      if (!reduce) shake.start = now;
    });
    caption("Errors say what to do next", "your words are kept");
  }

  function retry() {
    if (mode !== "error") return;
    scenario = { ...scenario, outcome: "ready" };
    T.red.to(0, now, 0.12, EASE.out);
    mode = "compiling";
    T.breathe.to(1, now, 0.3, EASE.out);
    let t = 0;
    for (const stage of ["intent", "render", "fidelity"]) {
      after(t, () => {
        if (mode !== "compiling") return;
        toPill(false, setLabel(stageLabel(stage)));
      });
      t += STAGE_TIME[stage] * (stage === "intent" ? 0.8 : 1);
    }
    after(t, () => mode === "compiling" && toSheet());
  }

  function flash() {
    S.pScale.to(1.8, SP.pop);
    after(0.11, () => S.pScale.to(1, SP.pop));
    T.glow.to(1, now, 0.08, EASE.out);
    after(0.1, () => T.glow.to(0, now, 0.34, EASE.out));
  }

  function insert(kind) {
    if (mode !== "ready") return;
    const text = kind === "said" ? M.cleanDictation(example.utterance) : example.renders[target];
    setTerminal(example, text); // the text lands first
    hud(kind === "said" ? "⌥↵" : kind === "send" ? "⌘↵" : "↵", true);
    after(0.16, () => hud(kind === "said" ? "⌥↵" : kind === "send" ? "⌘↵" : "↵", false));
    hideGloss();
    mode = "leaving";
    T.sheetOp.to(0, now, 0.08, EASE.out);
    T.footOp.to(0, now, 0.08, EASE.out);
    toPill(false, 0);
    caption("↵ inserts into the terminal", "then the instrument gets out of the way");
    after(0.26, flash);
    after(0.26 + 0.16, () => leave("drop"));
  }

  function insertSaid() {
    setTerminal(example, M.cleanDictation(example.utterance));
    T.red.to(0, now, 0.12, EASE.out);
    toPill(false, setLabel("Inserted what you said"));
    mode = "leaving";
    after(0.05, flash);
    after(1.0, () => leave("drop"));
  }

  function autoInsert() {
    setTerminal(example, example.renders[example.agent]);
    const n = example.terms.length;
    const w = setLabel(n ? `Inserted · ${n} ${n === 1 ? "term" : "terms"}` : "Inserted");
    toPill(false, w);
    T.breathe.to(0, now, 0.12, EASE.out);
    mode = "leaving";
    after(0.05, flash);
    caption("Review off: it goes straight in", "the pill says what was added");
    after(1.1, () => leave("drop"));
  }

  function leave(how) {
    mode = "leaving";
    hideGloss();
    if (how === "drop") {
      S.instY.to(12, SP.snappy);
      T.instOp.to(0, now, 0.14, EASE.exit);
    } else {
      // esc: scale → 0.9, opacity → 0, 140 ms, ease.exit
      S.instScale.to(0.9, SP.snappy);
      T.instOp.to(0, now, 0.14, EASE.exit);
      T.capOp.to(0, now, 0.14, EASE.exit);
    }
    speech = null;
    after(0.3, () => {
      if (mode === "leaving") mode = "idle";
    });
  }

  function cancel() {
    if (mode === "idle" || mode === "leaving") return;
    if (focusTerm >= 0) return hideGloss();
    hud("esc", true);
    after(0.14, () => hud("esc", false));
    leave("cancel");
  }

  // ---------- prototype aids: key HUD, captions ----------
  const hudKeys = new Map();
  function hud(label, down) {
    if (STILL) return;
    let k = hudKeys.get(label);
    if (!k) {
      const n = el("div", "key", label);
      $("#hud").append(n);
      k = { n, op: tw(0), y: tw(0) };
      hudKeys.set(label, k);
    }
    k.op.to(down ? 1 : 0, now, down ? 0.06 : 0.3, EASE.out, down ? 0 : 0.25);
    k.y.to(down ? 1.5 : 0, now, 0.06, EASE.out);
  }
  const cap = { node: null, op: tw(0) };
  function caption(title, sub) {
    if (!AUTOPLAY) return;
    const c = $("#caption");
    cap.op.to(0, now, 0.12, EASE.out);
    after(0.14, () => {
      c.innerHTML = `${esc(title)}${sub ? `<small>${esc(sub)}</small>` : ""}`;
      cap.op.to(1, now, 0.24, EASE.out);
    });
  }

  // ---------- per-frame ----------
  function feedSpeech() {
    if (!speech) return;
    const e = speech.env;
    const t = now - speech.t0;
    const idx = Math.floor(t * e.hz);
    while (speech.idx < idx) {
      speech.idx++;
      for (let i = BARS; i > 0; i--) ring[i] = ring[i - 1];
      ring[0] = speech.idx >= 0 && speech.idx < e.samples.length ? e.samples[speech.idx] : 0.03;
    }
    while (speech.word < e.words.length && t >= e.wordEnds[speech.word] + 0.18)
      addWord(e.words[speech.word++]);
    speech.frac = t * e.hz - idx;
  }

  function drawMeter() {
    const op = T.meterOp.sample(now);
    css(meter, "opacity", String(op));
    if (op <= 0.001) return;
    mctx.setTransform(DPR, 0, 0, DPR, 0, 0);
    mctx.clearRect(0, 0, 92, 24);
    const frac = speech?.frac ?? 0;
    const cy = 12;
    const pointX = S.px.value - S.meterX.value;
    let avg = 0;
    for (let i = 0; i < BARS; i++) avg += ring[i] / BARS;
    for (let i = 0; i < BARS; i++) {
      const e = 1 - (0.82 * i) / (BARS - 1);
      const a = (METER_H / 2) * e;
      const lvl = reduce ? 1 : lerp(ring[i + 1] ?? 0, ring[i], 1 - frac);
      const c = conv[i].value;
      const x0 = i * PITCH + BAR_W / 2;
      const x = lerp(x0, pointX, clamp(c));
      // Silence draws only the two arms (the mark, dotted); a bar shows once there is sound.
      const raw = 2 * a * lvl;
      const h = (raw < 1.6 ? 0 : Math.max(2, raw)) * (1 - clamp(c));
      const alpha = (reduce ? 0.35 + 0.65 * Math.min(1, avg * 1.6) : 1) * (1 - clamp(c) * 0.6);
      // the hairpin outline: two dots per bar on the arms, visible where the bar is short of the envelope
      if (h / 2 < a - 1.5 && c < 0.98) {
        mctx.fillStyle = `rgba(255,255,255,${0.3 * (1 - clamp(c))})`;
        const ay = (a - 1) * (1 - clamp(c));
        for (const yy of [cy - ay, cy + ay]) {
          mctx.beginPath();
          mctx.arc(x, yy, 1, 0, Math.PI * 2);
          mctx.fill();
        }
      }
      if (h < 0.4) continue;
      mctx.fillStyle = `rgba(255,255,255,${0.92 * alpha})`;
      mctx.beginPath();
      mctx.roundRect(x - BAR_W / 2, cy - h / 2, BAR_W, h, BAR_W / 2);
      mctx.fill();
    }
  }

  function shakeOffset() {
    const st = now - shake.start;
    return shake.start >= 0 && st < 0.36 ? 4 * Math.sin((2 * Math.PI * st) / 0.18) * (1 - st / 0.36) : 0;
  }

  function render() {
    const w = S.w.value;
    const h = Math.max(0, S.h.value);
    const r = Math.max(0, Math.min(S.r.value, h / 2, w / 2));
    const top = PANEL - h;
    const side = PANEL / 2 - w / 2;
    css(
      hl,
      "clipPath",
      `inset(${top.toFixed(2)}px ${side.toFixed(2)}px 0px ${side.toFixed(2)}px round ${r.toFixed(2)}px)`,
    );
    const i = (v) => (v + 0.5).toFixed(2);
    css(
      surface,
      "clipPath",
      `inset(${i(top)}px ${i(side)}px 0.5px ${i(side)}px round ${Math.max(0, r - 0.5).toFixed(2)}px)`,
    );
    css(
      inst,
      "transform",
      `translate(${(S.shakeX.value + shakeOffset()).toFixed(2)}px, ${S.instY.value.toFixed(2)}px) scale(${Math.max(0, S.instScale.value).toFixed(4)})`,
    );
    css(inst, "opacity", clamp(T.instOp.sample(now)).toFixed(3));

    // meter and point
    place(meter, S.meterX.value, PANEL - PILL_H / 2 - 12);
    drawMeter();
    const breathe = T.breathe.sample(now);
    // compiling: the point breathes 1 ↔ 1.35, 0.9 s period, ease-in-out
    const b = 1 + 0.35 * breathe * (0.5 - 0.5 * Math.cos((2 * Math.PI * now) / 0.9));
    place(point, S.px.value - DOT / 2, S.py.value - DOT / 2, Math.max(0, S.pScale.value) * b);
    const redOp = T.red.sample(now);
    css(red, "opacity", redOp.toFixed(3));
    css(dot, "opacity", (1 - redOp).toFixed(3));
    css(glow, "opacity", T.glow.sample(now).toFixed(3));
    css(glow, "transform", `scale(${(0.6 + 0.6 * T.glow.value).toFixed(3)})`);

    // label spans
    for (let i = labelState.spans.length - 1; i >= 0; i--) {
      const s = labelState.spans[i];
      const op = s.op.sample(now);
      if (s.dead && op <= 0.001 && now > s.op.start + 0.2) {
        s.n.remove();
        labelState.spans.splice(i, 1);
        continue;
      }
      css(s.n, "opacity", op.toFixed(3));
      place(s.n, S.labelX.value, PANEL - PILL_H / 2 - 7 + s.y.sample(now));
    }

    // capsule
    const cw = Math.max(0, S.capW.value);
    const ci = (560 - cw) / 2;
    css(capClip, "clipPath", `inset(0px ${ci.toFixed(2)}px 0px ${ci.toFixed(2)}px round 13px)`);
    css(capsule, "opacity", clamp(T.capOp.sample(now)).toFixed(3));
    css(
      capsule,
      "transform",
      `translate(0px, ${(PANEL - PILL_H - 8 - 26 + S.capY.value).toFixed(2)}px) scale(${S.capScale.value.toFixed(4)})`,
    );
    css(capsule, "transformOrigin", "50% 100%");
    css(words, "transform", `translateX(${S.wordsX.value.toFixed(2)}px)`);
    for (const ws of wordSpans) {
      css(ws.n, "opacity", ws.op.sample(now).toFixed(3));
      css(ws.n, "transform", `translateY(${ws.y.sample(now).toFixed(2)}px)`);
    }

    // sheet
    const sheetOp = T.sheetOp.sample(now);
    css(sheetTop, "opacity", sheetOp.toFixed(3));
    css(sheetTop, "visibility", sheetOp < 0.001 ? "hidden" : "visible");
    place(sheetTop, 0, top);
    place(tabPill, S.tabX.value, 0);
    css(tabPill, "width", `${S.tabW.value.toFixed(2)}px`);
    css(foot, "opacity", T.footOp.sample(now).toFixed(3));
    const main = $(".v-main", foot);
    const alt = $(".v-alt", foot);
    if (main && alt) {
      const m = swapState.main.sample(now);
      const a = swapState.alt.sample(now);
      css(main, "opacity", m.toFixed(3));
      css(main, "transform", `translateY(${((1 - m) * -4).toFixed(2)}px)`);
      css(alt, "opacity", a.toFixed(3));
      css(alt, "transform", `translateY(${((1 - a) * 4).toFixed(2)}px)`);
    }
    for (let i = pages.length - 1; i >= 0; i--) {
      const p = pages[i];
      const op = p.op.sample(now);
      if (p.dead && op <= 0.001) {
        p.node.remove();
        pages.splice(i, 1);
        continue;
      }
      css(p.node, "opacity", op.toFixed(3));
      for (const l of p.lines) {
        place(l.node, l.x, l.y + l.dy.value);
        css(l.node, "opacity", l.op.sample(now).toFixed(3));
        for (const u of l.ul) css(u.node, "transform", `scaleX(${u.sx.sample(now).toFixed(4)})`);
      }
    }

    // question
    const qOp = T.qOp.sample(now);
    css(qsheet, "opacity", qOp.toFixed(3));
    css(qsheet, "visibility", qOp < 0.001 ? "hidden" : "visible");
    place(qsheet, (PANEL - Q_W) / 2, top);
    if (qLayout) {
      place(qLayout.foot, 0, h - FOOT);
      for (const o of qLayout.opts) {
        css(o.n, "opacity", o.op.sample(now).toFixed(3));
        css(o.n, "transform", `translateY(${o.dy.value.toFixed(2)}px)`);
        css(o.bg, "opacity", o.sel.sample(now).toFixed(3));
      }
    }

    // gloss
    const gOp = T.glossOp.sample(now);
    css(gloss, "opacity", gOp.toFixed(3));
    css(gloss, "visibility", gOp < 0.001 ? "hidden" : "visible");
    place(
      gloss,
      Number(gloss.dataset.x ?? 0),
      Number(gloss.dataset.y ?? 0) + S.glossY.value,
      S.glossScale.value,
    );

    // menu bar mark: no point when idle; listening it follows the voice; compiling it breathes
    const live =
      mode === "listening" ? 0.8 + ring[0] * 0.8 : mode === "compiling" || mode === "converging" ? b : 0;
    css(mbPoint, "opacity", live ? "1" : "0");
    css(mbPoint, "transform", `scale(${(live || 1).toFixed(3)})`);

    for (const [, k] of hudKeys) {
      css(k.n, "opacity", k.op.sample(now).toFixed(3));
      css(k.n, "transform", `translateY(${k.y.sample(now).toFixed(2)}px)`);
    }
    const c = $("#caption");
    css(c, "opacity", cap.op.sample(now).toFixed(3));
    css(c, "transform", `translateY(${((1 - cap.op.value) * 6).toFixed(2)}px)`);
  }

  function tick(dt) {
    now += dt;
    timers.sort((a, b) => a.at - b.at);
    while (timers.length && timers[0].at <= now) timers.shift().fn();
    feedSpeech();
    for (const s of springs) s.step(dt);
    render();
  }
  function advance(sec, step = 1 / 120) {
    let left = sec;
    while (left > 1e-9) {
      const d = Math.min(step, left);
      now += d;
      timers.sort((a, b) => a.at - b.at);
      while (timers.length && timers[0].at <= now) timers.shift().fn();
      feedSpeech();
      for (const s of springs) s.step(d);
      left -= d;
    }
    render();
  }

  // ---------- keyboard ----------
  let spaceDown = false;
  addEventListener("keydown", (e) => {
    if (e.repeat) return;
    if (e.code === "Space") {
      e.preventDefault();
      spaceDown = true;
      if (mode === "ready") return;
      return arm();
    }
    if (e.key === "Alt") return setAlt(true);
    if (e.key === "Enter") {
      if (mode === "error") return e.altKey ? insertSaid() : retry();
      return insert(e.altKey ? "said" : e.metaKey ? "send" : "prompt");
    }
    if (e.key === "Tab") {
      e.preventDefault();
      return retarget(e.shiftKey ? -1 : 1);
    }
    if (e.key === "ArrowRight") return mode === "ready" && showGloss(focusTerm + 1);
    if (e.key === "ArrowLeft") return mode === "ready" && showGloss(focusTerm - 1);
    if (e.key === "Escape") return cancel();
    if (/^[1-9]$/.test(e.key)) return answer(Number(e.key));
    const k = e.key.toLowerCase();
    const pick = {
      p: ["pool-hall", "ready"],
      j: ["platformer-jump", "ready"],
      f: ["pool-hall-followup", "ready"],
      a: ["platformer-jump", "auto"],
      q: ["share-question", "question"],
      x: ["pool-hall-followup", "error"],
    }[k];
    if (pick) {
      scenario = { id: pick[0], outcome: pick[1] };
      setTerminal(ex(pick[0]));
      return legendNote();
    }
    if (k === "l") document.documentElement.classList.toggle("light");
    if (k === "m") reduce = !reduce;
    if (k === "h") $("#legend").hidden = !$("#legend").hidden;
  });
  addEventListener("keyup", (e) => {
    if (e.code === "Space" && spaceDown) {
      spaceDown = false;
      release();
    }
    if (e.key === "Alt") setAlt(false);
  });
  // hover a term for 400 ms to see its gloss
  let hoverTimer = null;
  panel.addEventListener("pointerover", (e) => {
    const t = e.target.closest?.(".t");
    if (!t || mode !== "ready") return;
    clearTimeout(hoverTimer);
    hoverTimer = setTimeout(() => showGloss(Number(t.dataset.t)), 400);
  });
  panel.addEventListener("pointerout", (e) => {
    if (e.target.closest?.(".t")) clearTimeout(hoverTimer);
  });
  function legendNote() {
    const names = {
      "pool-hall": "pool hall",
      "platformer-jump": "platformer jump",
      "pool-hall-followup": "follow-up",
      "share-question": "question",
    };
    $("#legend .now").textContent =
      `next: ${names[scenario.id]}${scenario.outcome === "auto" ? " · review off" : scenario.outcome === "error" ? " · model down" : ""}`;
  }

  // ---------- scripts: autoplay tour and frozen states ----------
  const at = (t, fn) => ({ t, fn });
  function tour() {
    const steps = [];
    let t = 0.8;
    const add = (dt, fn) => {
      t += dt;
      steps.push(at(t, fn));
    };
    const talk = (id, outcome, light) => {
      add(0.01, () => {
        document.documentElement.classList.toggle("light", light);
        scenario = { id, outcome };
        setTerminal(ex(id));
      });
      add(0.7, arm);
      const env = M.speechEnvelope(ex(id).utterance, { rate: 1.75 });
      add(env.duration + 0.25, release);
    };
    talk("pool-hall", "ready", false);
    add(4.1, () => retarget(1));
    add(1.3, () => retarget(1));
    add(1.3, () => retarget(-1));
    add(1.1, () => retarget(-1));
    add(1.4, () => {
      caption("→ explains a term", "what it means and the decision it settles");
      showGloss(0);
    });
    add(2.6, () => showGloss(1));
    add(2.4, () => {
      hideGloss();
      hud("⌥", true);
      caption("Hold ⌥ to send what you said instead", "cleaned on this Mac, no model");
      setAlt(true);
    });
    add(2.2, () => {
      hud("⌥", false);
      setAlt(false);
    });
    add(1.2, () => insert("prompt"));
    add(2.4, () => {});
    talk("platformer-jump", "auto", true);
    add(3.6, () => {});
    talk("share-question", "question", true);
    add(3.4, () => {
      hud("2", true);
      after(0.15, () => hud("2", false));
      answer(2);
    });
    add(2.6, () => {});
    talk("pool-hall-followup", "error", false);
    add(2.8, () => {
      hud("↵", true);
      after(0.15, () => hud("↵", false));
      retry();
    });
    add(4.2, () => cancel());
    add(1.4, () => {});
    return { steps, end: t };
  }

  // Frozen frames for the mockups: [example, outcome, freeze time given the release time r, extra step].
  const STILLS = {
    arm: ["pool-hall", "ready", () => 0.16],
    listening: ["pool-hall", "ready", () => 8.35],
    compiling: ["pool-hall", "ready", (r) => r + 1.2],
    ready: ["pool-hall", "ready", (r) => r + 3.6],
    "ready-codex": ["pool-hall", "ready", (r) => r + 4.2, (r) => after(r + 3, () => retarget(1))],
    "alt-held": ["pool-hall", "ready", (r) => r + 4, (r) => after(r + 3, () => setAlt(true))],
    gloss: ["pool-hall", "ready", (r) => r + 3.8, (r) => after(r + 3, () => showGloss(0))],
    question: ["share-question", "question", (r) => r + 2.4],
    error: ["pool-hall-followup", "error", (r) => r + 2.4],
    inserted: ["platformer-jump", "auto", (r) => r + 2.71],
    long: ["pool-hall", "ready", (r) => r + 3.6],
  };
  function still(id) {
    const [exId, outcome, freeze, extra] = STILLS[id];
    startTalk(exId, outcome);
    const r = releaseAfter(exId);
    if (extra) extra(r).keep = true;
    return freeze(r);
  }
  function startTalk(id, outcome) {
    scenario = { id, outcome };
    arm();
  }
  function releaseAfter(id) {
    const env = M.speechEnvelope(ex(id).utterance, { rate: 1.75 });
    const r = env.duration + 0.25;
    after(r, release).keep = true;
    return r;
  }

  // ---------- boot ----------
  function fit() {
    const s = Math.min(innerWidth / SCREEN_W, innerHeight / SCREEN_H, 1);
    screen.style.transform = s < 1 ? `scale(${s})` : "";
  }
  async function boot() {
    screen.style.width = `${SCREEN_W}px`;
    screen.style.height = `${SCREEN_H}px`;
    panel.style.left = `${(SCREEN_W - PANEL) / 2}px`;
    if (SCREEN_W < 1440) {
      term.style.left = "60px";
      term.style.width = `${SCREEN_W - 120}px`;
      term.style.height = `${SCREEN_H - 150}px`;
    }
    if (q.get("theme") === "light") document.documentElement.classList.add("light");
    if (AUTOPLAY) document.documentElement.classList.add("autoplay");
    if (STILL) document.documentElement.classList.add("still");
    await document.fonts.ready;
    await Promise.all(
      ["400 12.5px 'Spline Sans Mono'", "500 17px 'Host Grotesk'", "400 13px 'SF Stand-in'"].map((f) =>
        document.fonts.load(f),
      ),
    );
    setTerminal(example);
    legendNote();
    render();
    fit();
    addEventListener("resize", fit);
    if (STILL) {
      const end = still(STILL);
      advance(end);
      globalThis.__ready = true;
      return;
    }
    if (AUTOPLAY) {
      const { steps, end } = tour();
      for (const s of steps) after(s.t, s.fn).keep = true;
      globalThis.__tourEnd = end;
    }
    globalThis.__advance = (ms) => advance(ms / 1000);
    globalThis.__ready = true;
    if (CAPTURE) return;
    let last = performance.now();
    const frame = (t) => {
      const dt = Math.min(1 / 30, (t - last) / 1000);
      last = t;
      tick(dt);
      requestAnimationFrame(frame);
    };
    requestAnimationFrame(frame);
  }
  boot();
})();
