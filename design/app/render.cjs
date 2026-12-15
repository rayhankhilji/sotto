// Renders the app mockups at true macOS point sizes to PNG @2x, light and dark.
// Content is real: prompts come from design/examples/examples.json (produced by the compiler, see SPEC.md),
// lexicon entries from lexicons/*.json.
// Run: node design/app/render.cjs [screen-id ...]
const fs = require("node:fs");
const path = require("node:path");
const { chromium } = require("playwright");

const ROOT = path.join(__dirname, "../..");
const OUT = path.join(__dirname, "png");
const examples = JSON.parse(fs.readFileSync(path.join(ROOT, "design/examples/examples.json"), "utf8"));
const LEXDIR = process.env.LEXICONS ?? path.join(ROOT, "lexicons");
const lexicons = fs
  .readdirSync(LEXDIR)
  .filter((f) => f.endsWith(".json") && !f.includes("schema"))
  .map((f) => JSON.parse(fs.readFileSync(path.join(LEXDIR, f), "utf8")));
const ex = (id) => {
  const e = examples.find((x) => x.id === id);
  if (!e) throw new Error(`missing example ${id}`);
  return e;
};

const esc = (s) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");

// ---------- icons (stand-ins for SF Symbols; the SPEC names the symbol to use) ----------
const icon = (d, size = 16, extra = "") =>
  `<svg class="i" width="${size}" height="${size}" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" ${extra}>${d}</svg>`;
const I = {
  check: icon('<path d="M3.5 8.5l3 3 6-7"/>'),
  checkCircle: icon('<circle cx="8" cy="8" r="6.25"/><path d="M5.2 8.2l2 2 3.8-4.2"/>'),
  warn: icon(
    '<path d="M8 2.2l6.2 11H1.8z"/><path d="M8 6.5v3"/><circle cx="8" cy="11.4" r=".5" fill="currentColor"/>',
  ),
  mic: icon(
    '<rect x="5.5" y="1.8" width="5" height="8" rx="2.5"/><path d="M3.2 7.5a4.8 4.8 0 009.6 0M8 12.3v2"/>',
  ),
  hand: icon('<circle cx="8" cy="3" r="1.3"/><path d="M3 5.8h10M8 5.8v4M5.5 14l2.5-4 2.5 4"/>'),
  clock: icon('<circle cx="8" cy="8" r="6.25"/><path d="M8 4.5V8l2.3 1.5"/>'),
  cpu: icon(
    '<rect x="3.5" y="3.5" width="9" height="9" rx="1.5"/><path d="M6 1.5v2M10 1.5v2M6 12.5v2M10 12.5v2M1.5 6h2M1.5 10h2M12.5 6h2M12.5 10h2"/>',
  ),
  book: icon('<path d="M3 2.5h7.5a2 2 0 012 2v9H5a2 2 0 01-2-2z"/><path d="M3 11.5a2 2 0 012-2h7.5"/>'),
  gear: icon(
    '<circle cx="8" cy="8" r="2.2"/><path d="M8 1.5v1.7M8 12.8v1.7M14.5 8h-1.7M3.2 8H1.5M12.6 3.4l-1.2 1.2M4.6 11.4l-1.2 1.2M12.6 12.6l-1.2-1.2M4.6 4.6L3.4 3.4"/>',
  ),
  copy: icon(
    '<rect x="5.5" y="5.5" width="8" height="8" rx="1.5"/><path d="M10.5 3.5V3a1.5 1.5 0 00-1.5-1.5H4A1.5 1.5 0 002.5 3v5A1.5 1.5 0 004 9.5h.5"/>',
  ),
  key: icon('<circle cx="5" cy="10.5" r="2.8"/><path d="M7 8.5l6-6M11 4.5l1.8 1.8M9.5 6l1.3 1.3"/>'),
  cloud: icon('<path d="M4.5 12.5h7a3 3 0 00.4-6 4 4 0 00-7.7 1A2.5 2.5 0 004.5 12.5z"/>'),
  laptop: icon('<rect x="3" y="3.5" width="10" height="7" rx="1"/><path d="M1.5 12.5h13"/>'),
  chevron: icon('<path d="M6 4l4 4-4 4"/>', 12),
  search: icon('<circle cx="7" cy="7" r="4.5"/><path d="M10.5 10.5l3.5 3.5"/>'),
  arrowUp: icon('<path d="M8 13V3M4 7l4-4 4 4"/>'),
  plus: icon('<path d="M8 3v10M3 8h10"/>'),
  link: icon('<path d="M6.5 9.5l3-3M7 4.5l1-1a2.5 2.5 0 013.5 3.5l-1 1M9 11.5l-1 1A2.5 2.5 0 014.5 9l1-1"/>'),
};

