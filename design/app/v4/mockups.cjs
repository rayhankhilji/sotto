// Direction v4 mockups (DIRECTION-v4 §10): the window, the settings sheet, onboarding and the overlay card, dark
// and light, rendered at 2x into design/app/png/v4/. Colours, sizes, radii and gaps are token variables only
// (tokens.css, generated from design/tokens.json); lint.ts proves it. Photos are the user's series (design/images).
//   bun design/build.ts && python3 -I design/logo/source/make.py && node design/app/v4/mockups.cjs [--only name]
const fs = require("node:fs");
const path = require("node:path");
const { chromium } = require("playwright");
const { lintCss, lintHtml } = require("./lint.cjs");

const ROOT = path.join(__dirname, "../../..");
const OUT = path.join(ROOT, "design/app/png/v4");
const IMAGES = path.join(ROOT, "design/images");
const esc = (s) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");

// ---------- data: the compiler's real output and the real lexicons ----------
const examples = JSON.parse(fs.readFileSync(path.join(ROOT, "design/examples/examples.json"), "utf8"));
const ex = (id) => examples.find((e) => e.id === id);
const lexicons = fs
  .readdirSync(path.join(ROOT, "lexicons"))
  .filter((f) => f.endsWith(".json") && !f.includes("schema"))
  .map((f) => JSON.parse(fs.readFileSync(path.join(ROOT, "lexicons", f), "utf8")));

// ---------- icons: Sotto's UI set (design/icons/ui), stroke from --stroke-icon ----------
const iconD = {};
function icon(name, size = "icon") {
  iconD[name] ??= [
    ...fs.readFileSync(path.join(ROOT, "design/icons/ui", `${name}.svg`), "utf8").matchAll(/ d="([^"]+)"/g),
  ]
    .map((m) => m[1])
    .join("");
  return `<svg class="ic" viewBox="0 0 20 20" style="width:var(--l-${size});height:var(--l-${size})" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><path style="stroke-width:var(--stroke-icon)" d="${iconD[name]}"/></svg>`;
}

// ---------- the mark and the lockup (design/logo) ----------
const LOGO = JSON.parse(fs.readFileSync(path.join(ROOT, "design/logo/source/marks.json"), "utf8"));
const markInner = () => `<path d="${LOGO.mark.d}" fill="currentColor"/>`;
const mark = (size) => `<svg viewBox="0 0 24 24" style="width:${size};height:${size}">${markInner()}</svg>`;
/** The lockup at a wordmark x-height (a token expression), per the rule in design/logo/source/make.py. Small
 * lockups (the sidebar) use the small cut, whose eyes stay open at that size. */
function lockup(xHeight, small = true) {
  const L = LOGO.lockup;
  const h = `calc(${xHeight} * ${(L.height / L.xHeight).toFixed(4)})`;
  const w = `calc(${xHeight} * ${(L.width / L.xHeight).toFixed(4)})`;
  return `<svg viewBox="0 0 ${L.width} ${L.height}" style="height:${h};width:${w}"><path fill="currentColor" d="${small ? L.markDSmall : L.markD}"/><path fill="currentColor" d="${L.wordD}"/></svg>`;
}

// ---------- app tiles: each company's own app icon, unaltered (design/brand-icons/SOURCE.md) ----------
// In the app the installed app's NSWorkspace icon wins; these files are the bundled fallback. A full-bleed icon is
// clipped to the macOS squircle; a mark that ships without a tile sits on a neutral bg.raised tile, so every app
// reads as the same shape.
const ICONS = {
  "claude-code": { file: "claude.png", fit: "full" },
  codex: { file: "codex.png", fit: "mark" },
  cursor: { file: "cursor.png", fit: "full" },
  "gemini-cli": { file: "gemini.png", fit: "mark" },
  github: { file: "github.png", fit: "full" },
  ghostty: { file: "ghostty.svg", fit: "mark" },
  iterm2: { file: "iterm2.jpg", fit: "full" },
  linear: { file: "linear.png", fit: "full" },
  vscode: { file: "vscode.png", fit: "mark" },
  warp: { file: "warp.png", fit: "full" },
  zed: { file: "zed.png", fit: "mark" },
};
const AGENT = { "claude-code": "Claude Code", codex: "Codex", cursor: "Cursor", "gemini-cli": "Gemini CLI" };
function app(key, size = "s28") {
  const t = ICONS[key];
  return `<span class="app ${size} ${t.fit}"><img alt="" src="file://${path.join(ROOT, "design/brand-icons", t.file)}"></span>`;
}

