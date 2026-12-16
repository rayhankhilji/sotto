// v3.2 main window screens (DIRECTION-v3 §8, §10–14) as HTML for render.cjs. Colours come from the generated
// `--window-*` tokens (design/web/tokens.css); layout and type are in screens.css. Icons are Sotto's own UI set and
// Simple Icons brand marks (design/icons); app tiles stand in for the installed app icons the Mac app shows.
require("./prototype/motion.js");

const fs = require("node:fs");
const path = require("node:path");

const ROOT = path.join(__dirname, "../..");
const M = globalThis.SottoMotion;
const examples = JSON.parse(fs.readFileSync(path.join(ROOT, "design/examples/examples.json"), "utf8"));
const lexicons = fs
  .readdirSync(path.join(ROOT, "lexicons"))
  .filter((f) => f.endsWith(".json") && !f.includes("schema"))
  .map((f) => JSON.parse(fs.readFileSync(path.join(ROOT, "lexicons", f), "utf8")));
const ex = (id) => {
  const e = examples.find((x) => x.id === id);
  if (!e) throw new Error(`no example ${id}`);
  return e;
};
const esc = (s) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
const words = (s) => s.split(/\s+/).filter(Boolean).length;
const AGENT = { "claude-code": "Claude Code", codex: "Codex", cursor: "Cursor", "gemini-cli": "Gemini CLI" };
const FORMAT = {
  "claude-code": "XML tags",
  codex: "Markdown",
  cursor: "Cursor rules",
  "gemini-cli": "Constraints first",
};
const MODEL = {
  "claude-code": "Claude Opus 5.5",
  codex: "GPT-6.3",
  cursor: "Any model",
  "gemini-cli": "Gemini",
};

// ---------- icons: Sotto's own UI set (design/icons/ui) ----------
const ICONS = path.join(ROOT, "design/icons");
const uiSvg = {};
/** A UI icon at `size` points; the 1.6 pt stroke scales with it, like SottoIconImage. */
const ui = (name, size = 18) => {
  uiSvg[name] ??= fs
    .readFileSync(path.join(ICONS, "ui", `${name}.svg`), "utf8")
    .trim()
    .replace(/<title>.*?<\/title>/, "");
  return uiSvg[name].replace(/width="20" height="20"/, `width="${size}" height="${size}" class="ic"`);
};
const I = new Proxy({}, { get: (_, name) => ui(String(name)) });

// ---------- brand marks: Simple Icons (CC0), only to identify ----------
const brands = JSON.parse(fs.readFileSync(path.join(ICONS, "brand/brands.json"), "utf8")).brands;
const brandPath = (slug) => {
  const b = brands.find((x) => x.slug === slug);
  if (!b) throw new Error(`no brand ${slug}`);
  return b;
};
/** A brand mark, in its own colour (`own`), or in currentColor (mono). */
const mark = (slug, size, own = false) => {
  const b = brandPath(slug);
  return `<svg class="mark" width="${size}" height="${size}" viewBox="0 0 24 24"><path fill="${own ? `#${b.hex}` : "currentColor"}" d="${b.path}"/></svg>`;
};
const AGENT_MARK = { "claude-code": "claude", cursor: "cursor", "gemini-cli": "googlegemini" }; // Codex: Simple Icons has no OpenAI mark
const TINT = {
  "claude-code": "var(--agent-claude-code)",
  codex: "var(--agent-codex)",
  cursor: "var(--agent-cursor)",
  "gemini-cli": "var(--agent-gemini)",
};
/** An agent's mark in the text colour, or for Codex a monogram in its tint (the Mac app's fallback). */
const agentMark = (k, size = 12) =>
  AGENT_MARK[k]
    ? mark(AGENT_MARK[k], size)
    : `<span class="mono" style="width:${size}px;height:${size}px;font-size:${Math.round(size * 0.72)}px;color:${TINT[k]}">${AGENT[k][0]}</span>`;