const mark = (size = 18, cls = "") =>
  `<svg class="mark ${cls}" width="${size}" height="${size}" viewBox="0 0 64 64"><path d="M8 19 L45.5 30.6 M8 45 L45.5 33.4" fill="none" stroke="currentColor" stroke-width="5.5" stroke-linecap="round"/><circle class="pt" cx="55" cy="32" r="4.75"/></svg>`;

const kc = (k) => `<span class="kc">${k}</span>`;
const hint = (k, label) => `<span class="hint">${kc(k)}${label ? `<span>${label}</span>` : ""}</span>`;

// ---------- prompt rendering with term highlights ----------
const TARGETS = [
  ["claude-code", "Claude"],
  ["codex", "Codex"],
  ["cursor", "Cursor"],
  ["gemini-cli", "Gemini"],
];
const APP_NAMES = {
  "claude-code": "Claude Code",
  codex: "Codex",
  cursor: "Cursor",
  "gemini-cli": "Gemini CLI",
};

function promptHtml(e, target, focusTerm) {
  let html = esc(e.renders[target].prompt);
  for (const t of e.terms ?? []) {
    const cls = focusTerm === t.term ? "term focus" : "term";
    const at = html.toLowerCase().indexOf(esc(t.term).toLowerCase());
    if (at < 0) continue;
    const found = html.slice(at, at + esc(t.term).length);
    html = `${html.slice(0, at)}<span class="${cls}" tabindex="0">${found}</span>${html.slice(at + found.length)}`;
  }
  return html;
}

function fidelityLine(e, target) {
  const f = e.renders[target].fidelity;
  const n = (e.terms ?? []).length;
  const phrases = e.intent.specifics.length;
  if (!f.specificsPreserved || f.untracedClaims.length || f.ungroundedTerms.length) {
    return `<span class="fid bad">${I.warn}One of your phrases changed. Check before sending.</span>`;
  }
  const terms = n === 0 ? "No terms added" : `<b class="sig">●</b> ${n} ${n === 1 ? "term" : "terms"} added`;
  const words =
    phrases === 0 ? "your words checked" : `${phrases} ${phrases === 1 ? "phrase" : "phrases"} kept`;
  return `<span class="fid">${terms} · ${words}</span>`;
}

function chips(active, size = "") {
  return `<div class="chips ${size}" role="tablist">${TARGETS.map(
    ([id, label]) => `<span class="chip${id === active ? " on" : ""}" role="tab">${label}</span>`,
  ).join("")}</div>`;
}

// ---------- overlay states ----------
const ctxLine = (e) => `<span class="ctx">${APP_NAMES[e.agent]} · ${esc(e.repo.name)}</span>`;

function overlayHeader(e, status, markCls = "") {
  return `<div class="ov-head">${mark(18, markCls)}<span class="status">${status}</span>${ctxLine(e)}</div>`;
}

function overlayListening() {
  const e = ex("pool-hall");
  const words = e.utterance.split(" ");
  const shown = words.slice(0, 44);
  const last = shown.pop();
  return `<div class="overlay" style="width:560px">
    ${overlayHeader(e, "Listening", "live")}
    <div class="spoken"><div class="spoken-inner">${esc(shown.join(" "))} <span class="now">${esc(last ?? "")}</span></div></div>
    <div class="ov-foot">${hint("fn", "Release to compile")}${hint("esc", "Cancel")}</div>
  </div>`;
}

function overlayCompiling() {
  const e = ex("pool-hall");
  return `<div class="overlay" style="width:560px">
    ${overlayHeader(e, "Compiling", "busy")}
    <div class="spoken dim"><div class="spoken-inner">${esc(e.utterance)}</div></div>
    <div class="stages">
      <span class="stage done">${I.check}Read pool-hall</span>
      <span class="stage done">${I.check}2 terms to consider</span>
      <span class="stage now"><i class="pulse"></i>Working out what you mean</span>
      <span class="elapsed">0.9 s</span>
    </div>
  </div>`;
}