// ---------- photos: the user's series, with a per-image focal point so horizons survive the crop ----------
const FOCUS = {
  "agent-claude-code": "50% 62%",
  "agent-codex": "50% 58%",
  "agent-cursor": "50% 55%",
  "agent-gemini": "50% 50%",
  "agent-other": "50% 55%",
  plan: "50% 62%",
  "setup-1-first-prompt": "50% 58%",
  "setup-2-model": "50% 62%",
  "setup-3-github": "50% 55%",
  "setup-4-default-agent": "50% 50%",
  "onboard-1-welcome": "50% 60%",
  "onboard-3-accessibility": "50% 62%",
};
// `tx` names the slot's texture (design/treatment/TEXTURES.md §3); textures.js draws it in shoot(), raw shows the painting.
const photo = (name, cls = "", tx = "raw") =>
  `<div class="slot ${cls}"><img src="file://${path.join(IMAGES, `${name}.jpg`)}" data-tx="${tx}" data-image="${name}" style="object-position:${FOCUS[name] ?? "50% 50%"}" alt=""></div>`;

// ---------- the window ----------
const NAV = [
  ["home", "Home"],
  ["agents", "Agents"],
  ["usage", "Usage"],
  ["lexicon", "Lexicon"],
  ["shortcuts", "Shortcuts"],
];
function sidebar(on) {
  return `<aside class="sidebar">
  <div class="lockup">${lockup("var(--l-lockup-xheight)")}</div>
  <nav class="nav">${NAV.map(([k, label]) => `<a class="${k === on ? "on" : ""}">${icon(k)}<span>${label}</span></a>`).join("")}</nav>
  <div class="grow"></div>
  <div class="plan">${photo("plan", "", "dither")}<div class="body">
    <span class="t-title">Sotto Cloud</span>
    <span class="t-label c2">38 of 50 this week</span>
    <div class="progress"><i style="width:76%"></i></div>
    <span class="btn secondary">Use your own model</span>
  </div></div>
  <div class="account"><span class="avatar">RK</span><span class="who"><span class="t-body">Rayhan</span><span class="t-meta c3">Free plan</span></span><span class="icon-btn flat">${icon("general")}</span></div>
</aside>`;
}
const win = (on, content, extra = "") =>
  `<div class="window"><div class="lights"><i></i><i></i><i></i></div>${sidebar(on)}<main class="panel"><div class="scroll">${content}</div><div class="edge-fade"></div></main>${extra}</div>`;

// ---------- Home ----------
function headline() {
  return `<div class="headline"><span class="t-headline">Hold</span><span class="keycap">fn</span><span class="t-headline">to prompt</span>
  <span class="agents">${["claude-code", "codex", "cursor", "gemini-cli"].map((k) => `<span class="tile">${app(k, "stack")}</span>`).join("")}</span>
  <span class="grow"></span>${limitPill()}</div>
  <p class="sub t-label c2">Anywhere else, it types what you say.</p>`;
}
const STATS = [
  ["Prompts written", "214", "prompts"],
  ["Terms added", "96", "terms"],
  ["Words said", "18,402", "words"],
  ["Time saved", "3", "h", "40", "min"],
];
function stats({ empty = false } = {}) {
  return `<div class="card stats">${(empty ? STATS.map(([label]) => [label, "–"]) : STATS)
    .map(
      ([label, ...v]) =>
        `<div class="stat"><span class="t-label c2">${label}</span><span class="v">${v
          .map((x, i) =>
            i % 2 === 0 ? `<span class="t-value">${x}</span>` : `<span class="t-label c2">${x}</span>`,
          )
          .join("")}</span></div>`,
    )
    .join("")}</div>`;
}
// one-line titles and one-line meta, so every card has the same rhythm (v4.1)
const TASKS = [
  ["setup-1-first-prompt", "Talk to an agent", "Hold fn in Claude Code", "done"],
  ["setup-2-model", "Choose a model", "Yours, or Sotto Cloud", "next"],
  ["setup-3-github", "Connect GitHub", "Repo names in prompts", "todo"],
  ["setup-4-default-agent", "Set a default", "Where prompts go first", "todo"],
];
const check = `<svg viewBox="0 0 16 16" style="width:var(--space-12);height:var(--space-12)" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><path style="stroke-width:var(--stroke-focus)" d="M3.5 8.4L6.6 11.4L12.5 5"/></svg>`;
function setup() {
  return `<section class="section"><div class="section-head"><h2>Set up</h2><span class="t-label c2">1 of 4 done</span><span class="btn primary">Choose a model</span></div>
  <div class="well">${TASKS.map(
    ([img, title, meta, state], i) =>
      `<div class="card raised task">${photo(img, "", state === "done" ? "raw" : "dither")}<div class="body"><div class="row"><span class="t-caption c3">0${i + 1}</span><span class="state ${state}">${state === "done" ? check : ""}</span></div><span class="t-title">${title}</span><span class="t-meta c2">${meta}</span></div></div>`,
  ).join("")}</div></section>`;
}
/** A prompt's text with the terms Sotto added underlined in the accent. */
function withTerms(text, terms) {
  let out = esc(text);
  for (const t of terms)
    out = out.replace(new RegExp(`\\b(${t.term})\\b`, "i"), `<span class="term">$1</span>`);
  return out;
}
const firstLine = (s) => s.split("\n")[0];
/** A prompt as the agent receives it: paragraphs, and "- " lines as real list rows with a hanging indent. The text
 * is the compiler's, verbatim; only the markdown markers become structure. */