// App tiles stand in for the installed app icons the Mac app shows (NSWorkspace). Marks are Simple Icons; an app
// it doesn't carry gets the neutral fallback tile, never a drawing of its logo.
const TILE = {
  "claude-code": { bg: "#1d1a17", slug: "claude", fg: "own" },
  codex: { bg: "#0d1412", mono: "C", fg: "#bde8d6" },
  cursor: { bg: "#0b0b0c", slug: "cursor", fg: "#fff" },
  "gemini-cli": { bg: "#12132a", slug: "googlegemini", fg: "own" },
  ghostty: { bg: "#3551f3", slug: "ghostty", fg: "#fff" },
  notion: { bg: "#ffffff", slug: "notion", fg: "#000" },
  gmail: { bg: "#ffffff", slug: "gmail", fg: "own" },
  messages: { bg: "#2c2c2e", ui: "app", fg: "#c7c7cc" },
};
const appIcon = (k, size = 28) => {
  const t = TILE[k];
  const inner = t.slug
    ? t.fg === "own"
      ? mark(t.slug, Math.round(size * 0.6), true)
      : `<span style="color:${t.fg};display:flex">${mark(t.slug, Math.round(size * 0.6))}</span>`
    : t.mono
      ? `<b style="color:${t.fg};font-size:${Math.round(size * 0.5)}px">${t.mono}</b>`
      : `<span style="color:${t.fg};display:flex">${ui(t.ui, Math.round(size * 0.62))}</span>`;
  return `<span class="aicon" style="width:${size}px;height:${size}px;background:${t.bg}">${inner}</span>`;
};
const agentIcon = appIcon;

// ---------- auras: the same pick as the Mac app (AuraCatalog.pick, FNV-1a over the sorted bundled files) ----------
const AURAS = fs
  .readdirSync(path.join(ROOT, "design/auras"))
  .filter((f) => f.endsWith(".jpg"))
  .sort();
const auraFor = (seed) => {
  let h = 0xcbf29ce484222325n;
  for (const b of Buffer.from(seed, "utf8")) {
    h ^= BigInt(b);
    h = (h * 0x100000001b3n) & 0xffffffffffffffffn;
  }
  const f = AURAS[Number(h % BigInt(AURAS.length))];
  return `data:image/jpeg;base64,${fs.readFileSync(path.join(ROOT, "design/auras", f)).toString("base64")}`;
};
/** The aura layer for a feature card: blurred and saturated at draw time, under the black scrim. */
const aura = (seed) => `<i class="aura" style="background-image:url(${auraFor(seed)})"></i>`;
/** The accent bloom behind the top of a page. */
const bloom = () => '<i class="bloom"></i>';
/** A check that can draw itself (the stroke is a dash; window-demo animates its offset). */
const drawnCheck = (size = 12) =>
  `<svg class="dcheck" width="${size}" height="${size}" viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"><path pathLength="1" d="M4.4 10.6L8.2 14.3L15.6 6"/></svg>`;

