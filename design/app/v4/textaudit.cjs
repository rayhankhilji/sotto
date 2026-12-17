// Text audit for the v4 mockups: renders every screen and reports broken text, so "line up all broken text" is a
// check, not a look. It flags
//   wrap    a single-line role (titles, row labels, buttons, chips, nav) that takes two lines
//   orphan  a paragraph whose last line is one word
//   clip    text cut by the window, panel, sheet or card edge (partly visible), outside a scroll-edge fade
//   base    a stat whose unit doesn't sit on its number's baseline
// Run: node design/app/v4/textaudit.cjs [--only name]   (exit 1 on any finding)
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { chromium } = require("playwright");
const { SCREENS: WINDOW, page } = require("./mockups.cjs");
const { SCREENS: ONBOARDING } = require("./onboarding.cjs");

const SCREENS = { ...WINDOW, ...ONBOARDING };

const SINGLE = [
  ".task .t-title",
  ".task .t-meta",
  ".toggle .t-body",
  ".toggle .t-label",
  ".rows .r .t-body",
  ".rows .r .t-label",
  ".nav a span",
  ".sheet nav a",
  ".overlay .top .t-label",
  ".detected .r .t-body",
  ".btn",
  ".chip",
  ".seg > span",
  ".select",
  ".stat .t-label",
  ".section-head h2",
  ".page-head .sub",
  ".agent .who .t-title",
  ".agent .who .t-label",
  ".srow .t-body",
  ".srow .t-meta",
  ".meter .t-label",
  ".meter .reset",
  ".limit .t-title",
  ".chead .t-meta",
  ".limit-pill",
  ".mitem .t-body",
  ".mhead .t-meta",
  ".ob:not(.two) .title",
  ".ob .prog .t-caption",
  ".schip",
  ".ob .who .t-title",
  ".ob .who .t-meta",
  ".ob .mline",
  ".ob .hrow",
  ".ob .mrow .t-title",
  ".ob .mrow .t-meta",
  ".ob .mrow .more > .t-meta",
  ".ob .drow > *",
  ".ob .well2 .top",
  ".ob .ex .k",
  ".ob .ex .p div",
  ".ob .foot .note",
  ".ob-desk .helper .t-title",
  ".ob-desk .helper .t-meta",
];
// fixed boxes whose text must fit (onboarding bands): content taller or wider than the box is a finding
const FIT = ".ob .title, .ob .lede, .ob .stage, .ob .stage .card, .ob .foot";
const PARAS = "p, .t-body, .t-label, .said, li";