function prose(text, terms) {
  return `<div class="prose">${text
    .split("\n\n")
    .map((block) => {
      const lines = block.split("\n");
      const items = lines.filter((l) => l.startsWith("- "));
      if (!items.length) return `<p>${withTerms(block, terms)}</p>`;
      const lead = lines
        .filter((l) => !l.startsWith("- "))
        .map((l) => `<p>${withTerms(l, terms)}</p>`)
        .join("");
      return `${lead}<ul>${items.map((l) => `<li>${withTerms(l.slice(2), terms)}</li>`).join("")}</ul>`;
    })
    .join("")}</div>`;
}
function entry(time, e, { open = false } = {}) {
  const r = e.renders[e.agent];
  const terms = e.terms ?? [];
  const meta = `${app(e.agent, "s16")}<span>${AGENT[e.agent]} · ${e.repo.name} · ${terms.length ? `${terms.length} term${terms.length > 1 ? "s" : ""} added` : "no terms added"}</span>`;
  const body = open
    ? `<div class="prompt full">${prose(r.prompt, terms)}</div>
      <div class="actions"><span class="seg">${["claude-code", "codex", "cursor", "gemini-cli"].map((k) => `<span class="${k === e.agent ? "on" : ""}">${app(k, "s16")}${AGENT[k]}</span>`).join("")}</span><span class="grow"></span><span class="icon-btn">${icon("copy", "icon-small")}</span><span class="btn secondary">${icon("insert", "icon-small")}Insert again</span></div>`
    : `<p class="prompt">${esc(firstLine(r.prompt))}</p>`;
  return `<div class="entry${open ? " open" : ""}"><span class="time">${time}</span><div><p class="said">${esc(e.utterance)}</p>${body}<div class="meta">${meta}</div></div></div>`;
}
function dictation(time, text, where) {
  return `<div class="entry"><span class="time">${time}</span><div><p class="said">${esc(text)}</p><div class="meta">${app(where.key, "s16")}<span>Typed in ${where.name}</span></div></div></div>`;
}
function history({ open = false } = {}) {
  return `<section class="section"><div class="section-head"><h2>History</h2><span class="icon-btn">${icon("more", "icon-small")}</span><span class="field">${icon("search", "icon-small")}Search 214 prompts</span></div>
  <p class="day">Today</p>
  <div class="card list">
    ${open ? entry("10:42", ex("pool-hall"), { open }) : entry("10:42", ex("pool-hall-followup"))}
    ${open ? entry("10:31", ex("pool-hall-followup")) : entry("10:31", ex("pool-hall"))}
    ${dictation("10:18", "Can we move the design review to Thursday at two? I want the new mockups in front of everyone first.", { key: "linear", name: "Linear" })}
    ${entry("09:56", ex("platformer-jump"))}
  </div></section>`;
}
/** No prompts yet: the empty state's painting in glyphs (TEXTURES.md §3), a title and one line of help. */
function emptyHistory() {
  return `<section class="section"><div class="section-head"><h2>History</h2></div>
  <div class="card empty">${photo("empty-history", "framed", "glyphs")}<span class="t-title">No prompts yet</span><span class="t-label c2">Hold fn in Claude Code and say what you want built.</span></div></section>`;
}
const home = (opts = {}) =>
  win(
    "home",
    `${headline()}${stats(opts)}${opts.setupDone ? "" : setup()}${opts.empty ? emptyHistory() : history(opts)}`,
  );