// The Sotto lockup: the Settle mark and the outlined wordmark (design/logo).
const lockup = () => {
  const svg = fs.readFileSync(path.join(ROOT, "design/logo/lockup-mono-white.svg"), "utf8");
  return svg
    .replace(/<title>.*?<\/title>/, "")
    .replace(/#FFFFFF/g, "currentColor")
    .replace("<svg ", '<svg class="lockup" ');
};

// ---------- history data: three compiled prompts (the examples), three dictations, one silent recording ----------
const HISTORY = [
  { day: "Today", time: "2:41 PM", kind: "prompt", id: "pool-hall-followup", app: "ghostty" },
  { day: "Today", time: "2:32 PM", kind: "prompt", id: "pool-hall", app: "ghostty" },
  {
    day: "Today",
    time: "1:15 PM",
    kind: "dictation",
    app: "messages",
    appName: "Messages",
    text: "Running ten minutes late, start without me and I'll catch up on the notes.",
  },
  { day: "Today", time: "1:14 PM", kind: "silent" },
  {
    day: "Today",
    time: "11:40 AM",
    kind: "dictation",
    app: "notion",
    appName: "Notion",
    text: "Lighting pass for the pool hall: lamps stay, corners go dark, check the frame time on the laptop.",
  },
  {
    day: "Yesterday",
    time: "6:52 PM",
    kind: "dictation",
    app: "gmail",
    appName: "Gmail",
    text: "Thanks, the build from this morning fixes it on my machine too. I'll close the issue once CI is green.",
  },
  { day: "Yesterday", time: "11:08 AM", kind: "prompt", id: "platformer-jump", app: "cursor" },
];
function totals() {
  const t = { prompts: 0, terms: 0, said: 0, seconds: 0 };
  for (const h of HISTORY) {
    if (h.kind === "silent") continue;
    const said = h.kind === "prompt" ? ex(h.id).utterance : h.text;
    const text = h.kind === "prompt" ? ex(h.id).renders[ex(h.id).agent].prompt : h.text;
    if (h.kind === "prompt") {
      t.prompts++;
      t.terms += ex(h.id).terms.length;
    }
    t.said += words(said);
    // HistoryStats: typing what was sent at 40 wpm, less speaking what was said at 150 wpm
    t.seconds += Math.max(0, words(text) / 40 - words(said) / 150) * 60;
  }
  return t;
}

/** The prompt with real line breaks; added terms underlined in the accent. */
function promptHtml(e, agent = e.agent) {
  let html = esc(e.renders[agent].prompt);
  for (const t of e.terms) {
    const at = html.toLowerCase().indexOf(esc(t.term).toLowerCase());
    if (at >= 0)
      html = `${html.slice(0, at)}<span class="u">${html.slice(at, at + t.term.length)}</span>${html.slice(at + t.term.length)}`;
  }
  return html
    .split("\n")
    .map((l) =>
      !l.trim()
        ? '<span class="gap"></span>'
        : /^- /.test(l)
          ? `<div class="li">${l.slice(2)}</div>`
          : `<div>${l}</div>`,
    )
    .join("");
}
/** The prompt's first sentence, and what follows it. */
const lead = (e) => {
  const flat = e.renders[e.agent].prompt.replace(/\n+/g, " ");
  const at = flat.search(/[.:?]\s/) + 1 || flat.length;
  return [esc(flat.slice(0, at)), esc(flat.slice(at).trim())];
};
const agentChip = (k, extra = "") =>
  `<span class="achip${extra}" style="--tint:${TINT[k]}">${agentMark(k, 12)}<span>${AGENT[k]}</span></span>`;
const termChip = (t) => `<span class="tchip">${esc(t)}</span>`;
const retargetTabs = (on) =>
  `<div class="seg tabs">${Object.keys(AGENT)
    .map((a) => `<span class="${a === on ? "on" : ""}">${agentMark(a, 12)}${AGENT[a]}</span>`)
    .join("")}</div>`;

// ---------- frame ----------
const NAV = [
  ["home", "Home"],
  ["agents", "Agents"],
  ["lexicon", "Lexicon"],
  ["shortcuts", "Shortcuts"],
];
function win(active, content, { height = 760, scroll = 0, sheet = "", sticky = "" } = {}) {
  const nav = NAV.map(
    ([k, label]) => `<div class="nav${k === active ? " on" : ""}">${I[k]}<span>${label}</span></div>`,
  ).join("");
  return `<div class="win" style="height:${height}px">
    <aside class="side">
      <div class="lights"><i></i><i></i><i></i></div>
      <div class="brand">${lockup()}</div>
      <nav>${nav}</nav>
      <div class="sp"></div>
      <div class="plan feature">${aura("plan")}
        <div class="pt">Your own model</div>
        <div class="ps">Ollama · qwen3:8b on this Mac. Free and private.</div>
        <div class="pbtn">Try Sotto Cloud</div>
      </div>
      <div class="acct"><span class="av">AK</span><div class="an"><b>Alex Kim</b><span>alex@hey.com</span></div><span class="gear">${I.general}</span></div>
    </aside>
    <main class="panel">${active === "home" ? bloom() : ""}<div class="scroll" style="transform:translateY(${-scroll}px)">${content}</div>${sticky}</main>
    ${sheet}
  </div>`;
}

// ---------- History (DIRECTION-v3 §14) ----------
function historyEntry(h, open, agentOverride) {
  if (h.kind === "silent")
    return `<div class="hline"><span class="ht">${h.time}</span><span class="hli">${ui("microphone", 14)}</span><span class="hlt">Nothing heard</span><span class="link">Try again</span></div>`;
  if (h.kind === "dictation")
    return `<div class="hline"><span class="ht">${h.time}</span>${appIcon(h.app, 18)}<span class="hlt">Typed in ${h.appName}</span><span class="hlx">${esc(h.text)}</span></div>`;
  const e = ex(h.id);
  const [first, rest] = lead(e);
  const ag = agentOverride ?? e.agent;
  const meta = `${words(e.utterance)} → ${words(e.renders[ag].prompt)} words · inserted · ${AGENT[ag]} in ${esc(e.repo.name)}`;
  const said = `<div class="said"><span class="q">“</span>${esc(M.cleanDictation(e.utterance))}”</div>`;
  if (h.id === open)
    return `<article class="hcard open" data-id="${h.id}">
      <header class="ahead feature">${aura(ag)}
        <div class="ahl">${agentChip(ag, " on-aura")}<span class="atime">${h.time} · ${h.app === "ghostty" ? "Ghostty" : AGENT[e.agent]}</span></div>
        <h3 class="atitle">${esc(e.title)}</h3>
      </header>
      <div class="hcb">
        ${said.replace('class="said"', 'class="said full"')}
        <i class="conn"></i>
        <div class="hp full">${promptHtml(e, ag)}</div>
        ${e.terms.length ? `<div class="hchips">${e.terms.map((t) => termChip(t.term)).join("")}</div>` : ""}
        <div class="hmeta">${meta}</div>
        <div class="hacts">${retargetTabs(ag)}<span class="sp"></span><span class="btn">${ui("copy", 15)}Copy</span><span class="btn primary">${ui("returnKey", 15)}Insert again</span><span class="round sm">${ui("more", 16)}</span></div>
      </div>
    </article>`;
  return `<article class="hcard" data-id="${h.id}">
    <div class="hleft"><span class="ht">${h.time}</span>${appIcon(h.app, 22)}</div>
    <div class="hcb">
      ${said}
      <i class="conn"></i>
      <div class="hp1">${first}</div>
      ${rest ? `<div class="hp2">${rest}</div>` : ""}
      <div class="hchips">${e.terms.map((t) => termChip(t.term)).join("")}${agentChip(e.agent)}</div>
      <div class="hmeta">${meta}</div>
    </div>
  </article>`;
}
function historyBlock(open) {
  const days = [...new Set(HISTORY.map((h) => h.day))];
  const count = (f) => HISTORY.filter(f).length;
  const prompts = HISTORY.filter((h) => h.kind === "prompt");
  const agentsSeen = [...new Set(prompts.map((h) => ex(h.id).agent))];
  const chip = (label, n, on = false, icon = "") =>
    `<span class="fchip${on ? " on" : ""}">${icon}${label} <b>${n}</b></span>`;
  const filters = `<div class="filters">${chip("All", HISTORY.length, true)}${chip("Prompts", prompts.length)}${chip(
    "Dictation",
    count((h) => h.kind === "dictation"),
  )}<i class="fsep"></i>${agentsSeen
    .map((a) => chip(AGENT[a], prompts.filter((h) => ex(h.id).agent === a).length, false, agentMark(a, 12)))
    .join("")}</div>`;
  return `<section class="block hist">
      <div class="bh"><h2>History</h2><span class="sp"></span><span class="searchf">${ui("search", 15)}Search ${HISTORY.length} entries</span></div>
      ${filters}
      ${days
        .map(
          (d) =>
            `<div class="day"><span>${d}</span><i></i><span class="dn">${count((h) => h.day === d)}</span></div><div class="entries">${HISTORY.filter(
              (h) => h.day === d,
            )
              .map((h) => historyEntry(h, open))
              .join("")}</div>`,
        )
        .join("")}
    </section>`;
}

// ---------- Home ----------
function home({ open = "pool-hall", scroll = 0, height = 760, stickyDay = "" } = {}) {
  const t = totals();
  const mins = Math.round(t.seconds / 60);
  const stat = (label, n, unit) =>
    `<div class="stat"><div class="sn" data-n="${n}">${n}</div><div class="sl">${label} <span>${unit}</span></div></div>`;
  const step = (n, icon, title, sub, state) =>
    `<div class="step ${state}${state === "next" ? " feature" : ""}">${state === "next" ? aura("setup") : ""}<div class="sh"><span class="num">${n}</span>${
      state === "done"
        ? `<span class="tick">${drawnCheck()}</span>`
        : state === "next"
          ? '<span class="nextdot">Next</span>'
          : ""
    }</div><div class="si">${icon}</div><div class="st">${title}</div><div class="ss">${sub}</div></div>`;
  const body = `
    <header class="hello">
      <h1>Hold <span class="key">fn</span> to prompt <span class="agents">${["claude-code", "codex", "cursor", "gemini-cli"].map((k) => agentIcon(k, 30)).join("")}</span></h1>
      <p>Anywhere else, it types what you say.</p>
    </header>
    <section class="stats">
      ${stat("Prompts", t.prompts, "written")}
      ${stat("Terms", t.terms, "added")}
      ${stat("Words", t.said, "said")}
      ${stat("Minutes", mins, "saved")}
    </section>
    <section class="block">
      <div class="bh"><h2>Set up</h2><span class="muted">2 of 4 done</span></div>
      <div class="steps">
        ${step("01", ui("microphone", 20), "Talk to your agent once", "Hold fn in your agent and say what to build.", "done")}
        ${step("02", ui("models", 20), "Choose your model", "Ollama · qwen3:8b, on this Mac.", "done")}
        ${step("03", `<span class="gh-mark">${mark("github", 20)}</span>`, "Connect GitHub", "Optional · context from your issues.", "next")}
        ${step("04", ui("agents", 20), "Pick your default agent", "For prompts said outside a known agent.", "")}
      </div>
    </section>
    ${historyBlock(open)}`;
  const sticky = stickyDay
    ? `<div class="stickyday"><div class="day"><span>${stickyDay}</span><i></i><span class="dn">${HISTORY.filter((h) => h.day === stickyDay).length}</span></div></div>`
    : "";
  return win("home", body, { height, scroll, sticky });
}

// ---------- Agents ----------
function agents() {
  const snippet = {
    "claude-code":
      "<i>&lt;task&gt;</i>Rework the pool hall lighting…<i>&lt;/task&gt;</i>\n<i>&lt;done_when&gt;</i>…<i>&lt;/done_when&gt;</i>",
    codex: "<i>## Task</i>\nRework the pool hall lighting…\n<i>## Done when</i>",
    cursor: "<i>Rule:</i> keep SpotLight settings per lamp\nRework the pool hall lighting…",
    "gemini-cli": "<i>Constraints:</i> 16.7 ms frame budget\n<i>Task:</i> rework the pool hall lighting…",
  };
  const card = (a, def) => `<div class="acard" style="--tint:${TINT[a]}">
    <div class="ah">${agentIcon(a, 32)}<div><div class="an">${AGENT[a]}${def ? '<span class="tag">Default</span>' : ""}</div><div class="as">${FORMAT[a]}</div></div></div>
    <pre class="snip">${snippet[a]}</pre>
    <div class="arow"><span>Model</span><span class="pop">${MODEL[a]} ${ui("chevronDown", 12)}</span></div>
  </div>`;
  const row = (title, sub, ctrl, last = false) =>
    `<div class="srow${last ? " last" : ""}"><div class="sm"><div class="stt">${title}</div>${sub ? `<div class="sss">${sub}</div>` : ""}</div>${ctrl}</div>`;
  const toggle = (on) => `<span class="toggle${on ? " on" : ""}"></span>`;
  const body = `
    <header class="ptitle"><h1>Agents</h1><p>Sotto writes each prompt the way its agent reads best. When it can't tell which agent you're in, it uses the default.</p></header>
    <div class="group">${row("Default agent", "For prompts said outside a known agent.", `<span class="pop">${agentIcon("claude-code", 16)} Claude Code ${ui("chevronDown", 12)}</span>`, true)}</div>
    <div class="agrid">${Object.keys(AGENT)
      .map((a) => card(a, a === "claude-code"))
      .join("")}</div>
    <h3 class="gh">How prompts are written</h3>
    <div class="group">
      ${row("Ask one question when it changes what gets built", "Only when the answer would change the plan. Otherwise Sotto writes the prompt straight away.", toggle(true))}
      ${row("Add a Done when section", "A short list the agent can check its work against.", toggle(true))}
      ${row("Keep my wording verbatim where possible", "Your phrases stay as you said them; Sotto only adds the precise terms.", toggle(false), true)}
    </div>`;
  return win("agents", body, { height: 1000 });
}

// ---------- Lexicon ----------
function lexicon() {
  const short = {
    "3d": "3D",
    audio: "Audio",
    backend: "Backend",
    dataviz: "Data viz",
    graphics: "Graphics",
    mobile: "Mobile",
    motion: "Motion",
    web: "Web",
  };
  const order = ["graphics", "web", "audio", "3d", "motion", "dataviz", "backend", "mobile"];
  const total = lexicons.reduce((a, l) => a + l.entries.length, 0);
  const chips = `<div class="chips"><span class="fchip">All <b>${total}</b></span>${order
    .map((f) => {
      const l = lexicons.find((x) => x.field === f);
      return l
        ? `<span class="fchip${f === "graphics" ? " on" : ""}">${short[f]} <b>${l.entries.length}</b></span>`
        : "";
    })
    .join("")}</div>`;
  const g = lexicons.find((l) => l.field === "graphics");
  const openId = "graphics/volumetric-light";
  const list = [
    g.entries.find((x) => x.id === openId),
    ...g.entries.filter((x) => x.id !== openId).slice(0, 4),
  ];
  const mine = [
    ["moss-runner", "Your game's repo name, so Sotto spells it the way the code does."],
    ["SpotLight", "three.js light type, written as one word."],
  ];
  const rows = list
    .map((t) =>
      t.id === openId
        ? `<div class="lrow open"><div class="lt">${esc(t.term)}</div><div class="ld">${esc(t.definition)}</div>
          <dl class="kv"><dt>Settles</dt><dd>${esc(t.settles)}</dd><dt>Then the agent</dt><dd>${esc(t.implies)}</dd>
          <dt>How people say it</dt><dd class="pills">${t.aliases
            .slice(0, 4)
            .map((a) => `<span>${esc(a)}</span>`)
            .join("")}</dd>
          <dt>Used when the repo has</dt><dd>${esc(t.stackHints.join(" · "))}</dd></dl></div>`
        : `<div class="lrow"><div class="lt">${esc(t.term)}</div><div class="ld">${esc(t.definition)}</div></div>`,
    )
    .join("");
  const body = `
    <header class="ptitle row"><div><h1>Lexicon</h1><p>Terms Sotto adds to a prompt when what you describe has a precise name. Each is underlined in the prompt.</p></div></header>
    <div class="toolbar"><span class="searchf wide">${ui("search", 15)}Search ${total} terms and phrases</span><span class="btn">${ui("plus", 14)}Add a term</span></div>
    <h3 class="gh">Your terms</h3>
    <div class="group">${mine
      .map(
        ([t, d], i) =>
          `<div class="lrow mine${i === mine.length - 1 ? " last" : ""}"><div class="lt">${t}</div><div class="ld">${d}</div></div>`,
      )
      .join("")}</div>
    <h3 class="gh">Expert terms</h3>
    ${chips}
    <div class="group">${rows}</div>`;
  return win("lexicon", body, { height: 1000 });
}

// ---------- Shortcuts ----------
function shortcuts() {
  const keys = (...k) =>
    `<span class="rec">${k.map((x) => `<span class="kcap">${x}</span>`).join("")}</span>`;
  const row = (title, sub, ctrl, last = false) =>
    `<div class="srow${last ? " last" : ""}"><div class="sm"><div class="stt">${title}</div>${sub ? `<div class="sss">${sub}</div>` : ""}</div>${ctrl}</div>`;
  const body = `
    <header class="ptitle"><h1>Shortcuts</h1><p>Click a shortcut, then press the keys you want.</p></header>
    <h3 class="gh">Talk</h3>
    <div class="group">
      ${row("Hold to talk", "Hold, speak, let go. Sotto writes the prompt.", keys("fn"))}
      ${row("Hands-free", "Double-tap the talk key to keep listening. Tap it again to finish.", `<span class="rec"><span class="kcap">fn</span><span class="kx">twice</span></span>`, true)}
    </div>
    <h3 class="gh">On the card</h3>
    <div class="group">
      ${row("Insert", "Paste the prompt into your agent.", keys("↩"))}
      ${row("Insert and send", "Paste it and press Return for you.", keys("⌘", "↩"))}
      ${row("Insert what I said", "Your words, lightly cleaned, without the prompt.", keys("⌥", "↩"))}
      ${row("Switch agent", "Rewrite the prompt for the next agent.", keys("⇥"), true)}
    </div>
    <div class="note">The talk key can be fn, or the right ⌥, ⌘ or ⌃ key.</div>`;
  return win("shortcuts", body, { height: 760 });
}

// ---------- Settings sheet ----------
const PANES = [
  ["general", "General", I.general],
  ["dictation", "Dictation", I.dictation],
  ["models", "Models", I.models],
  ["privacy", "Context & privacy", I.privacy],
  ["account", "Account", I.account],
];
function settings(pane) {
  const row = (title, sub, ctrl, last = false) =>
    `<div class="srow${last ? " last" : ""}"><div class="sm"><div class="stt">${title}</div>${sub ? `<div class="sss">${sub}</div>` : ""}</div>${ctrl}</div>`;
  const toggle = (on) => `<span class="toggle${on ? " on" : ""}"></span>`;
  const pop = (v) => `<span class="pop">${v} ${ui("chevronDown", 12)}</span>`;
  const status = (s, ok = true) => `<span class="status${ok ? " ok" : ""}"><i></i>${s}</span>`;
  const g = (title, inner) =>
    `${title ? `<h3 class="gh">${title}</h3>` : ""}<div class="group">${inner}</div>`;
  const content = {
    general: () =>
      g(
        "",
        row("Launch at login", "Open Sotto when you log in, ready in the menu bar.", toggle(true)) +
          row("Sounds", "A soft tick when Sotto starts and stops listening.", toggle(true), true),
      ) +
      g(
        "Appearance",
        row(
          "Theme",
          "Light, dark, or the same as your Mac.",
          '<span class="seg"><span>Light</span><span>Dark</span><span class="on">System</span></span>',
          true,
        ),
      ) +
      g(
        "Card",
        row(
          "Review before inserting",
          "Show the prompt first. Off, it lands as soon as it's ready.",
          toggle(true),
        ) +
          row(
            "Explain added terms",
            "Hover a term, or use ← →, to see what it means and why it's there.",
            toggle(true),
            true,
          ),
      ),
    dictation: () =>
      g(
        "Speech to text",
        `<div class="srow"><div class="sm"><div class="stt">Parakeet, on this Mac</div><div class="sss">NVIDIA Parakeet TDT 0.6B v3 through FluidAudio. Fast and private; audio never leaves this Mac.</div>
          <div class="dl"><div class="bar"><i style="width:62%"></i></div><span>Downloading · 372 of 600 MB</span></div></div><span class="btn">Pause</span></div>` +
          row(
            "Until it's ready",
            "Apple's on-device recogniser hears you in the meantime.",
            status("In use"),
          ) +
          row("Engine", "Parakeet on this Mac, Apple on this Mac, or a provider.", pop("Parakeet"), true),
      ) +
      g(
        "",
        row("Language", "Sotto listens in your Mac's language.", pop("English (US)")) +
          row(
            "Remove filler words",
            "Drop um, uh and repeated words before Sotto writes or types.",
            toggle(true),
          ) +
          row("Microphone", "Choose the input in Sound settings.", pop("MacBook Pro Microphone"), true),
      ),
    models: () =>
      g(
        "",
        row(
          "Compile with",
          "Auto uses the first model available below.",
          pop("Auto · Ollama qwen3:8b"),
          true,
        ),
      ) +
      g(
        "On this Mac",
        row("Ollama", "qwen3:8b · free, private, works offline", status("Detected · 640 ms"), true),
      ) +
      g(
        "Providers",
        row("Anthropic", "Key in your Keychain · Claude Sonnet 5.5", status("Tested · 1.2 s")) +
          row("OpenAI", "Paste a key to use OpenAI.", '<span class="btn">Add key</span>') +
          row(
            "Sotto Cloud",
            "Sign in and we run the model for you.",
            '<span class="btn primary">Sign in</span>',
            true,
          ),
      ),
    privacy: () =>
      g(
        "Context",
        row(
          "Agent sessions",
          "The last few turns of Claude Code and Codex sessions in this repo, so follow-ups make sense.",
          toggle(true),
        ) +
          row(
            "GitHub issues",
            "Look up issues and pull requests you mention by number, with gh.",
            toggle(false),
          ) +
          row(
            "Open files and repo",
            "The file names and stack Sotto needs to pick the right terms.",
            toggle(true),
            true,
          ),
      ) +
      g(
        "What is sent where",
        row(
          "Speech",
          "Parakeet and Apple run on this Mac. A provider hears the recording.",
          '<span class="muted">On this Mac</span>',
        ) +
          row(
            "Prompts",
            "With a hosted model, only the trimmed request for that prompt is sent to it.",
            '<span class="muted">Ollama, on this Mac</span>',
          ) +
          row(
            "Telemetry",
            "Sotto never sends telemetry and keeps keys only in your Keychain.",
            '<span class="muted">None</span>',
            true,
          ),
      ) +
      g(
        "",
        row(
          "History",
          "Everything you said and every prompt, kept on this Mac.",
          '<span class="btn danger">Clear history…</span>',
          true,
        ),
      ),
    account: () =>
      g(
        "",
        row("Alex Kim", "alex@hey.com · Signed in on this Mac", '<span class="btn">Sign out</span>', true),
      ),
  };
  const nav = PANES.map(
    ([k, label, icon]) => `<div class="nav${k === pane ? " on" : ""}">${icon}<span>${label}</span></div>`,
  ).join("");
  const title = PANES.find((p) => p[0] === pane)[1];
  return `<div class="scrim"></div><div class="sheet">${bloom()}
    <aside class="snav"><span class="searchf">${ui("search", 15)}Search settings</span><nav>${nav}</nav></aside>
    <div class="sbody"><div class="shead"><h2>${title}</h2><span class="x">${ui("close", 14)}</span></div><div class="sscroll">${content[pane]()}</div></div>
  </div>`;
}

const SCREENS = {
  "window-home": () => home({ open: "" }),
  "window-home-history": () => home({ open: "pool-hall", scroll: 640, stickyDay: "Today", height: 900 }),
  "window-agents": agents,
  "window-lexicon": lexicon,
  "window-shortcuts": shortcuts,
  "window-settings-general": () =>
    win("home", "", { sheet: settings("general") }).replace(
      '<main class="panel">',
      `<main class="panel">${homeBehind()}`,
    ),
  "window-settings-dictation": () =>
    win("home", "", { sheet: settings("dictation") }).replace(
      '<main class="panel">',
      `<main class="panel">${homeBehind()}`,
    ),
  "window-settings-models": () =>
    win("home", "", { sheet: settings("models") }).replace(
      '<main class="panel">',
      `<main class="panel">${homeBehind()}`,
    ),
  "window-settings-privacy": () =>
    win("home", "", { sheet: settings("privacy") }).replace(
      '<main class="panel">',
      `<main class="panel">${homeBehind()}`,
    ),
};
// the sheet sits over Home; reuse Home's content as the (dimmed) backdrop
function homeBehind() {
  const html = home({ open: "" });
  const at = html.indexOf('<div class="scroll"');
  const end = html.lastIndexOf("</main>");
  return html.slice(at, end);
}

module.exports = {
  SCREENS,
  win,
  home,
  agents,
  lexicon,
  shortcuts,
  settings,
  PANES,
  HISTORY,
  historyEntry,
  aura,
  agentChip,
  agentMark,
  TINT,
  AGENT,
};