async function audit(browser, name, mode, body) {
  const p = await browser.newPage({ viewport: { width: 1400, height: 1000 }, deviceScaleFactor: 2 });
  const tmp = path.join(os.tmpdir(), `sotto-audit-${name}.html`);
  fs.writeFileSync(tmp, page(mode, body));
  await p.goto(`file://${tmp}`, { waitUntil: "load" });
  await p.evaluate(() => document.fonts.ready);
  const found = await p.evaluate(
    ({ SINGLE, PARAS, FIT }) => {
      const out = [];
      const label = (el) => (el.textContent || "").trim().replace(/\s+/g, " ").slice(0, 48);
      // word boxes, grouped into lines by their vertical centre
      function lines(el) {
        const words = [];
        const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
        for (let n = walker.nextNode(); n; n = walker.nextNode()) {
          for (const m of n.textContent.matchAll(/\S+/g)) {
            const r = document.createRange();
            r.setStart(n, m.index);
            r.setEnd(n, m.index + m[0].length);
            const b = r.getBoundingClientRect();
            if (b.width && b.height) words.push({ w: m[0], y: Math.round((b.top + b.bottom) / 2) });
          }
        }
        const rows = [];
        for (const w of words) {
          const row = rows.find((r) => Math.abs(r.y - w.y) < 4);
          if (row) row.words.push(w.w);
          else rows.push({ y: w.y, words: [w.w] });
        }
        return rows.sort((a, b) => a.y - b.y);
      }
      const clamped = (el) => {
        for (let e = el; e; e = e.parentElement) {
          const s = getComputedStyle(e);
          if (s.webkitLineClamp !== "none" || s.textOverflow === "ellipsis") return true;
        }
        return false;
      };
      for (const sel of SINGLE)
        for (const el of document.querySelectorAll(sel))
          if (lines(el).length > 1) out.push(`wrap    ${sel}: "${label(el)}"`);
      for (const el of document.querySelectorAll(PARAS)) {
        if (clamped(el) || el.closest(".prose li") !== el.closest("li")) continue;
        const ls = lines(el);
        if (ls.length > 1 && ls[ls.length - 1].words.length === 1)
          out.push(`orphan  "${label(el)}" ends on "${ls[ls.length - 1].words[0]}"`);
      }
      // clipping: text partly outside its nearest clipping box (overflow hidden), unless it sits under a fade
      const fadeTop = (box) => {
        const f = box.querySelector(":scope > .edge-fade");
        return f ? f.getBoundingClientRect().top : Number.POSITIVE_INFINITY;
      };
      const leaves = [...document.querySelectorAll("body *")].filter((e) =>
        [...e.childNodes].some((n) => n.nodeType === 3 && n.textContent.trim()),
      );
      for (const el of leaves) {
        if (clamped(el)) continue;
        const range = document.createRange();
        range.selectNodeContents(el);
        const r = range.getBoundingClientRect(); // the glyphs' box, not a stretched grid cell
        if (!r.height) continue;
        for (let box = el.parentElement; box; box = box.parentElement) {
          if (getComputedStyle(box).overflow !== "hidden") continue;
          const b = box.getBoundingClientRect();
          if (r.top >= b.bottom || r.left >= b.right) break; // hidden entirely by this box: nothing to read
          const partly =
            (r.top < b.bottom && r.bottom > b.bottom + 1) || (r.left < b.right && r.right > b.right + 1);
          if (partly && r.top < fadeTop(box)) {
            out.push(`clip    "${label(el)}"`);
            break;
          }
        }
      }
      for (const el of document.querySelectorAll(FIT))
        if (el.scrollHeight > el.clientHeight + 1 || el.scrollWidth > el.clientWidth + 1)
          out.push(
            `overflow "${label(el)}" (${el.scrollWidth}x${el.scrollHeight} in ${el.clientWidth}x${el.clientHeight})`,
          );
      // stats: every child of .v on one baseline (an empty inline-block's bottom sits on its baseline)
      for (const v of document.querySelectorAll(".stat .v")) {
        const ys = [...v.children].map((c) => {
          const probe = document.createElement("span");
          probe.style.display = "inline-block";
          c.appendChild(probe);
          const y = probe.getBoundingClientRect().bottom;
          probe.remove();
          return Math.round(y * 2) / 2;
        });
        if (new Set(ys).size > 1) out.push(`base    "${label(v)}": ${ys.join(", ")}`);
      }
      return out;
    },
    { SINGLE, PARAS, FIT },
  );
  await p.close();
  return found;
}

module.exports = { audit };

if (require.main === module) {
  (async () => {
    const only = process.argv.includes("--only") ? process.argv[process.argv.indexOf("--only") + 1] : null;
    const browser = await chromium.launch();
    let n = 0;
    for (const [name, build] of Object.entries(SCREENS)) {
      if (only && !only.split(",").some((o) => name.includes(o))) continue;
      const [mode, body] = build();
      for (const f of await audit(browser, name, mode, body)) {
        console.log(`${name.padEnd(28)} ${f}`);
        n++;
      }
    }
    await browser.close();
    console.log(n ? `${n} finding(s)` : "text audit: clean");
    process.exit(n ? 1 : 0);
  })();
}