// ---------- Agents ----------
const AGENTS = [
  ["claude-code", "Claude Opus 5.5", "XML tags", "agent-claude-code", [true, true, true]],
  ["codex", "GPT-6.3", "Markdown", "agent-codex", [true, true, false]],
  ["cursor", "Any model", "Cursor rules", "agent-cursor", [false, true, true]],
  ["gemini-cli", "Gemini 3 Pro", "Constraints first", "agent-gemini", [true, false, true]],
];
// a label is one line; anything longer moves into a one-line description (v4.1)
const TOGGLES = [
  ["Ask one question", "Only when the answer changes what gets built"],
  ["Add a Done when section", ""],
  ["Keep my wording where possible", ""],
];
function agents() {
  return win(
    "agents",
    `<div class="page-head"><div class="grow"><h1 class="t-headline">Agents</h1><p class="sub t-label c2">How Sotto writes for each agent it finds.</p></div>
    <span class="t-label c2">Default</span><span class="select">${app("claude-code", "s16")}Claude Code${icon("chevronDown", "icon-small")}</span></div>
    <div class="grid2 section">${AGENTS.map(
      (
        [k, model, format, img, on],
        i,
      ) => `<div class="card agent${i === 1 ? " hover" : ""}">${photo(img, "", i === 1 ? "glyphs-hover" : "dither")}<div class="body">
      <div class="who">${app(k)}<span class="grow"><span class="t-title">${AGENT[k]}</span><span class="t-label c2">${model}</span></span><span class="chip">${format}</span></div>
      ${TOGGLES.map(([t, d], i) => `<div class="toggle"><span class="grow"><span class="t-body">${t}</span>${d ? `<span class="t-meta c2">${d}</span>` : ""}</span><span class="switch${on[i] ? " on" : ""}"></span></div>`).join("")}
    </div></div>`,
    ).join("")}</div>`,
  );
}

// ---------- Usage: tokens per day, per agent and per project from the agents' local logs, and the plan limits ----------
// Illustrative numbers (the engine's usage module fills these in the app); deterministic so the PNGs are stable.
const LIMITS = [
  {
    key: "claude-code",
    name: "Claude",
    plan: "Max 5×",
    meters: [
      ["Session, 5 hours", 62, "in 1 h 48 min"],
      ["This week", 41, "Mon 09:00"],
    ],
  },
  {
    key: "codex",
    name: "ChatGPT",
    plan: "Pro",
    meters: [
      ["Session, 5 hours", 18, "in 3 h 05 min"],
      ["This week", 92, "Thu 14:00"],
    ],
  },
];
const NEAR = 90; // at or past this a meter says "Near limit" in danger, with the warning icon
const DAYS = (() => {
  const end = new Date(Date.UTC(2026, 11, 16));
  return Array.from({ length: 30 }, (_, i) => {
    const d = new Date(end - (29 - i) * 864e5);
    const wd = d.getUTCDay();
    const base = wd === 0 || wd === 6 ? 0.45 : 1.55;
    const v = i === 29 ? 0.92 : base * (1 + 0.32 * Math.sin(i * 1.7) + 0.18 * Math.cos(i * 0.9));
    return { d, v: Math.round(v * 100) / 100 };
  });
})();
const TOTAL = DAYS.reduce((n, x) => n + x.v, 0); // millions of tokens
// Shares of the logged total. Cursor keeps no local token logs, so it gets no number: its row says so (share null).
const SPLIT = [
  ["claude-code", 0.68, 1.39],
  ["codex", 0.238, 1.29],
  ["gemini-cli", 0.0746, 0.94],
  ["cursor", null, null],
];
const SOTTO_SHARE = 0.0074;
const PROJECTS = [
  ["pool-hall", 0.34, ["claude-code", "codex"]],
  ["moss-runner", 0.24, ["claude-code", "gemini-cli"]],
  ["sotto", 0.19, ["claude-code", "codex"]],
  ["site", 0.11, ["codex"]],
  ["dotfiles", 0.05, ["claude-code"]],
];
const fmtM = (m) => (m >= 1 ? `${m.toFixed(1)}M` : `${Math.round(m * 1000)}k`);
const fmtUsd = (v) => `$${v.toFixed(2)}`;
const COST = SPLIT.reduce((n, [, share, rate]) => n + (rate ? share * TOTAL * rate : 0), 0);
const ghost = (size) =>
  `<svg viewBox="${LOGO.mark.smallBox.join(" ")}" style="height:${size};width:auto"><path d="${LOGO.mark.small}" fill="currentColor"/></svg>`;

