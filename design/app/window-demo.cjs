// Records motion/window-v3.mp4: the v3.1 main window in motion (sidebar navigation, a set-up card ticking, a
// history row expanding, the settings sheet opening and switching pane). The page is the mockup HTML from
// window.cjs with a small script on one clock; this file steps that clock 1/60 s at a time and screenshots each
// frame, like prototype/record.cjs, so the video is frame-exact. Springs are the token springs.
//   NODE_PATH=$(npm root -g) node design/app/window-demo.cjs [out.mp4] [--theme=dark|light] [--crf=n]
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

// the scrolled content of a rendered window
const inner = (html) => {
  const at = html.indexOf('<div class="scroll"');
  const start = html.indexOf(">", at) + 1;
  return html.slice(start, html.lastIndexOf("</div></main>"));
};
const pages = {
  home: inner(W.home({ open: "pool-hall" })),
  agents: inner(W.agents()),
  lexicon: inner(W.lexicon()),
  shortcuts: inner(W.shortcuts()),
};
const collapsed = inner(W.home({ open: "" }));
let frame = W.win("home", "", { height: 760 });
frame = frame.replace(
  /<main class="panel"><div class="scroll"[^>]*><\/div><\/main>/,
  `<main class="panel">${Object.entries(pages)
    .map(([k, v]) => `<div class="scroll page" id="pg-${k}">${v}</div>`)
    .join("")}<div class="scroll page" id="pg-collapsed" style="visibility:hidden">${collapsed}</div></main>`,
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
.page{position:absolute;left:0;top:0;width:100%;will-change:transform,opacity}
.nav.on{background:transparent}
.navhl{position:absolute;left:0;right:0;height:34px;border-radius:9px;background:var(--window-selection);will-change:transform}
.side nav,.snav nav{position:relative}
.nav{position:relative}
.ring{position:absolute;inset:0;border-radius:16px;box-shadow:inset 0 0 0 1.5px var(--window-text-tertiary);pointer-events:none}
.step{position:relative}
.step.next{box-shadow:none}
.xrow{position:relative;overflow:hidden;border-top:1px solid var(--window-line)}
.xrow>.hrow{position:absolute;left:0;right:0;top:0;border-top:0!important}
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
  const $ = (s, r = document) => r.querySelector(s);
  const $$ = (s, r = document) => [...r.querySelectorAll(s)];
  const stage = $("#stage");
  const win = $(".win");
  const springs = [];
  const sp = (v, p = SP.morph) => { const s = new M.Spring(v, p); springs.push(s); return s; };
  const tweens = [];
  // a fade: value from a to b over d seconds, ease-out cubic
  function tween(set, a, b, d, delay = 0) { tweens.push({ set, a, b, d, t0: now + delay }); }
  const ease = (k) => 1 - (1 - k) ** 3;
  let now = 0;
  const tasks = [];
  const at = (t, fn) => tasks.push({ t, fn });
  const rel = (el) => { const r = el.getBoundingClientRect(), s = stage.getBoundingClientRect(); return { x: r.left - s.left, y: r.top - s.top, w: r.width, h: r.height }; };

  // ---- pages ----
  const page = {};
  for (const k of ["home", "agents", "lexicon", "shortcuts"]) {
    const el = $("#pg-" + k);
    page[k] = { el, o: k === "home" ? 1 : 0, y: sp(0) };
    el.style.opacity = page[k].o;
  }
  let current = "home";
  function go(k) {
    if (k === current) return;
    const from = page[current], to = page[k];
    tween((v) => { from.o = v; }, from.o, 0, 0.1);
    tween((v) => { to.o = v; }, to.o, 1, 0.16, 0.03);
    current = k;
    moveHl(navEls[["home", "agents", "lexicon", "shortcuts"].indexOf(k)]);
  }

  // ---- sidebar highlight ----
  const navBox = $(".side nav");
  const navEls = $$(".side .nav");
  const hl = document.createElement("div"); hl.className = "navhl"; navBox.prepend(hl);
  const hlY = sp(navEls[0].offsetTop, SP.morph);
  function moveHl(el) { hlY.to(el.offsetTop); navEls.forEach((n) => n.classList.toggle("on", n === el)); }

  // ---- set up cards ----
  const steps = $$(".step", page.home.el);
  const ring3 = document.createElement("i"); ring3.className = "ring"; steps[2].append(ring3);
  const ring4 = document.createElement("i"); ring4.className = "ring"; ring4.style.opacity = 0; steps[3].append(ring4);
  const st = { r3: 1, r4: 0, title: 0 };
  const done = $(".bh .muted", page.home.el);
  function tick() {
    const chip = $(".nextdot", steps[2]);
    tween((v) => { chip.style.opacity = v; chip.style.transform = "scale(" + (0.9 + 0.1 * v) + ")"; }, 1, 0, 0.14);
    const t = document.createElement("span"); t.className = "tick"; t.innerHTML = $(".tick", steps[0]).innerHTML;
    $(".sh", steps[2]).append(t); t.style.position = "absolute"; t.style.right = "16px";
    const s = sp(0.5, SP.appear); s.to(1); const o = sp(0, SP.appear); o.to(1);
    t._s = s; t._o = o; ticks.push(t);
    tween((v) => { st.r3 = v; }, 1, 0, 0.25);
    tween((v) => { st.r4 = v; }, 0, 1, 0.25, 0.12);
    tween((v) => { st.title = v; }, 0, 1, 0.3);
    const n = document.createElement("span"); n.className = "nextdot"; n.textContent = "Next"; n.style.opacity = 0;
    $(".sh", steps[3]).append(n);
    const no = sp(0, SP.appear); no.to(1); n._o = no; nexts.push(n);
    tween((v) => { done.style.opacity = v; }, 1, 0, 0.1);
    at(now + 0.1, () => { done.textContent = "3 of 4 done"; tween((v) => { done.style.opacity = v; }, 0, 1, 0.16); });
  }
  const ticks = [], nexts = [];
  $(".sh", steps[2]).style.position = "relative";

  // ---- history row ----
  const openRow = $(".hrow.open", page.home.el);
  const colRow = $$(".rows", $("#pg-collapsed"))[0].children[1].cloneNode(true);
  const xrow = document.createElement("div"); xrow.className = "xrow";
  openRow.parentNode.insertBefore(xrow, openRow);
  xrow.append(colRow, openRow);
  colRow.style.position = "static";
  const hA = colRow.offsetHeight; colRow.style.position = "";
  const hB = openRow.offsetHeight;
  const rowH = sp(hA);
  openRow.style.opacity = 0;
  const preview = $(".hp", colRow);
  // the open row's said text replaces the collapsed one in place (same first lines); only the prompt and the
  // actions arrive, so nothing doubles or rewraps
  const openSaid = $(".hs", openRow), colSaid = $(".hs", colRow);
  const arriving = [$(".hp", openRow), $(".hacts", openRow)];
  for (const n of arriving) n.style.opacity = 0;
  function expand() {
    tween((v) => { preview.style.opacity = v; }, 1, 0, 0.1);
    at(now + 0.1, () => {
      openRow.style.opacity = 1;
      colSaid.style.visibility = "hidden";
      rowH.to(hB);
      for (const [i, n] of arriving.entries())
        tween((v) => { n.style.opacity = v; n.style.filter = v < 1 ? "blur(" + (5 * (1 - v)).toFixed(2) + "px)" : "none"; }, 0, 1, 0.32, 0.04 + 0.024 * i);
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
  const sNav = $(".snav nav", sheet), sNavEls = $$(".nav", sNav);
  const shl = document.createElement("div"); shl.className = "navhl"; sNav.prepend(shl);
  const shlY = sp(sNavEls[0].offsetTop);
  const sh = { o: sp(0, SP.morph), y: sp(12, SP.morph), s: 0 };
  scrim.style.opacity = 0; sheet.style.opacity = 0;
  const bar = $(".bar i", alt), dlText = $(".dl span", alt);
  let mb = 372, dl = false;
  function openSheet() { sh.o.to(1); sh.y.to(0); tween((v) => { sh.s = v; }, 0, 1, 0.22); }
  function closeSheet() { sh.o.to(0, SP.settle); sh.y.to(8, SP.settle); tween((v) => { sh.s = v; }, 1, 0, 0.18); }
  function pane() {
    shlY.to(sNavEls[1].offsetTop); sNavEls.forEach((n, i) => n.classList.toggle("on", i === 1));
    tween((v) => { main.style.opacity = v; $(".a", h2).style.opacity = v; }, 1, 0, 0.12);
    tween((v) => { alt.style.opacity = v; $(".b", h2).style.opacity = v; }, 0, 1, 0.12, 0.04);
    dl = true;
  }

  // ---- pointer ----
  const cur = document.createElement("div"); cur.id = "cursor";
  cur.innerHTML = '<svg viewBox="0 0 22 22" width="22" height="22"><path d="M5 2.5v15.2l3.8-3.6 2.6 6 2.7-1.2-2.6-5.9h5.3z" fill="#000" stroke="#fff" stroke-width="1.3" stroke-linejoin="round"/></svg>';
  stage.append(cur);
  const PT = { response: 0.55, dampingFraction: 1 };
  const cx = sp(980, PT), cy = sp(560, PT), press = sp(1, SP.settle);
  function point(el, dx = 0.5, dy = 0.5) { const r = rel(el); cx.to(r.x + r.w * dx); cy.to(r.y + r.h * dy); }
  function click() { press.snap(0.86); press.to(1); }

  // ---- timeline ----
  at(0.5, () => point(steps[2], 0.5, 0.55));
  at(1.25, click); at(1.3, tick);
  at(2.5, () => { cx.to(1000); cy.to(640); });
  at(2.9, () => page.home.y.to(505));
  at(3.9, () => point($(".hs", colRow), 0.4, 0.5));
  at(4.55, click); at(4.6, expand);
  at(6.6, () => point(navEls[1], 0.3)); at(7.15, click); at(7.2, () => go("agents"));
  at(8.3, () => point(navEls[2], 0.3)); at(8.75, click); at(8.8, () => go("lexicon"));
  at(9.9, () => point(navEls[3], 0.3)); at(10.35, click); at(10.4, () => go("shortcuts"));
  at(11.5, () => point(navEls[0], 0.3)); at(11.95, click); at(12.0, () => go("home"));
  at(13.0, () => point($(".acct .gear"))); at(13.55, click); at(13.6, openSheet);
  at(14.8, () => point(sNavEls[1], 0.3)); at(15.35, click); at(15.4, pane);
  at(17.4, () => point($(".shead .x", sheet))); at(17.95, click); at(18.0, closeSheet);
  globalThis.__end = 19.2;

  function render() {
    for (const k in page) {
      const p = page[k];
      p.el.style.opacity = p.o.toFixed(3);
      p.el.style.transform = "translateY(" + (-p.y.value).toFixed(2) + "px)";
      p.el.style.visibility = p.o > 0.001 ? "visible" : "hidden";
    }
    hl.style.transform = "translateY(" + hlY.value.toFixed(2) + "px)";
    shl.style.transform = "translateY(" + shlY.value.toFixed(2) + "px)";
    ring3.style.opacity = st.r3; ring4.style.opacity = st.r4;
    $(".st", steps[2]).style.color = "color-mix(in srgb, var(--window-text-secondary) " + (st.title * 100).toFixed(1) + "%, var(--window-text))";
    for (const t of ticks) { t.style.transform = "scale(" + t._s.value.toFixed(3) + ")"; t.style.opacity = Math.min(1, t._o.value).toFixed(3); }
    for (const n of nexts) n.style.opacity = Math.min(1, n._o.value).toFixed(3);
    xrow.style.height = rowH.value.toFixed(2) + "px";
    scrim.style.opacity = sh.s.toFixed(3);
    sheet.style.opacity = Math.min(1, Math.max(0, sh.o.value)).toFixed(3);
    sheet.style.transform = "translateX(-50%) translateY(" + sh.y.value.toFixed(2) + "px) scale(" + (0.985 + 0.015 * Math.min(1, sh.o.value)).toFixed(4) + ")";
    wrap.style.visibility = sh.s > 0.001 || sh.o.value > 0.001 ? "visible" : "hidden";
    if (dl) { bar.style.width = (mb / 600 * 100).toFixed(2) + "%"; dlText.textContent = "Downloading · " + Math.round(mb) + " of 600 MB"; }
    cur.style.transform = "translate(" + (cx.value - 5).toFixed(2) + "px," + (cy.value - 2.5).toFixed(2) + "px) scale(" + press.value.toFixed(3) + ")";
  }
  globalThis.__advance = (ms) => {
    const dt = ms / 1000;
    now += dt;
    for (const t of tasks) if (!t.done && t.t <= now + 1e-9) { t.done = true; t.fn(); }
    for (const s of springs) s.step(dt);
    for (const w of tweens) { const k = Math.min(1, Math.max(0, (now - w.t0) / w.d)); if (now >= w.t0) w.set(w.a + (w.b - w.a) * ease(k)); }
    if (dl) mb = Math.min(600, mb + dt * 38);
    render();
  };
  render();
  globalThis.__ready = true;
})();
`;

(async () => {
  const html = `<!doctype html><html data-theme="${theme}"><meta charset="utf-8">
<link rel="stylesheet" href="file://${path.join(ROOT, "design/web/tokens.css")}">
<link rel="stylesheet" href="file://${path.join(__dirname, "screens.css")}">
<style>${CSS}</style><body style="margin:0"><div id="stage">${frame}</div>
<script>${motion}</script><script>${data}</script><script>${demo}</script></body></html>`;
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "sotto-win-"));
  const file = path.join(dir, "demo.html");
  fs.writeFileSync(file, html);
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
