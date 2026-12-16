// v3.1 main window screens (DIRECTION-v3 §8) as HTML for render.cjs. Colours come from the generated
// `--window-*` tokens (design/web/tokens.css); layout and type are in screens.css.
// Agent icons are neutral stand-ins: the app shows each agent's real app icon from the system at runtime,
// and Sotto never draws another company's logo.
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

// ---------- glyphs (SF Symbols stand-ins, 1.5 pt strokes) ----------
const sv = (w, h, inner, extra = "") =>
  `<svg width="${w}" height="${h}" viewBox="0 0 ${w} ${h}" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" ${extra}>${inner}</svg>`;
const I = {
  home: sv(18, 18, '<path d="M3 8.2 9 3l6 5.2V15a1 1 0 0 1-1 1h-3v-4.5H7V16H4a1 1 0 0 1-1-1z"/>'),
  agents: sv(
    18,
    18,
    '<rect x="2.5" y="2.5" width="5.5" height="5.5" rx="1.6"/><rect x="10" y="2.5" width="5.5" height="5.5" rx="1.6"/><rect x="2.5" y="10" width="5.5" height="5.5" rx="1.6"/><rect x="10" y="10" width="5.5" height="5.5" rx="1.6"/>',
  ),
  lexicon: sv(
    18,
    18,
    '<path d="M4 3.5h8.5a1.5 1.5 0 0 1 1.5 1.5v10H5.5A1.5 1.5 0 0 1 4 13.5z"/><path d="M4 13.5A1.5 1.5 0 0 1 5.5 12H14"/>',
  ),
  shortcuts: sv(
    18,
    18,
    '<rect x="2" y="4.5" width="14" height="9.5" rx="2"/><path d="M5 7.6h.01M7.7 7.6h.01M10.3 7.6h.01M13 7.6h.01M5.5 10.9h7"/>',
  ),
  gear: sv(
    18,
    18,
    '<circle cx="9" cy="9" r="2.4"/><path d="M9 2.2v1.6M9 14.2v1.6M15.8 9h-1.6M3.8 9H2.2M13.8 4.2l-1.1 1.1M5.3 12.7l-1.1 1.1M13.8 13.8l-1.1-1.1M5.3 5.3 4.2 4.2"/><circle cx="9" cy="9" r="5"/>',
  ),
  search: sv(15, 15, '<circle cx="6.5" cy="6.5" r="4.8"/><path d="m10.2 10.2 3.3 3.3"/>'),
  more: sv(
    18,
    18,
    '<circle cx="4" cy="9" r="1.2" fill="currentColor" stroke="none"/><circle cx="9" cy="9" r="1.2" fill="currentColor" stroke="none"/><circle cx="14" cy="9" r="1.2" fill="currentColor" stroke="none"/>',
  ),
  check: sv(12, 12, '<path d="m2.5 6.3 2.4 2.4 4.6-5"/>', 'stroke-width="1.8"'),
  chev: sv(10, 10, '<path d="m2.5 3.8 2.5 2.5 2.5-2.5"/>', 'stroke-width="1.6"'),
  close: sv(14, 14, '<path d="m3 3 8 8M11 3l-8 8"/>', 'stroke-width="1.7"'),
  mic: sv(
    20,
    20,
    '<rect x="7" y="2.5" width="6" height="10" rx="3"/><path d="M4.5 9.5a5.5 5.5 0 0 0 11 0M10 15v2.5"/>',
  ),
  cpu: sv(
    20,
    20,
    '<rect x="5" y="5" width="10" height="10" rx="2"/><path d="M8 2.5V5M12 2.5V5M8 15v2.5M12 15v2.5M2.5 8H5M2.5 12H5M15 8h2.5M15 12h2.5"/>',
  ),
  branch: sv(
    20,
    20,
    '<circle cx="6" cy="4.5" r="2"/><circle cx="6" cy="15.5" r="2"/><circle cx="14" cy="7" r="2"/><path d="M6 6.5v7M14 9c0 3-8 2.5-8 4.5"/>',
  ),
  target: sv(20, 20, '<circle cx="10" cy="10" r="7"/><circle cx="10" cy="10" r="3"/>'),
  sliders: sv(
    18,
    18,
    '<path d="M3 5h7M14 5h1M3 13h1M8 13h7"/><circle cx="12" cy="5" r="2"/><circle cx="6" cy="13" r="2"/>',
  ),
  wave: sv(18, 18, '<path d="M2.5 9h1.5M6 6v6M9 3.5v11M12 6v6M14.5 9h1"/>'),
  cube: sv(18, 18, '<path d="M9 2.5 15 6v6l-6 3.5L3 12V6z"/><path d="M3 6l6 3.5L15 6M9 9.5v6"/>'),
  shield: sv(18, 18, '<path d="M9 2.5 14.5 4.5v4.2c0 3.3-2.3 5.8-5.5 6.8-3.2-1-5.5-3.5-5.5-6.8V4.5z"/>'),
  person: sv(
    18,
    18,
    '<circle cx="9" cy="9" r="6.5"/><circle cx="9" cy="7.3" r="2.3"/><path d="M4.8 13.8c1-1.6 2.5-2.4 4.2-2.4s3.2.8 4.2 2.4"/>',
  ),
  down: sv(14, 14, '<path d="M7 2.5v7M4 6.8 7 9.8l3-3M3 12h8"/>'),
  copy: sv(
    15,
    15,
    '<rect x="5" y="5" width="8" height="8" rx="2"/><path d="M10 5V3.5A1.5 1.5 0 0 0 8.5 2h-5A1.5 1.5 0 0 0 2 3.5v5A1.5 1.5 0 0 0 3.5 10H5"/>',
  ),
  plus: sv(14, 14, '<path d="M7 2.5v9M2.5 7h9"/>'),
  share: sv(18, 18, '<path d="M9 11.5V3M5.8 6 9 2.8 12.2 6M4 9.5v4.5a1 1 0 0 0 1 1h8a1 1 0 0 0 1-1V9.5"/>'),
};