/** A plan meter. Inline (the window): the reset sits on the label's line. Stacked (the 280 pt menu): under the bar. */
function meter([label, pct, reset], stacked = false) {
  const near = pct >= NEAR;
  const r = `<span class="t-meta reset num">${near ? `${icon("warning", "icon-small")}Near limit · ` : ""}Resets ${reset}</span>`;
  return `<div class="meter${near ? " near" : ""}"><div class="row"><span class="t-label">${label}</span>${stacked ? "" : r}<span class="grow"></span><span class="t-body num">${pct}%</span></div>
  <div class="progress"><i style="width:${pct}%"></i></div>${stacked ? r : ""}</div>`;
}
function limitPill() {
  // the plan closest to a limit, on Home: icon, a 48 pt meter, percent and the reset
  const [label, pct, reset] = LIMITS[0].meters[0];
  return `<span class="limit-pill" title="${label}">${app(LIMITS[0].key, "s16")}<span class="progress mini"><i style="width:${pct}%"></i></span><span class="t-label num">${pct}%</span><span class="t-meta c3 num">${reset.replace("in ", "")}</span></span>`;
}
function chart() {
  const max = 3; // millions, the top gridline
  const peak = DAYS.reduce((a, b) => (b.v > a.v ? b : a));
  const label = (d) => d.d.toLocaleDateString("en-GB", { day: "numeric", month: "short", timeZone: "UTC" });
  const bars = DAYS.map(
    (x, i) =>
      `<i class="${i === DAYS.length - 1 ? "today" : ""}" style="height:${((x.v / max) * 100).toFixed(1)}%"></i>`,
  ).join("");
  const grid = [0, 1, 2, 3]
    .map(
      (g) =>
        `<span class="gl" style="bottom:${(g / max) * 100}%"><em class="t-caption c3 num">${g ? `${g}M` : "0"}</em></span>`,
    )
    .join("");
  const ticks = [0, 7, 14, 21, 29]
    .map(
      (i) =>
        `<span class="t-caption c3 num" style="left:${((i + 0.5) / DAYS.length) * 100}%">${label(DAYS[i])}</span>`,
    )
    .join("");
  const today = DAYS[DAYS.length - 1];
  const head = `<div class="chead"><span class="t-value num">${fmtM(today.v)}</span><span class="t-label c2">today, so far</span><span class="grow"></span><span class="t-meta c3 num">Peak ${fmtM(peak.v)} on ${label(peak)}</span></div>`;
  return `<div class="card chart">${head}<div class="plot">${grid}<div class="bars">${bars}</div></div><div class="xaxis">${ticks}</div></div>`;
}
function split() {
  const rows = [
    ...SPLIT.map(([k, share, rate]) => [
      app(k, "s16"),
      AGENT[k],
      share,
      share === null ? null : fmtUsd(share * TOTAL * rate),
    ]),
    [
      `<span class="app s16 mark sotto">${ghost("var(--space-12)")}</span>`,
      "Sotto's compiles",
      SOTTO_SHARE,
      fmtUsd(SOTTO_SHARE * TOTAL * 1.35),
    ],
  ];
  return `<div class="card split">${rows
    .map(([ic, name, share, cost]) =>
      share === null
        ? `<div class="srow none">${ic}<span class="l"><span class="t-body">${name}</span></span><span class="r"><span class="t-meta c3">No local logs</span></span></div>`
        : `<div class="srow">${ic}<span class="l"><span class="t-body">${name}</span><span class="bar"><i style="width:${Math.max((share / SPLIT[0][1]) * 100, 1)}%"></i></span></span>
        <span class="r"><span class="t-body num">${fmtM(share * TOTAL)}</span><span class="t-meta c3 num">${cost}</span></span></div>`,
    )
    .join("")}</div>`;
}
function usage() {
  return win(
    "usage",
    `<div class="page-head"><div class="grow"><h1 class="t-headline">Usage</h1><p class="sub t-label c2">What your agents used on this Mac, read from their own logs.</p></div>
    <span class="seg"><span>7 days</span><span class="on">30 days</span><span>90 days</span></span></div>
    <section class="section"><div class="section-head"><h2>Plan limits</h2><span class="t-label c2">Shared with the web apps in Chrome and Safari</span></div>
    <div class="grid2">${LIMITS.map((l) => `<div class="card limit"><div class="who">${app(l.key, "s20")}<span class="t-title grow">${l.name}</span><span class="chip">${l.plan}</span></div>${l.meters.map((m) => meter(m)).join("")}</div>`).join("")}</div></section>
    <section class="section"><div class="section-head"><h2>Last 30 days</h2><span class="t-label c2 num">${fmtM(TOTAL)} tokens · ${fmtUsd(COST)} at API prices</span></div>
    <div class="usage-row">${chart()}${split()}</div></section>
    <section class="section"><div class="section-head"><h2>By project</h2></div>
    <div class="card rows">${PROJECTS.map(([name, share, ks]) => `<div class="r"><span class="grow"><span class="t-body">${name}</span></span><span class="mini-stack">${ks.map((k) => app(k, "s16")).join("")}</span><span class="t-body num proj-v">${fmtM(share * TOTAL)}</span></div>`).join("")}</div></section>`,
  );
}