function overlayQuestion() {
  const e = ex("share-question");
  const q = e.question;
  return `<div class="overlay" style="width:560px">
    ${overlayHeader(e, "One question")}
    <div class="q">${esc(q.question)}</div>
    <div class="why">${esc(q.why)}</div>
    <div class="opts">${q.options.map((o, i) => `<div class="opt${i === 0 ? " hover" : ""}">${kc(String(i + 1))}<span>${esc(o)}</span></div>`).join("")}</div>
    <div class="ov-foot">${hint(`1–${q.options.length}`, "Choose")}${hint("esc", "Cancel")}</div>
  </div>`;
}

function overlayReady({ target = "claude-code", gloss = false, edit = false } = {}) {
  const e = ex("pool-hall");
  const t = e.terms[0];
  const pop = gloss
    ? `<div class="gloss">
        <div class="g-term">${esc(t.term)}</div>
        <div class="g-def">${esc(t.gloss)}</div>
        <div class="g-k">Settles</div><div class="g-v">${esc(t.settles)}</div>
        <div class="g-k">You said</div><div class="g-v mono">“${esc(t.replaces)}”</div>
      </div>`
    : "";
  const foot = edit
    ? `${hint("⌘↩", "Insert and send")}${hint("esc", "Stop editing")}`
    : `${hint("↩", "Insert")}${hint("⌘↩", "Insert and send")}${hint("E", "Edit")}${hint("esc", "")}`;
  return `<div class="overlay ready" style="width:560px">
    <div class="ov-head">${chips(target)}<span class="ctx">${esc(e.repo.name)} · ${esc(e.repo.stack[0])}</span></div>
    <div class="well${edit ? " editing" : ""}"><pre class="prompt">${promptHtml(e, target, gloss ? t.term : undefined)}${edit ? '<span class="caret"></span>' : ""}</pre></div>
    <div class="ov-foot">${fidelityLine(e, target)}<span class="sp"></span>${foot}</div>
    ${pop}
  </div>`;
}

function overlayInserted() {
  return `<div class="pill">${I.checkCircle}<span>Inserted into Claude Code</span></div>`;
}

function overlayError() {
  const e = ex("pool-hall");
  return `<div class="overlay" style="width:560px">
    <div class="ov-head"><span class="err-i">${I.warn}</span><span class="status">Couldn't reach OpenRouter</span>${ctxLine(e)}</div>
    <p class="err-body">No response after 20 seconds. Your words are kept, so nothing is lost. Try again, or insert what you said as plain text.</p>
    <div class="ov-foot"><span class="btn">Insert what I said</span><span class="btn">Open Settings</span><span class="sp"></span>${hint("↩", "Try again")}${hint("esc", "")}</div>
  </div>`;
}

// ---------- backdrop: a plain terminal, so the glass has something to sit on ----------
const BACKDROPS = {
  "pool-hall": `<span class="tp">~/code/pool-hall</span> <span class="tg">main</span> $ npm run dev

  VITE v7.1.3  ready in 412 ms

  ➜  Local:   http://localhost:5173/
  ➜  press h + enter to show help

<span class="tp">~/code/pool-hall</span> <span class="tg">main</span> $ git log --oneline -3
4e1c2a9 Add table lamps and cue rack
b07d1f3 Load pool table GLB, felt material
91aa0e2 First person camera and room shell

<span class="tp">~/code/pool-hall</span> <span class="tg">main</span> $ <span class="cursor"></span>`,
  listkeeper: `<span class="tp">~/code/listkeeper</span> <span class="tg">main</span> $ npm run dev

  ▲ Next.js 16.0.2
  - Local:        http://localhost:3000

<span class="tp">~/code/listkeeper</span> <span class="tg">main</span> $ git log --oneline -3
8c41d07 Reorder items by drag
2f9e6b1 Lists page with Postgres storage
d03a7c5 Email sign-in

<span class="tp">~/code/listkeeper</span> <span class="tg">main</span> $ <span class="cursor"></span>`,
};