// The Sotto lockup: the Settle mark and the outlined wordmark (design/logo).
const lockup = () => {
  const svg = fs.readFileSync(path.join(ROOT, "design/logo/lockup-mono-white.svg"), "utf8");
  return svg
    .replace(/<title>.*?<\/title>/, "")
    .replace(/#FFFFFF/g, "currentColor")
    .replace("<svg ", '<svg class="lockup" ');
};
const markSvg = () =>
  '<svg viewBox="3.5 13.5 58 38" width="20" height="13"><path d="M8 36 C12 12 20 12 24 36 C26.5 50 32 50 35 36 L40 36" fill="none" stroke="currentColor" stroke-width="7.25" stroke-linecap="round" stroke-linejoin="round"/><circle cx="54" cy="36" r="6.5" fill="var(--window-accent)"/></svg>';

// Neutral agent stand-ins: one distinct glyph each, on a quiet tile.
const tile = (bg, inner, fg = "#fff") =>
  `<svg viewBox="0 0 48 48" width="100%" height="100%"><rect width="48" height="48" rx="11" fill="${bg}"/><rect x=".75" y=".75" width="46.5" height="46.5" rx="10.3" fill="none" stroke="#fff" stroke-opacity=".14" stroke-width="1.5"/><g fill="none" stroke="${fg}" stroke-width="3.2" stroke-linecap="round" stroke-linejoin="round">${inner}</g></svg>`;
const AGENT_ICON = {
  "claude-code": tile("#2a2622", '<path d="M14 18l6 6-6 6M24 31h10"/>', "#f1e6d8"),
  codex: tile(
    "#101012",
    '<path d="M19 14c-4 0-4 3-4 6s-2 4-3 4c1 0 3 1 3 4s0 6 4 6M29 14c4 0 4 3 4 6s2 4 3 4c-1 0-3 1-3 4s0 6-4 6"/>',
  ),
  cursor: tile(
    "#1b1b1f",
    '<path d="M24 11l11 6.5v13L24 37l-11-6.5v-13z" stroke-width="2.6"/><path d="M13 17.5 24 24l11-6.5M24 24v13" stroke-width="2.6"/>',
  ),
  "gemini-cli": tile("#16223a", '<path d="M24 12l8 12-8 12-8-12z"/>', "#cfe0ff"),
  claude: tile("#efe6da", '<circle cx="24" cy="24" r="9"/>', "#5a4a3a"),
  chatgpt: tile("#f4f4f5", '<path d="M24 13l9.5 5.5v11L24 35l-9.5-5.5v-11z"/>', "#1a1a1a"),
};
const agentIcon = (k, size = 28) =>
  `<span class="aicon" style="width:${size}px;height:${size}px">${AGENT_ICON[k]}</span>`;

// ---------- history data: three compiled prompts (the examples), two dictations, one silent recording ----------
const HISTORY = [
  { day: "Today", time: "2:41 PM", kind: "prompt", id: "pool-hall-followup" },
  { day: "Today", time: "2:32 PM", kind: "prompt", id: "pool-hall" },
  {
    day: "Today",
    time: "1:15 PM",
    kind: "dictation",
    app: "Messages",
    text: "Running ten minutes late, start without me and I'll catch up on the notes.",
  },
  { day: "Today", time: "1:14 PM", kind: "silent" },
  {
    day: "Yesterday",
    time: "6:52 PM",
    kind: "dictation",
    app: "Mail",
    text: "Thanks, the build from this morning fixes it on my machine too. I'll close the issue once CI is green.",
  },
  { day: "Yesterday", time: "11:08 AM", kind: "prompt", id: "platformer-jump" },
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
const firstLines = (e) => {
  const flat = e.renders[e.agent].prompt.replace(/\n+/g, " ");
  return esc(flat);
};

// ---------- frame ----------
const NAV = [
  ["home", "Home"],
  ["agents", "Agents"],
  ["lexicon", "Lexicon"],
  ["shortcuts", "Shortcuts"],
];
function win(active, content, { height = 760, scroll = 0, sheet = "" } = {}) {
  const nav = NAV.map(
    ([k, label]) => `<div class="nav${k === active ? " on" : ""}">${I[k]}<span>${label}</span></div>`,
  ).join("");
  return `<div class="win" style="height:${height}px">
    <aside class="side">
      <div class="lights"><i></i><i></i><i></i></div>
      <div class="brand">${lockup()}</div>
      <nav>${nav}</nav>
      <div class="sp"></div>
      <div class="plan">
        <div class="pt">Your own model</div>
        <div class="ps">Ollama · qwen3:8b on this Mac. Free and private.</div>
        <div class="pbtn">Try Sotto Cloud</div>
      </div>
      <div class="acct"><span class="av">AK</span><div class="an"><b>Alex Kim</b><span>alex@hey.com</span></div><span class="gear">${I.gear}</span></div>
    </aside>
    <main class="panel"><div class="scroll" style="transform:translateY(${-scroll}px)">${content}</div></main>
    ${sheet}
  </div>`;
}

// ---------- Home ----------
function home({ open = "pool-hall", scroll = 0, height = 760 } = {}) {
  const t = totals();
  const mins = Math.round(t.seconds / 60);
  const stat = (label, n, unit) =>
    `<div class="stat"><div class="sl">${label}</div><div class="sn">${n}<span>${unit}</span></div></div>`;
  const step = (n, icon, title, sub, state) =>
    `<div class="step ${state}"><div class="sh"><span class="num">${n}</span>${
      state === "done"
        ? `<span class="tick">${I.check}</span>`
        : state === "next"
          ? '<span class="nextdot">Next</span>'
          : ""
    }</div><div class="si">${icon}</div><div class="st">${title}</div><div class="ss">${sub}</div></div>`;
  const rows = (day) =>
    HISTORY.filter((h) => h.day === day)
      .map((h) => {
        if (h.kind === "silent")
          return `<div class="hrow"><span class="ht">${h.time}</span><div class="hb"><div class="hs dim">Nothing heard · <span class="link">Try again</span></div></div></div>`;
        if (h.kind === "dictation")
          return `<div class="hrow"><span class="ht">${h.time}</span><div class="hb"><div class="hs">${esc(h.text)}</div></div></div>`;
        const e = ex(h.id);
        const chip = `<span class="chip">${agentIcon(e.agent, 14)}${AGENT[e.agent]} · ${esc(e.repo.name)}</span>`;
        if (h.id === open) {
          const tabs = Object.keys(AGENT)
            .map((a) => `<span class="${a === e.agent ? "on" : ""}">${AGENT[a]}</span>`)
            .join("");
          return `<div class="hrow open"><span class="ht">${h.time}</span><div class="hb">
            <div class="hs">${esc(M.cleanDictation(e.utterance))}</div>
            <div class="hp full">${promptHtml(e)}</div>
            <div class="hacts"><div class="seg">${tabs}</div><span class="sp"></span><span class="btn">${I.copy}Copy</span><span class="btn primary">Insert again</span></div>
          </div></div>`;
        }
        return `<div class="hrow"><span class="ht">${h.time}</span><div class="hb">
          <div class="hs">${esc(M.cleanDictation(e.utterance))}</div>
          <div class="hp"><div class="clamp2">${firstLines(e)}</div>${chip}</div>
        </div></div>`;
      })
      .join("");
  const n = HISTORY.length;
  const body = `
    <header class="hello">
      <h1>Hold <span class="key">fn</span> to prompt <span class="agents">${["claude-code", "codex", "cursor", "gemini-cli", "claude", "chatgpt"].map((k) => agentIcon(k)).join("")}</span></h1>
      <p>Anywhere else, it types what you say.</p>
    </header>
    <section class="stats">
      ${stat("Prompts written", t.prompts, "prompts")}
      ${stat("Terms added", t.terms, "terms")}
      ${stat("Words said", t.said, "words")}
      ${stat("Time saved", mins, "min")}
    </section>
    <section class="block">
      <div class="bh"><h2>Set up</h2><span class="muted">2 of 4 done</span></div>
      <div class="steps">
        ${step("01", I.mic, "Talk to your agent once", "Hold fn in Claude Code and say what you want built.", "done")}
        ${step("02", I.cpu, "Choose your model", "Ollama · qwen3:8b, on this Mac.", "done")}
        ${step("03", I.branch, "Connect GitHub", "Optional · better context from issues and pull requests.", "next")}
        ${step("04", I.target, "Pick your default agent", "For prompts said outside a known agent.", "")}
      </div>
    </section>
    <section class="block hist">
      <div class="bh"><h2>History</h2><span class="sp"></span><span class="round">${I.more}</span><span class="searchf">${I.search}Search ${n} prompts</span></div>
      <div class="day">Today</div>
      <div class="rows">${rows("Today")}</div>
      <div class="day">Yesterday</div>
      <div class="rows">${rows("Yesterday")}</div>
    </section>`;
  return win("home", body, { height, scroll });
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
  const card = (a, def) => `<div class="acard">
    <div class="ah">${agentIcon(a, 32)}<div><div class="an">${AGENT[a]}${def ? '<span class="tag">Default</span>' : ""}</div><div class="as">${FORMAT[a]}</div></div></div>
    <pre class="snip">${snippet[a]}</pre>
    <div class="arow"><span>Model</span><span class="pop">${MODEL[a]} ${I.chev}</span></div>
  </div>`;
  const row = (title, sub, ctrl, last = false) =>
    `<div class="srow${last ? " last" : ""}"><div class="sm"><div class="stt">${title}</div>${sub ? `<div class="sss">${sub}</div>` : ""}</div>${ctrl}</div>`;
  const toggle = (on) => `<span class="toggle${on ? " on" : ""}"></span>`;
  const body = `
    <header class="ptitle"><h1>Agents</h1><p>Sotto writes each prompt the way its agent reads best. When it can't tell which agent you're in, it uses the default.</p></header>
    <div class="group">${row("Default agent", "For prompts said outside a known agent.", `<span class="pop">${agentIcon("claude-code", 16)} Claude Code ${I.chev}</span>`, true)}</div>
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
    <div class="toolbar"><span class="searchf wide">${I.search}Search ${total} terms and phrases</span><span class="btn">${I.plus}Add a term</span></div>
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
  ["general", "General", I.sliders],
  ["dictation", "Dictation", I.wave],
  ["models", "Models", I.cube],
  ["privacy", "Context & privacy", I.shield],
  ["account", "Account", I.person],
];
function settings(pane) {
  const row = (title, sub, ctrl, last = false) =>
    `<div class="srow${last ? " last" : ""}"><div class="sm"><div class="stt">${title}</div>${sub ? `<div class="sss">${sub}</div>` : ""}</div>${ctrl}</div>`;
  const toggle = (on) => `<span class="toggle${on ? " on" : ""}"></span>`;
  const pop = (v) => `<span class="pop">${v} ${I.chev}</span>`;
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
  return `<div class="scrim"></div><div class="sheet">
    <aside class="snav"><span class="searchf">${I.search}Search settings</span><nav>${nav}</nav></aside>
    <div class="sbody"><div class="shead"><h2>${title}</h2><span class="x">${I.close}</span></div><div class="sscroll">${content[pane]()}</div></div>
  </div>`;
}

const SCREENS = {
  "window-home": () => home({ open: "" }),
  "window-home-history": () => home({ open: "pool-hall", scroll: 505 }),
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

module.exports = { SCREENS, markSvg, AGENT_ICON, I, ex, promptHtml, HISTORY };