// ---------- the menu bar dropdown: the two plan meters ----------
function menubar() {
  return `<div class="menu-desk"><div class="menubar"><span class="grow"></span><span class="mb-item">${ghost("var(--space-16)")}</span><span class="mb-item t-label">Wed 16 Dec 9:41</span></div>
  <div class="menu"><div class="mhead"><span class="t-title">Sotto</span><span class="t-meta c2">Ready. Hold fn to talk.</span></div>
  ${LIMITS.map((l) => `<div class="msec"><div class="mtitle">${app(l.key, "s16")}<span class="t-label grow">${l.name} ${l.plan}</span></div>${l.meters.map((m) => meter(m, true)).join("")}</div>`).join("")}
  <div class="msep"></div>
  ${[
    ["Open Sotto", ""],
    ["Usage", ""],
    ["Settings…", "⌘,"],
  ]
    .map(
      ([t, k]) =>
        `<div class="mitem"><span class="t-body grow">${t}</span><span class="t-label c3">${k}</span></div>`,
    )
    .join("")}
  <div class="msep"></div><div class="mitem"><span class="t-body grow">Quit Sotto</span><span class="t-label c3">⌘Q</span></div></div></div>`;
}

// ---------- Lexicon ----------
function lexicon() {
  const SHORT = {
    graphics: "Graphics",
    web: "Web",
    audio: "Audio",
    "3d": "3D",
    motion: "Motion",
    dataviz: "Data viz",
    backend: "Backend",
    mobile: "Mobile",
  };
  const order = ["graphics", "web", "audio", "3d", "motion"];
  const byField = order.map((f) => [SHORT[f], lexicons.find((l) => l.field === f).entries.length]);
  const graphics = lexicons.find((l) => l.field === "graphics");
  const rows = graphics.entries.slice(0, 7);
  return win(
    "lexicon",
    `<div class="page-head"><div class="grow"><h1 class="t-headline">Lexicon</h1><p class="sub t-label c2">The terms Sotto may add, and only when they settle a decision.</p></div><span class="btn secondary">${icon("plus", "icon-small")}Add a word</span></div>
    <section class="section"><div class="section-head"><h2>Your words</h2><span class="t-label c2">Spelled your way in every prompt</span></div>
    <div class="card yours">${["pool-hall", "moss-runner", "Rayhan", "SpotLight", "Sotto", "Vite", "three.js", "Celeste"].map((w) => `<span class="chip">${w}</span>`).join("")}</div></section>
    <section class="section"><div class="section-head"><span class="seg">${[["All", lexicons.reduce((n, l) => n + l.entries.length, 0)], ...byField].map(([t, n], i) => `<span class="${i === 1 ? "on" : ""}">${t} <span class="c3">${n}</span></span>`).join("")}</span><span class="grow"></span><span class="field">${icon("search", "icon-small")}Search terms</span></div>
    <div class="card rows">${rows.map((e) => `<div class="r"><span class="grow"><span class="t-body">${esc(e.term)}</span><span class="t-label c2 one">${esc(e.definition)}</span></span><span class="t-meta c3">${e.aliases.length} ways to say it</span></div>`).join("")}</div></section>`,
  );
}

// ---------- Shortcuts ----------
const SHORTCUTS = [
  ["Talk", "Hold to talk. Double-tap to keep listening hands-free.", ["fn"]],
  ["Insert", "Put the prompt where your cursor is.", ["⏎"]],
  ["Insert and send", "Insert, then press Return in the agent for you.", ["⌘", "⏎"]],
  ["Insert what I said", "Skip the prompt and type your words.", ["⌥", "⏎"]],
  ["Switch agent", "Rewrite the same prompt for the next agent.", ["⇥"]],
  ["Cancel", "Drop it. Nothing is inserted.", ["esc"]],
];
function shortcuts() {
  return win(
    "shortcuts",
    `<div class="page-head"><div class="grow"><h1 class="t-headline">Shortcuts</h1><p class="sub t-label c2">Keys work while the card is open. Click a shortcut to record a new one.</p></div><span class="btn tertiary">Restore defaults</span></div>
    <div class="card rows section">${SHORTCUTS.map(([t, d, keys], i) => `<div class="r"><span class="grow"><span class="t-body">${t}</span><span class="t-label c2">${d}</span></span><span class="keys">${keys.map((k) => `<span class="keycap small${i === 0 ? " " : ""}">${k}</span>`).join("")}</span></div>`).join("")}</div>`,
  );
}

// ---------- Settings sheet ----------
const SETTINGS_NAV = [
  ["general", "General"],
  ["dictation", "Dictation"],
  ["models", "Models"],
  ["privacy", "Privacy"],
  ["account", "Account"],
];
const row = (title, desc, control) =>
  `<div class="r"><span class="grow"><span class="t-body">${title}</span>${desc ? `<span class="t-label c2">${desc}</span>` : ""}</span>${control}</div>`;
