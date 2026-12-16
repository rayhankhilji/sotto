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
const photo = (name, cls = "") =>
  `<div class="slot ${cls}"><img src="file://${path.join(IMAGES, `${name}.jpg`)}" style="object-position:${FOCUS[name] ?? "50% 50%"}" alt=""></div>`;

// ---------- the window ----------
const NAV = [
  ["home", "Home"],
  ["agents", "Agents"],
  ["lexicon", "Lexicon"],
  ["shortcuts", "Shortcuts"],
];
function sidebar(on) {
  return `<aside class="sidebar">
  <div class="lockup">${lockup("var(--l-lockup-xheight)")}</div>
  <nav class="nav">${NAV.map(([k, label]) => `<a class="${k === on ? "on" : ""}">${icon(k)}<span>${label}</span></a>`).join("")}</nav>
  <div class="grow"></div>
  <div class="plan">${photo("plan")}<div class="body">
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
  <span class="agents">${["claude-code", "codex", "cursor", "gemini-cli"].map((k) => `<span class="tile">${app(k, "stack")}</span>`).join("")}</span></div>
  <p class="sub t-label c2">Anywhere else, it types what you say.</p>`;
}
const STATS = [
  ["Prompts written", "214", "prompts"],
  ["Terms added", "96", "terms"],
  ["Words said", "18,402", "words"],
  ["Time saved", "3", "h", "40", "min"],
];
function stats() {
  return `<div class="card stats">${STATS.map(
    ([label, ...v]) =>
      `<div class="stat"><span class="t-label c2">${label}</span><span class="v">${v
        .map((x, i) =>
          i % 2 === 0 ? `<span class="t-value">${x}</span>` : `<span class="t-label c2">${x}</span>`,
        )
        .join("")}</span></div>`,
  ).join("")}</div>`;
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
      `<div class="card raised task">${photo(img)}<div class="body"><div class="row"><span class="t-caption c3">0${i + 1}</span><span class="state ${state}">${state === "done" ? check : ""}</span></div><span class="t-title">${title}</span><span class="t-meta c2">${meta}</span></div></div>`,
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
const home = (opts = {}) =>
  win("home", `${headline()}${stats()}${opts.setupDone ? "" : setup()}${history(opts)}`);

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
      ([k, model, format, img, on]) => `<div class="card agent">${photo(img)}<div class="body">
      <div class="who">${app(k)}<span class="grow"><span class="t-title">${AGENT[k]}</span><span class="t-label c2">${model}</span></span><span class="chip">${format}</span></div>
      ${TOGGLES.map(([t, d], i) => `<div class="toggle"><span class="grow"><span class="t-body">${t}</span>${d ? `<span class="t-meta c2">${d}</span>` : ""}</span><span class="switch${on[i] ? " on" : ""}"></span></div>`).join("")}
    </div></div>`,
    ).join("")}</div>`,
  );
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
  "agents-dark": () => ["dark", agents()],
  "agents-light": () => ["light", agents()],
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

const CSS = ["design/app/v4/tokens.css", "design/app/v4/fonts.css", "design/app/v4/screens.css"].map((f) =>
  path.join(ROOT, f),
);
const page = (mode, body, extraHead = "") =>
  `<!doctype html><html data-theme="${mode}"><meta charset="utf-8">${CSS.map((f) => `<link rel="stylesheet" href="file://${f}">`).join("")}${extraHead}<body>${body}</body></html>`;

async function shoot(browser, name, mode, body, { extraHead = "", selector = "body > *" } = {}) {
  const p = await browser.newPage({ viewport: { width: 1400, height: 1000 }, deviceScaleFactor: 2 });
  // file:// stylesheets and photos only load from a file:// page, not from setContent's about:blank
  const tmp = path.join(require("node:os").tmpdir(), `sotto-v4-${name}.html`);
  fs.writeFileSync(tmp, page(mode, body, extraHead));
  await p.goto(`file://${tmp}`, { waitUntil: "load" });
  await p.evaluate(() => document.fonts.ready);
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
    const browser = await chromium.launch();
    for (const [name, build] of Object.entries(SCREENS)) {
      if (only && !only.split(",").some((o) => name.includes(o))) continue;
      const [mode, body] = build();
      console.log(`wrote ${path.relative(ROOT, await shoot(browser, name, mode, body))}`);
    }
    await browser.close();
  })();
}