function terminal(body, tall = false, repo = "pool-hall") {
  return `<div class="desk${tall ? " tall" : ""}"><div class="term-win">
    <div class="tw-bar"><i></i><i></i><i></i><span>${repo} — zsh — 112×34</span></div>
    <pre class="tw-body">${BACKDROPS[repo]}</pre>
  </div>${body}</div>`;
}

// ---------- main window ----------
function windowFrame(active, toolbar, content, { width = 1040, height = 660 } = {}) {
  const items = [
    ["history", "History", I.clock],
    ["models", "Models", I.cpu],
    ["lexicon", "Lexicon", I.book],
    ["settings", "Settings", I.gear],
  ];
  return `<div class="win" style="width:${width}px;height:${height}px">
    <aside class="side"><div class="lights"><i></i><i></i><i></i></div>
      <nav>${items.map(([id, l, ic]) => `<a class="${id === active ? "on" : ""}">${ic}<span>${l}</span></a>`).join("")}</nav>
      <div class="side-foot">${mark(14)}<span>Hold fn to talk</span></div>
    </aside>
    <section class="main"><header class="tb">${toolbar}</header><div class="content">${content}</div></section>
  </div>`;
}

function historyWindow() {
  const order = ["pool-hall-followup", "pool-hall", "platformer-jump"];
  const times = { "pool-hall-followup": "14:41", "pool-hall": "14:32", "platformer-jump": "11:08" };
  const list = order
    .map((id, i) => {
      const e = ex(id);
      return `<div class="h-item${i === 1 ? " on" : ""}">
        <div class="h-out">${esc(e.intent.outcome)}</div>
        <div class="h-said">“${esc(e.utterance)}”</div>
        <div class="h-meta">${APP_NAMES[e.agent]} · ${esc(e.repo.name)} · ${times[id]}</div>
      </div>`;
    })
    .join("");
  const e = ex("pool-hall");
  const detail = `<div class="h-detail">
    <div class="label">You said</div>
    <p class="said">${esc(e.utterance)}</p>
    <div class="card">
      <div class="card-head">${chips("codex", "sm")}<span class="sp"></span><span class="btn sm">${I.copy}Copy</span><span class="btn sm">Insert again</span></div>
      <pre class="prompt">${promptHtml(e, "codex")}</pre>
      <div class="card-foot">${fidelityLine(e, "codex")}</div>
    </div>
  </div>`;
  return windowFrame(
    "history",
    `<span class="tb-title">History</span><span class="sp"></span><span class="search">${I.search}<span>Search what you said</span></span>`,
    `<div class="split"><div class="h-list"><div class="day">Today</div>${list}</div>${detail}</div>`,
  );
}

function modelsWindow() {
  const row = (ic, name, sub, status, cls = "") =>
    `<div class="row ${cls}"><span class="r-ic">${ic}</span><div class="r-main"><div class="r-name">${name}</div><div class="r-sub">${sub}</div></div>${status}</div>`;
  const ok = (t) => `<span class="st ok"><i></i>${t}</span>`;
  const off = (t) => `<span class="st"><i></i>${t}</span>`;
  return windowFrame(
    "models",
    `<span class="tb-title">Models</span>`,
    `<div class="pane">
      <div class="group-title">Compile with</div>
      <div class="group">
        <div class="row"><div class="r-main"><div class="r-name">Model</div><div class="r-sub">Auto uses the first available model in the order below.</div></div><span class="select">Auto <small>· Ollama, qwen3:8b</small></span></div>
      </div>
      <div class="group-title">Providers <span class="gt-sub">Drag to reorder</span></div>
      <div class="group">
        ${row(I.laptop, "Ollama", "On this Mac · qwen3:8b · nothing leaves your machine", ok("Detected · 640 ms"))}
        ${row(I.key, "OpenRouter", "Key in Keychain · anthropic/claude-sonnet-5-5", ok("Tested · 1.2 s"))}
        ${row(I.cloud, "Sotto Cloud", "Hosted by us. Sign in to use it.", `<span class="btn sm">Sign in</span>`)}
        ${row(I.key, "Anthropic, OpenAI, Groq, Gemini", "Paste a key to add one", `<span class="btn sm">${I.plus}Add key</span>`)}
        ${row(I.link, "OpenAI-compatible URL", "LM Studio or any server on your network", off("Not set"))}
      </div>
      <div class="group-title">Speech to text</div>
      <div class="group">
        <div class="row"><div class="r-main"><div class="r-name">Recogniser</div><div class="r-sub">Apple's on-device recogniser keeps audio on this Mac.</div></div><span class="select">On this Mac</span></div>
      </div>
    </div>`,
  );
}