function settings(section) {
  const groups =
    section === "general"
      ? [
          [
            row("Open at login", "Sotto starts quietly in the menu bar.", `<span class="switch on"></span>`),
            row("Sounds", "A soft tick when listening starts and stops.", `<span class="switch"></span>`),
          ],
          [
            row(
              "Appearance",
              "",
              `<span class="seg"><span>Light</span><span>Dark</span><span class="on">System</span></span>`,
            ),
            row(
              "Overlay position",
              "Where the pill waits on screen.",
              `<span class="select">Bottom centre${icon("chevronDown", "icon-small")}</span>`,
            ),
          ],
        ]
      : [
          [
            row(
              "Engine",
              "Runs on this Mac. Nothing leaves it.",
              `<span class="seg"><span class="on">Parakeet</span><span>Apple</span><span>Provider</span></span>`,
            ),
            `<div class="r"><span class="grow"><span class="t-body">Parakeet TDT 0.6B</span><span class="t-label c2">Downloading, 412 of 640 MB</span><div class="progress" style="margin-top:var(--space-8)"><i style="width:64%"></i></div></span><span class="btn tertiary">Pause</span></div>`,
          ],
          [
            row("Language", "", `<span class="select">English${icon("chevronDown", "icon-small")}</span>`),
            row(
              "Remove filler words",
              "Drops um, uh and false starts when typing what you say.",
              `<span class="switch on"></span>`,
            ),
            row(
              "Always prompt in",
              "Apps where Sotto writes a prompt instead of typing.",
              `<span class="select">2 apps${icon("chevronDown", "icon-small")}</span>`,
            ),
          ],
        ];
  const title = SETTINGS_NAV.find(([k]) => k === section)[1];
  const sheet = `<div class="scrim"><div class="sheet"><nav>${SETTINGS_NAV.map(([k, label]) => `<a class="${k === section ? "on" : ""}">${icon(k, "icon-small")}${label}</a>`).join("")}</nav>
  <div class="content"><h2 class="t-title">${title}</h2><div class="groups">${groups.map((g) => `<div class="card rows raised">${g.join("")}</div>`).join("")}</div><div class="foot"><span class="btn primary">Done</span></div></div></div></div>`;
  return win("home", `${headline()}${stats()}${setup()}`, sheet);
}

// ---------- onboarding ----------
function onboarding(step) {
  const img = step === 1 ? "onboard-1-welcome" : "onboard-3-accessibility";
  const body =
    step === 1
      ? `<p class="t-meta c3">Step 1 of 5</p><h1 class="t-headline sub">Talk. Sotto writes the prompt.</h1>
      <p class="t-body c2 sub">Hold fn and say what you want. In a coding agent, Sotto turns it into the prompt a specialist would write. Anywhere else, it types what you say.</p>
      <div class="card rows detected">${["claude-code", "codex", "cursor"].map((k) => `<div class="r">${app(k, "s20")}<span class="grow t-body">${AGENT[k]}</span><span class="t-meta c3">Found</span></div>`).join("")}</div>`
      : `<p class="t-meta c3">Step 3 of 5</p><h1 class="t-headline sub">Let Sotto type for you</h1>
      <p class="t-body c2 sub">macOS asks before an app can type into another one. Sotto uses this to put your prompt where your cursor is, and to read which app is in front.</p>
      <div class="card rows detected">${row("Accessibility", "Not allowed yet", `<span class="btn primary">Open Settings</span>`)}</div>
      <p class="t-label c2 sub">Sotto never reads what is on screen beyond the app's name and the folder a terminal is in.</p>`;
  return `<div class="onboarding"><div class="lights"><i></i><i></i><i></i></div>${photo(img, "framed")}<div class="text">${body}<div class="grow"></div>
  <div class="steps">${[1, 2, 3, 4, 5].map((i) => `<i class="${i <= step ? "on" : ""}"></i>`).join("")}</div>
  <div class="foot"><span class="btn tertiary">${step === 1 ? "" : "Back"}</span><span class="btn ${step === 1 ? "primary" : "secondary"}">Continue</span></div></div></div>`;
}

// ---------- the overlay card ----------
function overlayCard() {
  const e = ex("pool-hall");
  const r = e.renders[e.agent];
  return `<div class="desk"><div class="overlay">
  <div class="top">${app("claude-code", "s20")}<span class="grow t-label">Claude Code · ${e.repo.name}</span><span class="pager">${icon("chevronLeft", "icon-small")}1 of 3${icon("chevronRight", "icon-small")}</span><span class="icon-btn">${icon("close", "icon-small")}</span></div>
  <div class="said"><p class="k">You said</p>${esc(e.utterance.slice(0, 150))}…</div>
  <div class="prompt">${prose(r.prompt.split("\n\n").slice(0, 2).join("\n\n"), e.terms ?? [])}</div>
  <div class="bar"><span class="o-btn"><span class="o-key">⇥</span>Codex</span><span class="grow"></span><span class="o-btn">${icon("copy", "icon-small")}Copy</span><span class="o-btn primary">Insert<span class="o-key">⏎</span></span></div>
</div></div>`;
}

