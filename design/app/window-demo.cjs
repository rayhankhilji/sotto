// Records motion/window-v3.mp4: the v3.2 main window in motion. Home's stats count up, a set-up check draws itself,
// History's cards stagger in under a sticky day header, a filter's highlight slides and the list follows, a prompt
// card springs open in place (the container owns clip, shadow and stroke; content fades in only once the card is
// larger than it), its term chips pop, switching agent flips the brand mark, the sidebar selection moves like a
// liquid, and the settings sheet opens over the bloom. The page is the mockup HTML from window.cjs with a small
// script on one clock; this file steps that clock 1/60 s at a time and screenshots each frame, like
// prototype/record.cjs, so the video is frame-exact. Springs and durations are the tokens'.
//   NODE_PATH=$(npm root -g) node design/app/window-demo.cjs [out.mp4] [--theme=dark|light] [--crf=n] [--stills=t,…]
const { chromium } = require("playwright");
const { execFileSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const W = require("./window.cjs");

const args = process.argv.slice(2);
const flag = (name, fallback) => {
  const a = args.find((x) => x.startsWith(`--${name}=`));
  return a ? a.slice(name.length + 3) : fallback;
};
const out = args.find((a) => !a.startsWith("--")) ?? path.join(__dirname, "motion/window-v3.mp4");
const theme = flag("theme", "dark");
const FPS = 60;
const ROOT = path.join(__dirname, "../..");
const tokens = JSON.parse(fs.readFileSync(path.join(ROOT, "design/explorations/v3/tokens-v3.json"), "utf8"));
const DUR = Object.fromEntries(
  Object.entries(tokens.duration)
    .filter(([k]) => !k.startsWith("$"))
    .map(([k, v]) => [k, v.$value.value / 1000]),
);

// the scrolled content of a rendered window
const inner = (html) => {
  const at = html.indexOf('<div class="scroll"');
  const start = html.indexOf(">", at) + 1;
  return html.slice(start, html.lastIndexOf("</div>", html.lastIndexOf("</main>")));
};
const pages = {
  home: inner(W.home({ open: "" })),
  agents: inner(W.agents()),
  lexicon: inner(W.lexicon()),
  shortcuts: inner(W.shortcuts()),
};
const poolHall = W.HISTORY.find((h) => h.id === "pool-hall");
const openClaude = W.historyEntry(poolHall, "pool-hall");
const openCodex = W.historyEntry(poolHall, "pool-hall", "codex");
let frame = W.win("home", "", { height: 760 });
frame = frame.replace(
  /<div class="scroll"[^>]*><\/div>/,
  `${Object.entries(pages)
    .map(([k, v]) => `<div class="scroll page" id="pg-${k}">${v}</div>`)
    .join(
      "",
    )}<div class="stickyday" id="sticky" style="opacity:0"><div class="day"><span>Today</span><i></i><span class="dn">5</span></div></div>`,
);
const sheetG = W.settings("general");
const sheetD = W.settings("dictation");
const dictBody = sheetD.slice(
  sheetD.indexOf('<div class="sscroll">') + 21,
  sheetD.lastIndexOf("</div></div>"),
);

const CSS = `
#stage{position:relative;width:1440px;height:900px;background:var(--desk);overflow:hidden}
#stage .win{position:absolute;left:180px;top:66px}
.panel>.scroll.page{position:absolute;left:0;top:0;width:100%;will-change:transform,opacity}
.nav.on{background:transparent}
.navhl{position:absolute;left:0;right:0;top:0;height:34px;border-radius:9px;background:var(--window-selection);will-change:transform}
.side nav,.snav nav{position:relative}
.nav{position:relative}
.filters{position:relative}
.fchip{position:relative;z-index:1;transition:none}
.fchip.on{background:transparent}
.fhl{position:absolute;left:0;top:0;height:28px;border-radius:14px;background:var(--window-primary);will-change:transform,width}
.ring{position:absolute;inset:0;border-radius:16px;box-shadow:inset 0 0 0 1px rgb(255 255 255 / .14);pointer-events:none}
.step{position:relative}
.xcard{position:relative;border-radius:16px;background:var(--window-card);box-shadow:var(--raised);overflow:hidden;will-change:height}
.xcard>.hcard{position:absolute;left:0;right:0;top:0;margin:0;background:none!important;box-shadow:none!important}
.entries>.hline{overflow:hidden}
.flipbox{display:inline-flex;will-change:transform}
.ahead .aura{transition:none}
.ahead .aura.b{opacity:0}
.sheetwrap{position:absolute;inset:0;pointer-events:none}
.sbody{position:relative}
.sscroll.alt{position:absolute;left:14px;right:30px;top:74px}
.shead h2 span{position:absolute}
#cursor{position:absolute;left:0;top:0;width:22px;height:22px;will-change:transform;z-index:10;filter:drop-shadow(0 1px 2px rgb(0 0 0 / .5))}
`;

const data = fs.readFileSync(path.join(__dirname, "prototype/data.generated.js"), "utf8");
const motion = fs.readFileSync(path.join(__dirname, "prototype/motion.js"), "utf8");

const demo = `
(() => {
  const M = globalThis.SottoMotion;
  const SP = globalThis.SOTTO_DATA.springs;
  const DUR = ${JSON.stringify(DUR)};
  const $ = (s, r = document) => r.querySelector(s);
  const $$ = (s, r = document) => [...r.querySelectorAll(s)];
  const html = (s) => { const t = document.createElement("template"); t.innerHTML = s.trim(); return t.content.firstElementChild; };
  const stage = $("#stage");
  const win = $(".win");
  const springs = [];
  const sp = (v, p = SP.morph) => { const s = new M.Spring(v, p); springs.push(s); return s; };
  const tweens = [];
  // a fade: value from a to b over d seconds, ease-out cubic
  function tween(set, a, b, d, delay = 0, ease = (k) => 1 - (1 - k) ** 3) { tweens.push({ set, a, b, d, t0: now + delay, ease }); }
  let now = 0;
  const tasks = [];
  const at = (t, fn) => tasks.push({ t, fn });
  const rel = (el) => { const r = el.getBoundingClientRect(), s = stage.getBoundingClientRect(); return { x: r.left - s.left, y: r.top - s.top, w: r.width, h: r.height }; };
  const OUT = 0.09;

  // ---- pages ----
  const page = {};
  for (const k of ["home", "agents", "lexicon", "shortcuts"]) {
    const el = $("#pg-" + k);
    page[k] = { el, o: k === "home" ? 1 : 0, y: sp(0) };
  }
  let current = "home";
  function go(k) {
    if (k === current) return;
    const from = page[current], to = page[k];
    tween((v) => { from.o = v; }, from.o, 0, 0.1);
    tween((v) => { to.o = v; }, to.o, 1, 0.16, 0.03);
    current = k;
    moveHl(["home", "agents", "lexicon", "shortcuts"].indexOf(k));
  }
  const homeEl = page.home.el;

  // ---- liquid selection: the leading edge springs ahead, the tail catches up ----
  function liquid(box, els, horizontal = false) {
    const hl = document.createElement("div"); hl.className = horizontal ? "fhl" : "navhl"; box.prepend(hl);
    const pos = (el) => horizontal ? [el.offsetLeft, el.offsetLeft + el.offsetWidth] : [el.offsetTop, el.offsetTop + el.offsetHeight];
    const [a0, b0] = pos(els.find((e) => e.classList.contains("on")) || els[0]);
    const lead = { response: SP.liquid.response * 0.62, dampingFraction: SP.liquid.dampingFraction };
    const a = sp(a0, SP.liquid), b = sp(b0, SP.liquid);
    return {
      move(i) {
        const [na, nb] = pos(els[i]);
        const down = na > a.target;
        a.to(na, down ? SP.liquid : lead); b.to(nb, down ? lead : SP.liquid);
        els.forEach((n, j) => n.classList.toggle("on", j === i));
      },
      render() {
        if (horizontal) { hl.style.transform = "translateX(" + a.value.toFixed(2) + "px)"; hl.style.width = (b.value - a.value).toFixed(2) + "px"; }
        else { hl.style.transform = "translateY(" + a.value.toFixed(2) + "px)"; hl.style.height = (b.value - a.value).toFixed(2) + "px"; }
      },
    };
  }
  const navEls = $$(".side .nav");
  const side = liquid($(".side nav"), navEls);
  const moveHl = (i) => side.move(i);

  // ---- count-up stats (once per launch; skipped under Reduce Motion) ----
  const stats = $$(".sn", homeEl).map((el) => ({ el, n: +el.dataset.n, v: 0 }));
  for (const s of stats) s.el.textContent = "0";
  function countUp() { stats.forEach((s, i) => tween((v) => { s.v = v; }, 0, s.n, DUR.countUp, i * 0.04)); }

  // ---- set-up: a check draws itself, Next moves on ----
  const steps = $$(".step", homeEl);
  const ring4 = document.createElement("i"); ring4.className = "ring"; ring4.style.opacity = 0; steps[3].append(ring4);
  const done = $(".bh .muted", homeEl);
  const checks = [];
  function tick() {
    const s3 = steps[2];
    const chip = $(".nextdot", s3);
    tween((v) => { chip.style.opacity = v; chip.style.transform = "scale(" + (0.9 + 0.1 * v) + ")"; }, 1, 0, 0.12);
    const t = document.createElement("span"); t.className = "tick";
    t.innerHTML = $(".tick", steps[0]).innerHTML; t.style.position = "absolute"; t.style.right = "16px"; t.style.top = "14px";
    s3.append(t);
    const scale = sp(0.4, SP.pop); scale.to(1);
    const path = $("path", t); path.style.strokeDashoffset = 1;
    checks.push({ t, scale });
    at(now + 0.08, () => tween((v) => { path.style.strokeDashoffset = v; }, 1, 0, DUR.checkDraw, 0, (k) => 1 - (1 - k) ** 2.4));
    // the aura stays with the card being set up: it moves to step 4
    const aura3 = $(".aura", s3);
    tween((v) => { aura3.style.opacity = v; }, 1, 0, 0.32);
    at(now + 0.1, () => { s3.classList.remove("next"); s3.classList.add("done"); });
    at(now + 0.34, () => { s3.classList.remove("feature"); aura3.remove(); });
    const s4 = steps[3];
    s4.classList.add("feature");
    const a4 = aura3.cloneNode(); a4.style.opacity = 0; s4.prepend(a4);
    tween((v) => { a4.style.opacity = v; }, 0, 1, 0.32, 0.12);
    const n = document.createElement("span"); n.className = "nextdot"; n.textContent = "Next"; n.style.opacity = 0;
    $(".sh", s4).append(n);
    tween((v) => { n.style.opacity = v; }, 0, 1, 0.18, 0.2);
    tween((v) => { done.style.opacity = v; }, 1, 0, 0.1);
    at(now + 0.1, () => { done.textContent = "3 of 4 done"; tween((v) => { done.style.opacity = v; }, 0, 1, 0.16); });
  }

  // ---- History: sticky day header, staggered cards ----
  const entries = $$(".entries > *", homeEl);
  const firstDay = $(".hist .day", homeEl);
  const sticky = $("#sticky");
  const enter = entries.map((el) => ({ el, o: 1, y: 0 }));
  function stagger() {
    enter.forEach((c, i) => {
      c.o = 0; c.y = 12;
      tween((v) => { c.o = v; c.y = 12 * (1 - v); }, 0, 1, 0.36, 0.05 + i * DUR.cardStagger);
    });
  }

  // ---- filters: a liquid highlight; dictation rows fold away and come back ----
  const fchips = $$(".fchip", homeEl);
  const filt = liquid($(".filters", homeEl), fchips, true);
  const lines = entries.filter((e) => e.classList.contains("hline")).map((el) => ({ el, h: sp(el.offsetHeight, SP.morph), full: el.offsetHeight, o: 1 }));
  function filter(i) {
    filt.move(i);
    const hide = i === 1;
    for (const l of lines) {
      if (hide) { tween((v) => { l.o = v; }, l.o, 0, OUT); at(now + OUT * 0.6, () => l.h.to(0)); }
      else { l.h.to(l.full); tween((v) => { l.o = v; }, l.o, 1, 0.2, 0.1); }
    }
  }

  // ---- a prompt card springs open in place ----
  const colCard = $('.hcard[data-id="pool-hall"]', homeEl);
  const xcard = document.createElement("div"); xcard.className = "xcard";
  colCard.parentNode.insertBefore(xcard, colCard);
  const openEl = html(${JSON.stringify(openClaude)});
  const codexEl = html(${JSON.stringify(openCodex)});
  xcard.append(colCard, openEl);
  colCard.style.position = "static";
  const hA = colCard.offsetHeight; colCard.style.position = "";
  const hB = openEl.offsetHeight;
  const card = { h: sp(hA, SP.morph), col: 1, head: 0, body: 0 };
  const head = $(".ahead", openEl), bodyParts = [...$(".hcb", openEl).children];
  const chips = $$(".hchips .tchip", openEl).map((el) => ({ el, s: null }));
  for (const c of chips) { c.el.style.display = "inline-flex"; c.el.style.transform = "scale(0.6)"; c.el.style.opacity = 0; }
  openEl.style.visibility = "hidden";
  function expand() {
    // content leaves first, then the container grows; content arrives once the card is larger than it
    tween((v) => { card.col = v; }, 1, 0, OUT);
    at(now + OUT, () => {
      openEl.style.visibility = "visible";
      card.h.to(hB);
      card.arriving = true;
      // follow the card down so its actions come into view
      const top = xcard.getBoundingClientRect().top - homeEl.getBoundingClientRect().top;
      page.home.y.to(Math.max(page.home.y.target, top + hB - 650), { response: 0.7, dampingFraction: 1 });
    });
  }
  function arrive() {
    tween((v) => { card.head = v; }, 0, 1, 0.24);
    bodyParts.forEach((n, i) => tween((v) => { n.style.opacity = v; n.style.filter = v < 1 ? "blur(" + (4 * (1 - v)).toFixed(2) + "px)" : "none"; }, 0, 1, 0.3, 0.06 + i * 0.024));
    chips.forEach((c, i) => at(now + 0.26 + i * 0.06, () => { c.s = sp(0.6, SP.pop); c.s.to(1); tween((v) => { c.el.style.opacity = v; }, 0, 1, 0.12); }));
  }
  for (const n of bodyParts) n.style.opacity = 0;

  // ---- switching agent flips the brand mark; the tint, aura and prompt follow ----
  const chip = $(".ahead .achip", openEl);
  const flip = { r: sp(0, { response: 0.26, dampingFraction: 0.86 }), swapped: false };
  const markBox = document.createElement("span"); markBox.className = "flipbox";
  markBox.append(chip.firstElementChild); chip.prepend(markBox);
  const codexMark = $(".ahead .achip", codexEl).firstElementChild;
  const codexAura = $(".ahead .aura", codexEl); codexAura.classList.add("b"); head.insertBefore(codexAura, head.firstChild.nextSibling);
  const promptA = $(".hp.full", openEl), promptB = $(".hp.full", codexEl);
  const metaA = $(".hmeta", openEl), metaB = $(".hmeta", codexEl);
  const tabs = $$(".tabs span", openEl);
  function switchAgent() {
    tabs.forEach((t, i) => t.classList.toggle("on", i === 1));
    flip.r.to(180);
    tween((v) => { codexAura.style.opacity = v; }, 0, 1, 0.36);
    tween((v) => { promptA.style.opacity = v; metaA.style.opacity = v; }, 1, 0, OUT);
    at(now + OUT, () => {
      promptA.innerHTML = promptB.innerHTML; metaA.innerHTML = metaB.innerHTML;
      card.h.to(openEl.offsetHeight);
      tween((v) => { promptA.style.opacity = v; metaA.style.opacity = v; }, 0, 1, 0.22, 0.04);
    });
  }

  // ---- settings sheet ----
  const wrap = document.createElement("div"); wrap.className = "sheetwrap"; wrap.innerHTML = ${JSON.stringify(sheetG)};
  win.append(wrap);
  const scrim = $(".scrim", wrap), sheet = $(".sheet", wrap);
  const alt = document.createElement("div"); alt.className = "sscroll alt"; alt.innerHTML = ${JSON.stringify(dictBody)};
  $(".sbody", sheet).append(alt); alt.style.opacity = 0;
  const main = $(".sscroll:not(.alt)", sheet);
  const h2 = $(".shead h2", sheet);
  h2.innerHTML = '<span class="a">General</span><span class="b" style="opacity:0">Dictation</span>&nbsp;';
  const sNavEls = $$(".nav", $(".snav nav", sheet));
  const sNav = liquid($(".snav nav", sheet), sNavEls);
  const sh = { o: sp(0, SP.morph), y: sp(12, SP.morph), s: 0 };
  const bar = $(".bar i", alt), dlText = $(".dl span", alt);
  let mb = 372, dl = false;
  function openSheet() { sh.o.to(1); sh.y.to(0); tween((v) => { sh.s = v; }, 0, 1, 0.22); }
  function closeSheet() { sh.o.to(0, SP.settle); sh.y.to(8, SP.settle); tween((v) => { sh.s = v; }, 1, 0, 0.18); }
  function pane() {
    sNav.move(1);
    tween((v) => { main.style.opacity = v; $(".a", h2).style.opacity = v; }, 1, 0, 0.12);
    tween((v) => { alt.style.opacity = v; $(".b", h2).style.opacity = v; }, 0, 1, 0.12, 0.04);
    dl = true;
  }

  // ---- the bloom drifts on its 40 s loop and parallaxes with scroll ----
  const bloomEl = $(".panel > .bloom");
  const bloomBase = parseFloat(getComputedStyle(bloomEl).opacity);

  // ---- pointer ----
  const cur = document.createElement("div"); cur.id = "cursor";
  cur.innerHTML = '<svg viewBox="0 0 22 22" width="22" height="22"><path d="M5 2.5v15.2l3.8-3.6 2.6 6 2.7-1.2-2.6-5.9h5.3z" fill="#000" stroke="#fff" stroke-width="1.3" stroke-linejoin="round"/></svg>';
  stage.append(cur);
  const PT = { response: 0.55, dampingFraction: 1 };
  const cx = sp(1040, PT), cy = sp(620, PT), press = sp(1, SP.settle);
  function point(el, dx = 0.5, dy = 0.5) { const r = rel(el); cx.to(r.x + r.w * dx); cy.to(r.y + r.h * dy); }
  function click() { press.snap(0.86); press.to(1); }
  const SCROLL = firstDay.offsetTop - 120;

  // ---- timeline ----
  at(0.25, countUp);
  at(1.0, () => point(steps[2], 0.5, 0.55));
  at(1.75, click); at(1.8, tick);
  at(3.0, () => { cx.to(1060); cy.to(660); });
  at(3.2, () => { page.home.y.to(SCROLL); stagger(); });
  at(4.4, () => point(fchips[1], 0.5));
  at(5.0, click); at(5.05, () => filter(1));
  at(6.3, () => point(fchips[0], 0.5));
  at(6.85, click); at(6.9, () => filter(0));
  at(7.9, () => point($(".hp1", colCard), 0.3, 0.5));
  at(8.5, click); at(8.55, expand);
  at(10.4, () => point(tabs[1], 0.5));
  at(11.0, click); at(11.05, switchAgent);
  at(12.8, () => point(navEls[1], 0.3)); at(13.35, click); at(13.4, () => go("agents"));
  at(14.4, () => point(navEls[2], 0.3)); at(14.85, click); at(14.9, () => go("lexicon"));
  at(15.9, () => point(navEls[3], 0.3)); at(16.35, click); at(16.4, () => go("shortcuts"));
  at(17.4, () => point(navEls[0], 0.3)); at(17.85, click); at(17.9, () => { go("home"); page.home.y.to(0); });
  at(19.0, () => point($(".acct .gear"))); at(19.55, click); at(19.6, openSheet);
  at(20.8, () => point(sNavEls[1], 0.3)); at(21.35, click); at(21.4, pane);
  at(23.2, () => point($(".shead .x", sheet))); at(23.75, click); at(23.8, closeSheet);
  globalThis.__end = 25.0;

  function render() {
    for (const k in page) {
      const p = page[k];
      p.el.style.opacity = p.o.toFixed(3);
      p.el.style.transform = "translateY(" + (-p.y.value).toFixed(2) + "px)";
      p.el.style.visibility = p.o > 0.001 ? "visible" : "hidden";
    }
    side.render(); filt.render(); sNav.render();
    for (const s of stats) s.el.textContent = String(Math.round(s.v));
    for (const c of checks) c.t.style.transform = "scale(" + c.scale.value.toFixed(3) + ")";
    // sticky day header: pinned once the first day header scrolls under the top
    const y = page.home.y.value;
    const pinned = current === "home" && y > firstDay.offsetTop - 14 ? 1 : 0;
    sticky.style.opacity = pinned * page.home.o;
    firstDay.style.visibility = pinned ? "hidden" : "visible";
    for (const c of enter) { c.el.style.opacity = c.o.toFixed(3); c.el.style.transform = c.y > 0.01 ? "translateY(" + c.y.toFixed(2) + "px)" : ""; }
    for (const l of lines) { l.el.style.height = Math.max(0, l.h.value).toFixed(2) + "px"; l.el.style.opacity = Math.min(l.o, enterOpacity(l.el)).toFixed(3); }
    // the card: container height; collapsed content out, then the header, then the body
    const h = card.h.value;
    xcard.style.height = h.toFixed(2) + "px";
    colCard.style.opacity = card.col.toFixed(3);
    if (card.arriving && h >= hA + (hB - hA) * 0.3) { card.arriving = false; arrive(); }
    head.style.opacity = card.head.toFixed(3);
    for (const c of chips) if (c.s) c.el.style.transform = "scale(" + c.s.value.toFixed(3) + ")";
    // the flip: the mark turns edge-on, swaps, and turns back
    const r = flip.r.value;
    if (r > 90 && !flip.swapped) { flip.swapped = true; markBox.replaceChildren(codexMark); chip.lastElementChild.textContent = "Codex"; }
    markBox.style.transform = "perspective(60px) rotateY(" + (r > 90 ? r - 180 : r).toFixed(2) + "deg)";
    scrim.style.opacity = sh.s.toFixed(3);
    sheet.style.opacity = Math.min(1, Math.max(0, sh.o.value)).toFixed(3);
    sheet.style.transform = "translateX(-50%) translateY(" + sh.y.value.toFixed(2) + "px) scale(" + (0.985 + 0.015 * Math.min(1, sh.o.value)).toFixed(4) + ")";
    wrap.style.visibility = sh.s > 0.001 || sh.o.value > 0.001 ? "visible" : "hidden";
    if (dl) { bar.style.width = (mb / 600 * 100).toFixed(2) + "%"; dlText.textContent = "Downloading · " + Math.round(mb) + " of 600 MB"; }
    const drift = Math.sin((now / 40) * 2 * Math.PI);
    bloomEl.style.opacity = (bloomBase * page.home.o).toFixed(4);
    bloomEl.style.transform = "translate(" + (drift * 22).toFixed(2) + "px," + (Math.cos((now / 40) * 2 * Math.PI) * 10 - y * 0.25).toFixed(2) + "px)";
    cur.style.transform = "translate(" + (cx.value - 5).toFixed(2) + "px," + (cy.value - 2.5).toFixed(2) + "px) scale(" + press.value.toFixed(3) + ")";
  }
  const enterOpacity = (el) => { const c = enter.find((x) => x.el === el); return c ? c.o : 1; };
  globalThis.__advance = (ms) => {
    const dt = ms / 1000;
    now += dt;
    for (const t of tasks) if (!t.done && t.t <= now + 1e-9) { t.done = true; t.fn(); }
    for (const s of springs) s.step(dt);
    for (const w of tweens) { const k = Math.min(1, Math.max(0, (now - w.t0) / w.d)); if (now >= w.t0) w.set(w.a + (w.b - w.a) * w.ease(k)); }
    if (dl) mb = Math.min(600, mb + dt * 38);
    render();
  };
  render();
  globalThis.__ready = true;
})();
`;

(async () => {
  const page0 = `<!doctype html><html data-theme="${theme}"><meta charset="utf-8">
<link rel="stylesheet" href="file://${path.join(ROOT, "design/web/tokens.css")}">
<link rel="stylesheet" href="file://${path.join(__dirname, "screens.css")}">
<style>${CSS}</style><body style="margin:0"><div id="stage">${frame}</div>
<script>${motion}</script><script>${data}</script><script>${demo}</script></body></html>`;
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "sotto-win-"));
  const file = path.join(dir, "demo.html");
  fs.writeFileSync(file, page0);
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 1 });
  page.on("pageerror", (e) => console.error("pageerror:", e.message));
  await page.goto(`file://${file}`);
  await page.evaluate(() => document.fonts.ready);
  await page.waitForFunction(() => globalThis.__ready === true, null, { timeout: 10000 });
  const end = await page.evaluate(() => globalThis.__end);
  const stills = flag("stills", "");
  if (stills) {
    // --stills=1.0,4.9,… writes PNGs for review instead of a video
    let t = 0;
    for (const s of stills.split(",").map(Number)) {
      while (t < s - 1e-6) {
        await page.evaluate((ms) => globalThis.__advance(ms), 1000 / FPS);
        t += 1 / FPS;
      }
      await page.screenshot({ path: `${out.replace(/\.mp4$/, "")}-${s}.png` });
    }
    await browser.close();
    return;
  }
  const n = Math.round(end * FPS);
  for (let i = 0; i < n; i++) {
    await page.screenshot({ path: path.join(dir, `f${String(i).padStart(5, "0")}.png`) });
    await page.evaluate((ms) => globalThis.__advance(ms), 1000 / FPS);
  }
  await browser.close();
  execFileSync("ffmpeg", [
    "-v",
    "error",
    "-y",
    "-framerate",
    String(FPS),
    "-i",
    path.join(dir, "f%05d.png"),
    "-c:v",
    "libx264",
    "-pix_fmt",
    "yuv420p",
    "-crf",
    flag("crf", "22"),
    "-preset",
    "slow",
    "-movflags",
    "+faststart",
    out,
  ]);
  fs.rmSync(dir, { recursive: true, force: true });
  console.log(`wrote ${out} (${(fs.statSync(out).size / 1e6).toFixed(2)} MB)`);
})();