function lexiconWindow() {
  const lex = lexicons[0];
  const entry = lex.entries.find((x) => x.id === "graphics/coyote-time") ?? lex.entries[0];
  const at = lex.entries.indexOf(entry);
  const from = Math.max(0, Math.min(at - 6, lex.entries.length - 16));
  const list = lex.entries
    .slice(from, from + 16)
    .map(
      (x) =>
        `<div class="lx-item${x.id === entry.id ? " on" : ""}"><span class="t">${esc(x.term)}</span></div>`,
    )
    .join("");
  return windowFrame(
    "lexicon",
    `<span class="tb-title">Lexicon</span><span class="sp"></span><span class="search">${I.search}<span>Search terms and phrases</span></span>`,
    `<div class="split lx">
      <div class="lx-fields"><div class="day">Fields</div>${lexicons.map((l, i) => `<div class="lx-item${i === 0 ? " on" : ""}"><span class="t">${esc(l.title)}</span><small>${l.entries.length}</small></div>`).join("")}</div>
      <div class="lx-list">${list}</div>
      <div class="lx-detail">
        <div class="lx-term">${esc(entry.term)}</div>
        <p class="lx-def">${esc(entry.definition)}</p>
        <div class="label">Settles</div><p>${esc(entry.settles)}</p>
        <div class="label">What the agent should do</div><p>${esc(entry.implies)}</p>
        <div class="label">How people say it</div>
        <div class="aliases">${entry.aliases.map((a) => `<span class="alias">${esc(a)}</span>`).join("")}</div>
        <div class="label">Used when the repo has</div><p class="mono-s">${entry.stackHints.map(esc).join(", ")}</p>
        <div class="label">Sources</div>${entry.sources.map((s) => `<p class="src">${esc(s.replace(/^https?:\/\//, ""))}</p>`).join("")}
      </div>
    </div>`,
  );
}

function settingsWindow() {
  const toggle = (on) => `<span class="toggle${on ? " on" : ""}"><i></i></span>`;
  const row = (name, sub, ctl) =>
    `<div class="row"><div class="r-main"><div class="r-name">${name}</div>${sub ? `<div class="r-sub">${sub}</div>` : ""}</div>${ctl}</div>`;
  return windowFrame(
    "settings",
    `<span class="tb-title">Settings</span>`,
    `<div class="pane">
      <div class="group-title">Talking</div>
      <div class="group">
        ${row("Hotkey", "Hold to talk, release to compile.", `<span class="kc lg">fn</span><span class="btn sm">Change</span>`)}
        ${row("Open at login", "", toggle(true))}
      </div>
      <div class="group-title">Prompts</div>
      <div class="group">
        ${row("Default target", "Used when Sotto can't tell which agent you're talking to.", `<span class="select">Claude Code</span>`)}
        ${row("Explain added terms", "Show what each highlighted term means and the decision it settles.", toggle(true))}
      </div>
      <div class="group-title">What Sotto reads</div>
      <div class="group">
        ${row("Agent sessions", "The last few turns of Claude Code and Codex sessions for the current repo, so follow-ups make sense. Read on this Mac only.", toggle(true))}
        ${row("GitHub issues", "Look up issues and pull requests you mention by number, using gh.", toggle(false))}
      </div>
      <p class="privacy">Your repo, sessions and words stay on this Mac. When you use a hosted model, only the trimmed request for that prompt is sent. Sotto never sends telemetry and never stores keys outside your Keychain.</p>
    </div>`,
  );
}

// ---------- onboarding ----------
function onboarding(step, body, primary, { secondary = "", disabled = false } = {}) {
  const dots = [1, 2, 3, 4, 5]
    .map((n) => `<i class="${n === step ? "on" : n < step ? "done" : ""}"></i>`)
    .join("");
  return `<div class="win onb" style="width:600px;height:${step === 5 ? 600 : 520}px">
    <div class="lights"><i></i><i></i><i></i></div>
    <div class="onb-body">${body}</div>
    <footer class="onb-foot"><span class="dots">${dots}</span><span class="sp"></span>${secondary ? `<span class="btn">${secondary}</span>` : ""}<span class="btn primary${disabled ? " disabled" : ""}">${primary}</span></footer>
  </div>`;
}

function onbWelcome() {
  return onboarding(
    1,
    `<div class="welcome">${mark(56)}<h1>Say it loosely.<br>Send it precisely.</h1>
      <p>Hold a key and say what you want, the way you'd say it to a friend. Sotto reads your repo, works out what you mean, and writes the prompt a specialist would, for the agent you're using.</p></div>`,
    "Get started",
  );
}

function onbPermissions() {
  return onboarding(
    2,
    `<h2>Two permissions</h2><p class="lede">Sotto needs to hear you and to type where your cursor is. Nothing is recorded when you're not holding the key.</p>
     <div class="group">
      <div class="row tall"><span class="r-ic">${I.mic}</span><div class="r-main"><div class="r-name">Microphone</div><div class="r-sub">To hear you while you hold the key.</div></div><span class="st ok"><i></i>Allowed</span></div>
      <div class="row tall"><span class="r-ic">${I.hand}</span><div class="r-main"><div class="r-name">Accessibility</div><div class="r-sub">To put the prompt into Claude Code, Codex, Cursor or your terminal.</div></div><span class="st wait"><i></i>Waiting for System Settings</span></div>
     </div>
     <p class="note">Turn on Sotto in System Settings › Privacy & Security › Accessibility. This page updates on its own.</p>`,
    "Continue",
    { secondary: "Open System Settings", disabled: true },
  );
}

function onbHotkey() {
  return onboarding(
    3,
    `<h2>Your key</h2><p class="lede">Hold it and talk. Let go and Sotto compiles. Try it now.</p>
     <div class="hk"><span class="kc xl pressed">fn</span><div class="hk-state">${I.check}Got it. Released after 1.4 s.</div></div>
     <div class="seg"><span class="on">fn</span><span>Right ⌥</span><span>Right ⌘</span><span>Record another…</span></div>`,
    "Continue",
  );
}

function onbModel() {
  const opt = (on, ic, name, sub, tag = "") =>
    `<div class="choice${on ? " on" : ""}"><span class="radio"></span><span class="r-ic">${ic}</span><div class="r-main"><div class="r-name">${name}${tag}</div><div class="r-sub">${sub}</div></div></div>`;
  return onboarding(
    4,
    `<h2>Pick a model</h2><p class="lede">Any model works. You can change this any time in Models.</p>
     ${opt(true, I.laptop, "Ollama on this Mac", "qwen3:8b is installed. Free, private, works offline.", '<span class="tag">Found</span>')}
     ${opt(false, I.key, "Paste an API key", "OpenRouter, Anthropic, OpenAI, Groq or Gemini. Stored in your Keychain.")}
     ${opt(false, I.cloud, "Sotto Cloud", "Sign in and we run the model for you. Free to start.")}`,
    "Continue",
  );
}

function onbFirst() {
  const e = ex("platformer-jump");
  return onboarding(
    5,
    `<h2>Try one</h2><p class="lede">Hold <span class="kc">fn</span> and describe a change to one of your projects.</p>
     <p class="said sm">“${esc(e.utterance)}”</p>
     <div class="card mini"><div class="card-head">${chips("cursor", "sm")}</div><pre class="prompt sm">${promptHtml(e, "cursor")}</pre><div class="card-foot">${fidelityLine(e, "cursor")}</div></div>`,
    "Done",
    { secondary: "Try another" },
  );
}

// ---------- menu bar ----------
function menubar() {
  const recent = ["pool-hall-followup", "pool-hall", "platformer-jump"].map((id) => ex(id).intent.outcome);
  return `<div class="mb-wrap"><div class="mb-bar"><span class="mb-item on">${mark(16, "tpl")}</span><span class="mb-item">Tue 15 Dec 14:44</span></div>
    <div class="menu">
      <div class="m-head">${mark(14)}<span>Ready · hold fn to talk</span></div>
      <div class="m-sep"></div>
      <div class="m-label">Recent</div>
      ${recent.map((r) => `<div class="m-item"><span class="trunc">${esc(r)}</span></div>`).join("")}
      <div class="m-sep"></div>
      <div class="m-item"><span>Target</span><span class="sp"></span><span class="m-dim">Auto · Claude Code</span>${I.chevron}</div>
      <div class="m-item"><span>Model</span><span class="sp"></span><span class="m-dim">qwen3:8b</span>${I.chevron}</div>
      <div class="m-sep"></div>
      <div class="m-item hover"><span>Open Sotto</span></div>
      <div class="m-item"><span>Settings…</span><span class="sp"></span><span class="m-dim">⌘,</span></div>
      <div class="m-sep"></div>
      <div class="m-item"><span>Quit Sotto</span><span class="sp"></span><span class="m-dim">⌘Q</span></div>
    </div></div>`;
}

const SCREENS = {
  "overlay-listening": () => terminal(`<div class="ov-slot">${overlayListening()}</div>`),
  "overlay-compiling": () => terminal(`<div class="ov-slot">${overlayCompiling()}</div>`),
  "overlay-question": () => terminal(`<div class="ov-slot">${overlayQuestion()}</div>`, false, "listkeeper"),
  "overlay-ready": () => terminal(`<div class="ov-slot">${overlayReady()}</div>`, true),
  "overlay-ready-codex": () =>
    terminal(`<div class="ov-slot">${overlayReady({ target: "codex" })}</div>`, true),
  "overlay-gloss": () => terminal(`<div class="ov-slot">${overlayReady({ gloss: true })}</div>`, true),
  "overlay-edit": () => terminal(`<div class="ov-slot">${overlayReady({ edit: true })}</div>`, true),
  "overlay-inserted": () => terminal(`<div class="ov-slot">${overlayInserted()}</div>`),
  "overlay-error": () => terminal(`<div class="ov-slot">${overlayError()}</div>`),
  "window-history": historyWindow,
  "window-models": modelsWindow,
  "window-lexicon": lexiconWindow,
  "window-settings": settingsWindow,
  "onboarding-1-welcome": onbWelcome,
  "onboarding-2-permissions": onbPermissions,
  "onboarding-3-hotkey": onbHotkey,
  "onboarding-4-model": onbModel,
  "onboarding-5-first": onbFirst,
  "menubar-menu": menubar,
};

const css = fs.readFileSync(path.join(__dirname, "mockup.css"), "utf8");
const tokens = fs.readFileSync(path.join(ROOT, "design/web/tokens.css"), "utf8");
const fonts = `
@font-face{font-family:"Spline Sans Mono";src:url("file://${ROOT}/design/fonts/spline-sans-mono/SplineSansMono-Variable.ttf");font-weight:300 700}
@font-face{font-family:"SF Stand-in";src:url("file://${__dirname}/assets/inter-stand-in.woff2");font-weight:100 900}`;

(async () => {
  fs.mkdirSync(OUT, { recursive: true });
  const only = process.argv.slice(2);
  const browser = await chromium.launch();
  const page = await browser.newPage({ deviceScaleFactor: 2, viewport: { width: 1200, height: 900 } });
  for (const [id, fn] of Object.entries(SCREENS)) {
    if (only.length && !only.includes(id)) continue;
    for (const mode of ["light", "dark"]) {
      const html = `<!doctype html><html data-theme="${mode}"><meta charset="utf-8"><style>${fonts}${tokens}${css}</style><body><div id="shot">${fn()}</div></body></html>`;
      const file = path.join(require("node:os").tmpdir(), `sotto-mock-${id}-${mode}.html`);
      fs.writeFileSync(file, html);
      await page.goto(`file://${file}`);
      await page.evaluate(() => document.fonts.ready);
      // Anchor the gloss popover to its term: above it, left edges aligned, 8 pt gap.
      await page.evaluate(() => {
        const g = document.querySelector(".gloss");
        const t = document.querySelector(".term.focus");
        const host = g?.offsetParent;
        if (!g || !t || !host) return;
        const tr = t.getBoundingClientRect();
        const hr = host.getBoundingClientRect();
        g.style.left = `${tr.left - hr.left - 4}px`;
        g.style.top = `${tr.top - hr.top - g.offsetHeight - 8}px`;
      });
      await page
        .locator("#shot > *")
        .first()
        .screenshot({ path: path.join(OUT, `${id}-${mode}.png`), omitBackground: true });
    }
  }
  await browser.close();
})();