// ---------- render ----------
const SCREENS = {
  "home-dark": () => ["dark", home()],
  "home-light": () => ["light", home()],
  "home-expanded-dark": () => ["dark", home({ open: true, setupDone: true })],
  "home-empty-dark": () => ["dark", home({ empty: true, setupDone: true })],
  "home-empty-light": () => ["light", home({ empty: true, setupDone: true })],
  "agents-dark": () => ["dark", agents()],
  "agents-light": () => ["light", agents()],
  "usage-dark": () => ["dark", usage()],
  "usage-light": () => ["light", usage()],
  "menubar-dark": () => ["dark", menubar()],
  "menubar-light": () => ["light", menubar()],
  "lexicon-dark": () => ["dark", lexicon()],
  "lexicon-light": () => ["light", lexicon()],
  "shortcuts-dark": () => ["dark", shortcuts()],
  "shortcuts-light": () => ["light", shortcuts()],
  "settings-general-dark": () => ["dark", settings("general")],
  "settings-general-light": () => ["light", settings("general")],
  "settings-dictation-dark": () => ["dark", settings("dictation")],
  "settings-dictation-light": () => ["light", settings("dictation")],
  "onboarding-1-dark": () => ["dark", onboarding(1)],
  "onboarding-1-light": () => ["light", onboarding(1)],
  "onboarding-3-dark": () => ["dark", onboarding(3)],
  "onboarding-3-light": () => ["light", onboarding(3)],
  "overlay-card-dark": () => ["dark", overlayCard()],
  "overlay-card-light": () => ["light", overlayCard()],
};

const CSS = [
  "design/app/v4/tokens.css",
  "design/app/v4/fonts.css",
  "design/app/v4/screens.css",
  "design/app/v4/onboarding.css",
].map((f) => path.join(ROOT, f));
const page = (mode, body, extraHead = "") =>
  `<!doctype html><html data-theme="${mode}"><meta charset="utf-8">${CSS.map((f) => `<link rel="stylesheet" href="file://${f}">`).join("")}${extraHead}<body>${body}</body></html>`;

const PALETTES = JSON.parse(fs.readFileSync(path.join(ROOT, "design/treatment/palettes.json"), "utf8"));
/** Draw every slot's texture (design/treatment/textures.js). The browser needs --allow-file-access-from-files to
 * read file:// paintings back; without it the slots keep the raw painting. */
async function texture(p) {
  if (!(await p.$("img[data-tx]:not([data-tx=raw])"))) return;
  await p.addScriptTag({ path: path.join(ROOT, "design/treatment/textures.js") });
  await p.evaluate((pal) => globalThis.SottoTextures.applyAll(document, pal).catch(() => {}), PALETTES);
}
const LAUNCH = { args: ["--allow-file-access-from-files"] };

async function shoot(browser, name, mode, body, { extraHead = "", selector = "body > *" } = {}) {
  const p = await browser.newPage({ viewport: { width: 1400, height: 1000 }, deviceScaleFactor: 2 });
  // file:// stylesheets and photos only load from a file:// page, not from setContent's about:blank
  const tmp = path.join(require("node:os").tmpdir(), `sotto-v4-${name}.html`);
  fs.writeFileSync(tmp, page(mode, body, extraHead));
  await p.goto(`file://${tmp}`, { waitUntil: "load" });
  await p.evaluate(() => document.fonts.ready);
  await texture(p);
  const el = await p.$(selector);
  const file = path.join(OUT, `${name}.png`);
  await el.screenshot({ path: file, omitBackground: true });
  await p.close();
  return file;
}

module.exports = {
  SCREENS,
  page,
  home,
  headline,
  stats,
  setup,
  history,
  win,
  mark,
  lockup,
  photo,
  CSS,
  ROOT,
  OUT,
  shoot,
  texture,
  LAUNCH,
  icon,
  app,
  esc,
  LOGO,
  lintCss,
  lintHtml,
};

if (require.main === module) {
  (async () => {
    const problems = [...lintCss(fs.readFileSync(path.join(ROOT, "design/app/v4/screens.css"), "utf8"))];
    for (const [name, build] of Object.entries(SCREENS))
      problems.push(...lintHtml(build()[1]).map((p) => `${name}: ${p}`));
    if (problems.length) {
      console.error(`token lint failed:\n  ${problems.join("\n  ")}`);
      process.exit(1);
    }
    const only = process.argv.includes("--only") ? process.argv[process.argv.indexOf("--only") + 1] : null;
    fs.mkdirSync(OUT, { recursive: true });
    const browser = await chromium.launch(LAUNCH);
    for (const [name, build] of Object.entries(SCREENS)) {
      if (only && !only.split(",").some((o) => name.includes(o))) continue;
      const [mode, body] = build();
      console.log(`wrote ${path.relative(ROOT, await shoot(browser, name, mode, body))}`);
    }
    await browser.close();
  })();
}
