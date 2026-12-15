// Renders the v2 mockups to PNG @2x, light and dark, at true macOS point sizes.
// Overlay states are frozen frames of the motion prototype (prototype/instrument.html?state=…), so the
// mockups and the motion can never disagree. Window, onboarding and menu bar are built here from
// screens.css. Content is real: prompts and questions from design/examples/examples.json, terms from
// lexicons/*.json.
//   node design/app/render.cjs [name-prefix …]
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { chromium } = require("playwright");

const ROOT = path.join(__dirname, "../..");
const OUT = path.join(__dirname, "png");
const PROTO = path.join(__dirname, "prototype/instrument.html");
require("./prototype/motion.js");
const M = globalThis.SottoMotion;
const examples = JSON.parse(fs.readFileSync(path.join(ROOT, "design/examples/examples.json"), "utf8"));
const lexicons = fs
  .readdirSync(path.join(ROOT, "lexicons"))
  .filter((f) => f.endsWith(".json") && !f.includes("schema"))
  .map((f) => JSON.parse(fs.readFileSync(path.join(ROOT, "lexicons", f), "utf8")));
const ex = (id) => {
  const e = examples.find((x) => x.id === id);
  if (!e) throw new Error(`missing example ${id}`);
  return e;
};
const esc = (s) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
const APP = { "claude-code": "Claude Code", codex: "Codex", cursor: "Cursor", "gemini-cli": "Gemini CLI" };
const TARGETS = [
  ["claude-code", "Claude"],
  ["codex", "Codex"],
  ["cursor", "Cursor"],
  ["gemini-cli", "Gemini"],
];
const words = (s) => s.split(/\s+/).filter(Boolean).length;
/** Shortens at a word boundary, with an ellipsis. */
const clip = (s, n) => (s.length <= n ? s : `${s.slice(0, s.lastIndexOf(" ", n)).replace(/[,;]$/, "")}…`);

// ---------- marks ----------
const mark = (size = 18, point = true) =>
  `<svg width="${size * 1.375}" height="${size}" viewBox="0 0 44 32" aria-hidden="true"><path d="M5 9.5 L28.5 15 M5 22.5 L28.5 17" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round"/>${
    point ? '<circle cx="35.5" cy="16" r="2.6" fill="var(--color-signal)"/>' : ""
  }</svg>`;
const tplMark = (point) =>
  `<svg width="22" height="16" viewBox="0 0 44 32" aria-hidden="true"><path d="M5 9.5 L28.5 15 M5 22.5 L28.5 17" fill="none" stroke="currentColor" stroke-width="2.8" stroke-linecap="round"/>${
    point ? '<circle cx="35.5" cy="16" r="3" fill="currentColor"/>' : ""
  }</svg>`;
/** The hairpin meter, static: 13 bars inside the dotted arms, then the point. */
function meter(levels) {
  let s = "";
  for (let i = 0; i < 13; i++) {
    const a = 10 * (1 - (0.82 * i) / 12);
    const x = 1 + i * 6;
    const h = 2 * a * (levels[i] ?? 0);
    if (h / 2 < a - 1.5) {
      s += `<circle cx="${x}" cy="${12 - (a - 1)}" r="1" fill="rgb(255 255 255 / .3)"/><circle cx="${x}" cy="${12 + (a - 1)}" r="1" fill="rgb(255 255 255 / .3)"/>`;
    }
    if (h >= 1.6)
      s += `<rect x="${x - 1}" y="${12 - Math.max(2, h) / 2}" width="2" height="${Math.max(2, h)}" rx="1" fill="rgb(255 255 255 / .92)"/>`;
  }
  return `<svg width="86" height="24" viewBox="0 0 86 24">${s}<circle cx="83" cy="12" r="3" fill="var(--instrument-signal)"/></svg>`;
}

// ---------- the prompt, marked up the way the instrument shows it ----------
function promptHtml(e, target) {
  const text = e.renders[target].prompt;
  const marks = new Array(text.length).fill("");
  for (const [a, b] of M.verbatimRanges(e.utterance, text)) for (let i = a; i < b; i++) marks[i] = "v";
  for (const t of e.terms) {
    const at = text.toLowerCase().indexOf(t.term.toLowerCase());
    if (at >= 0) for (let i = at; i < at + t.term.length; i++) marks[i] = "u";
  }
  // One div per source line: blank lines become 10 pt gaps, bullets hang, "Done when:" labels dim.
  const lines = [];
  let at = 0;
  for (const src of text.split("\n")) {
    const start = at;
    at += src.length + 1;
    if (!src.trim()) {
      lines.push('<div class="gap"></div>');
      continue;
    }
    let html = "";
    let i = start;
    while (i < start + src.length) {
      let j = i;
      while (j < start + src.length && marks[j] === marks[i]) j++;
      const chunk = esc(text.slice(i, j));
      html +=
        marks[i] === "u" ? `<u>${chunk}</u>` : marks[i] === "v" ? `<span class="v">${chunk}</span>` : chunk;
      i = j;
    }
    const cls = /^[A-Z][\w ]{1,24}:$/.test(src.trim()) ? "sec" : /^- /.test(src) ? "li" : "";
    lines.push(`<div${cls ? ` class="${cls}"` : ""}>${html}</div>`);
  }
  return lines.join("");
}

function sheet(e, target, { maxBody = 0, small = false, foot = "review", width = 600 } = {}) {
  const tabs = TARGETS.map(([id, n]) => `<span class="tab${id === target ? " on" : ""}">${n}</span>`).join(
    "",
  );
  const n = e.terms.length;
  const left = `<span class="pt"></span><span>${n ? `${n} ${n === 1 ? "term" : "terms"} added` : "No terms added"} · your words kept</span>`;
  const right =
    foot === "review"
      ? '<span class="keycap"><kbd>↵</kbd>Insert</span><span class="k">⌘↵ send</span><span class="k">esc</span>'
      : '<span class="keycap"><kbd>⌘C</kbd>Copy</span><span class="keycap"><kbd>↵</kbd>Insert again</span>';
  const style = maxBody ? ` style="max-height:${maxBody}px"` : "";
  return `<div class="isheet${foot === "review" ? "" : " ghost"}" style="width:${width}px">
    <div class="itop">${tabs}<span class="ictx">${esc(e.repo.name)} · ${esc(e.repo.stack[0])}</span></div>
    <div class="ibody${small ? " small" : ""}${maxBody ? " clamp" : ""}"${style}>${promptHtml(e, target)}</div>
    ${maxBody ? '<span class="more" data-more></span>' : ""}
    <div class="ifoot">${left}<span class="sp"></span>${right}</div>
  </div>`;
}

// ---------- window ----------
function win(active, content, { width = 760, height = 620 } = {}) {
  const seg = ["History", "Lexicon", "Settings"]
    .map((s) => `<span class="${s === active ? "on" : ""}">${s}</span>`)
    .join("");
  return `<div class="win" style="width:${width}px;height:${height}px">
    <div class="tb"><div class="lights"><i></i><i></i><i></i></div><span class="brand">${mark(16)}</span><div class="seg">${seg}</div></div>
    <div class="content"><div class="col">${content}</div></div>
  </div>`;
}

const HISTORY = [
  ["pool-hall-followup", "14:41"],
  ["pool-hall", "14:32"],
  ["platformer-jump", "11:08"],
];

function firstLine(e) {
  const line = e.renders[e.agent].prompt.split("\n")[0];
  let html = esc(line);
  for (const t of e.terms) {
    const at = html.toLowerCase().indexOf(esc(t.term).toLowerCase());
    if (at >= 0)
      html = `${html.slice(0, at)}<u>${html.slice(at, at + t.term.length)}</u>${html.slice(at + t.term.length)}`;
  }
  return html;
}

function history(openId) {
  const prompts = HISTORY.map(([id]) => ex(id));
  const said = prompts.reduce((a, e) => a + words(e.utterance), 0);
  const sent = prompts.reduce((a, e) => a + words(e.renders[e.agent].prompt), 0);
  const terms = prompts.reduce((a, e) => a + e.terms.length, 0);
  const stats = `<div class="stats"><span>${prompts.length} prompts · ${said} words said → ${sent} sent · ${terms} terms added</span><span class="sp"></span><span class="search">⌕ Search</span></div>`;
  const rows = HISTORY.map(([id, time]) => {
    const e = ex(id);
    const open = id === openId;
    return `<div class="entry${open ? " open" : ""}">
      <div class="said">${esc(M.cleanDictation(e.utterance))}</div>
      ${open ? `<div class="sheetwrap">${sheet(e, e.agent, { maxBody: 214, foot: "history" })}</div>` : `<div class="sent">${firstLine(e)}</div>`}
      <div class="meta">${APP[e.agent]}<br>${time}</div>
    </div>`;
  }).join("");
  return win("History", stats + rows, { height: openId ? 760 : 470 });
}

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
  const chips = `<div class="chips"><span class="chip">All <b>${total}</b></span>${order
    .map((f) => {
      const l = lexicons.find((x) => x.field === f);
      return `<span class="chip${f === "graphics" ? " on" : ""}">${short[f]} <b>${l.entries.length}</b></span>`;
    })
    .join("")}</div>`;
  const g = lexicons.find((l) => l.field === "graphics");
  const openId = "graphics/volumetric-light";
  const list = [
    g.entries.find((x) => x.id === openId),
    ...g.entries.filter((x) => x.id !== openId).slice(0, 6),
  ];
  const rows = list
    .map((t) =>
      t.id === openId
        ? `<div class="lrow open"><div class="lt">${esc(t.term)}</div><div class="ld">${esc(t.definition)}</div>
          <dl class="kv"><dt>settles</dt><dd>${esc(t.settles)}</dd><dt>then the agent</dt><dd>${esc(t.implies)}</dd>
          <dt>people say</dt><dd class="pills">${t.aliases.map((a) => `<span>${esc(a)}</span>`).join("")}</dd>
          <dt>when the repo has</dt><dd class="mono-s">${esc(t.stackHints.join(" · "))}</dd>
          <dt>sources</dt><dd class="mono-s">${t.sources.map((s) => esc(s.replace(/^https?:\/\//, ""))).join("<br>")}</dd></dl></div>`
        : `<div class="lrow"><div class="lt">${esc(t.term)}</div><div class="ld">${esc(t.definition)}</div></div>`,
    )
    .join("");
  return win(
    "Lexicon",
    `<div class="stats"><span>${total} terms in ${lexicons.length} fields · each one settles a decision</span><span class="sp"></span><span class="search">⌕ Search terms and phrases</span></div>${chips}${rows}`,
    { height: 820 },
  );
}

function settings() {
  const row = (name, sub, ctrl, tile = "") =>
    `<div class="row">${tile}<div class="rm"><div class="rn">${name}</div>${sub ? `<div class="rs">${sub}</div>` : ""}</div>${ctrl}</div>`;
  const tile = (t) => `<span class="tile">${t}</span>`;
  const g = (title, rows, note = "") =>
    `<div class="group"><h3>${title}</h3><div class="rows">${rows}</div>${note ? `<p class="note">${note}</p>` : ""}</div>`;
  return win(
    "Settings",
    [
      g(
        "Talk key",
        row(
          "Hold to talk",
          "Release to compile. Hold ⌥ while it shows to insert what you said.",
          '<span class="kc">fn</span><span class="btn">Change</span>',
        ) + row("Open at login", "", '<span class="toggle on"></span>'),
      ),
      g(
        "Model",
        row(
          "Compile with",
          "Auto uses the first one that answers, top to bottom.",
          '<span class="popup">Auto · Ollama qwen3:8b</span>',
        ) +
          row(
            "Ollama on this Mac",
            "qwen3:8b · free, private, works offline",
            '<span class="st ok"><i></i>Detected · 640 ms</span>',
            tile("⌂"),
          ) +
          row(
            "LM Studio",
            "Not running on localhost:1234",
            '<span class="st"><i></i>Not found</span>',
            tile("⌂"),
          ) +
          row(
            "OpenRouter",
            "Key in your Keychain · anthropic/claude-sonnet-5.5",
            '<span class="st ok"><i></i>Tested · 1.2 s</span>',
            tile("⚿"),
          ) +
          row(
            "Anthropic, OpenAI, Groq, Gemini",
            "Paste a key; it stays in your Keychain",
            '<span class="btn">Add key</span>',
            tile("⚿"),
          ) +
          row(
            "Sotto Cloud",
            "We run the model for you. Free to start.",
            '<span class="btn">Sign in</span>',
            tile("☁"),
          ),
      ),
      g(
        "Agents",
        row(
          "Default agent",
          "Used when Sotto can't tell which agent you're talking to.",
          '<span class="popup">Auto</span>',
        ) +
          row(
            "Review before inserting",
            "Show the prompt first. Off: it goes straight in and the pill says what was added.",
            '<span class="toggle on"></span>',
          ) +
          row(
            "Explain added terms",
            "Hover or press → on a term to see what it means and what it settles.",
            '<span class="toggle on"></span>',
          ),
      ),
      g(
        "Context",
        row(
          "Agent sessions",
          "The last few turns of Claude Code and Codex for this repo, so follow-ups make sense.",
          '<span class="toggle on"></span>',
        ) +
          row(
            "GitHub issues",
            "Look up issues and pull requests you mention by number, using gh.",
            '<span class="toggle on"></span>',
          ),
      ),
      g(
        "Privacy",
        row(
          "Speech",
          "Apple's on-device recogniser. Audio never leaves this Mac.",
          '<span class="popup">On this Mac</span>',
        ),
        "Your repo, sessions and words stay on this Mac. With a hosted model only the trimmed request for that prompt is sent. No telemetry. Keys live in your Keychain.",
      ),
    ].join(""),
    { height: 1180 },
  );
}

// ---------- onboarding ----------
function onb(step, body, primary, secondary = "") {
  const dots = [1, 2, 3, 4]
    .map((i) => `<i class="${i === step ? "on" : i < step ? "done" : ""}"></i>`)
    .join("");
  return `<div class="win onb"><div class="tb" style="height:38px"><div class="lights"><i></i><i></i><i></i></div></div>
    <div class="ob">${body}</div>
    <div class="of"><div class="dots">${dots}</div>${secondary ? `<span class="btn">${secondary}</span>` : ""}<span class="btn primary">${primary}</span></div></div>`;
}
const LEVELS = [0.92, 0.7, 0.85, 0.55, 0.78, 0.6, 0.42, 0.66, 0.35, 0.2, 0.12, 0, 0];

function onb1() {
  const e = ex("platformer-jump");
  return onb(
    1,
    `<h1>Say it loosely.<br>Send it precisely.</h1>
     <p class="lede">Hold a key and say what you want the way you'd say it to a friend. Sotto reads your repo and writes the prompt a specialist would, for the agent you use.</p>
     <div class="desk" style="height:280px;background:transparent;margin-top:20px;overflow:visible">
       <div style="position:absolute;left:0;right:0;top:0;display:flex;justify-content:center"><div class="ipill" style="height:26px;border-radius:13px;font:400 12px/16px var(--sys);color:rgb(255 255 255 / .85);padding:0 12px">“${esc(clip(M.cleanDictation(e.utterance), 58))}”</div></div>
       <div style="position:absolute;left:0;top:38px">${sheet(e, e.agent, { small: true, width: 472, maxBody: 136 })}</div>
     </div>`,
    "Get started",
  );
}
function onb2() {
  const item = (ok, name, sub, state) =>
    `<div class="check"><span class="tick${ok ? " ok" : ""}">${ok ? "✓" : ""}</span><div class="rm" style="flex:1"><div class="rn">${name}</div><div class="rs">${sub}</div></div>${state}</div>`;
  return onb(
    2,
    `<h2>Three permissions</h2><p class="lede">Sotto listens only while you hold the key, and types where your cursor is. This list ticks itself.</p>
     <div class="rows" style="margin-top:22px">
      ${item(true, "Microphone", "To hear you while you hold the key.", '<span class="st ok"><i></i>Allowed</span>')}
      ${item(true, "Speech recognition", "On-device, so audio stays on this Mac.", '<span class="st ok"><i></i>Allowed</span>')}
      ${item(false, "Accessibility", "To put the prompt into your terminal or editor.", '<span class="st"><i></i>Waiting for System Settings</span>')}
     </div>
     <p class="note">Turn on Sotto in System Settings › Privacy & Security › Accessibility.</p>`,
    "Continue",
    "Open System Settings",
  );
}
function onb3() {
  return onb(
    3,
    `<h2>Your talk key</h2><p class="lede">Hold it and talk; let go and Sotto compiles. Try it now: the instrument shows up here.</p>
     <div class="desk" style="display:grid;place-items:center">
       <div style="display:flex;flex-direction:column;align-items:center;gap:22px">
         <div class="bigkey">fn</div>
         <div class="ipill">${meter(LEVELS)}</div>
       </div>
     </div>
     <p class="note" style="text-align:center">Holding fn. Other keys: right ⌥, right ⌘, or record your own.</p>`,
    "Continue",
  );
}
function onb4() {
  const opt = (on, name, sub, tag = "") =>
    `<div class="choice${on ? " on" : ""}"><span class="radio"></span><div class="rm" style="flex:1"><div class="rn">${name}${tag}</div><div class="rs">${sub}</div></div></div>`;
  return onb(
    4,
    `<h2>Pick a model</h2><p class="lede">Any model works. Local ones are free and private; you can change this in Settings.</p>
     <div style="margin-top:14px">
     ${opt(true, "Ollama on this Mac", "qwen3:8b is installed. Free, private, works offline.", '<span class="tag">Found</span>')}
     ${opt(false, "Paste an API key", "OpenRouter, Anthropic, OpenAI, Groq or Gemini. Stored in your Keychain.")}
     ${opt(false, "Sotto Cloud", "Sign in and we run the model for you. Free to start.")}
     </div>
     <p class="note">Next: say one real thing to one of your projects and see what Sotto sends.</p>`,
    "Try one",
  );
}

// ---------- menu bar ----------
function menubar() {
  const recent = HISTORY.map(([id, time]) => {
    const e = ex(id);
    return `<div class="mi rec"><span class="o">${esc(M.cleanDictation(e.utterance))}</span><span class="m">${APP[e.agent]} · ${time}</span></div>`;
  }).join("");
  return `<div style="position:relative;width:420px;height:330px">
    <div class="mbar"><span class="on">${tplMark(false)}</span><span>Tue 15 Dec&nbsp; 14:44</span></div>
    <div class="menu">${recent}<div class="msep"></div><div class="mi hover">Open Sotto<span class="k">⌘O</span></div><div class="mi">Pause</div><div class="msep"></div><div class="mi">Quit Sotto<span class="k">⌘Q</span></div></div>
    <div class="ms" style="position:absolute;bottom:0"><span>${tplMark(false)} idle</span><span>${tplMark(true)} listening (point follows your voice)</span></div>
  </div>`;
}

// ---------- overlay states (frozen prototype frames) ----------
const PILL = { x: 300, y: 690, width: 840, height: 210 };
const SHEET = { x: 300, y: 330, width: 840, height: 570 };
const OVERLAYS = {
  "overlay-1-arm": ["arm", PILL],
  "overlay-2-listening": ["listening", PILL],
  "overlay-3-compiling": ["compiling", PILL],
  "overlay-4-ready": ["ready", SHEET],
  "overlay-5-ready-codex": ["ready-codex", SHEET],
  "overlay-6-alt-held": ["alt-held", SHEET],
  "overlay-7-gloss": ["gloss", SHEET],
  "overlay-8-question": ["question", SHEET],
  "overlay-9-error": ["error", PILL],
  "overlay-10-inserted": ["inserted", PILL],
  "overlay-11-long-prompt": ["long", null],
};
const SCREENS = {
  "window-history": () => history(""),
  "window-history-expanded": () => history("pool-hall"),
  "window-lexicon": lexicon,
  "window-settings": settings,
  "onboarding-1-idea": onb1,
  "onboarding-2-permissions": onb2,
  "onboarding-3-talk-key": onb3,
  "onboarding-4-model": onb4,
  "menubar-menu": menubar,
};

(async () => {
  fs.mkdirSync(OUT, { recursive: true });
  const only = process.argv.slice(2);
  const want = (id) => !only.length || only.some((p) => id.startsWith(p));
  const browser = await chromium.launch();
  const page = await browser.newPage({ deviceScaleFactor: 2, viewport: { width: 1440, height: 900 } });
  page.on("pageerror", (e) => console.error("pageerror:", e.message));
  for (const [id, [state, clip]] of Object.entries(OVERLAYS)) {
    if (!want(id)) continue;
    for (const mode of ["light", "dark"]) {
      const small = state === "long";
      await page.setViewportSize(small ? { width: 1024, height: 640 } : { width: 1440, height: 900 });
      await page.goto(`file://${PROTO}?state=${state}&theme=${mode}${small ? "&screen=1024x640" : ""}`);
      await page.waitForFunction(() => globalThis.__ready === true);
      await page.screenshot({ path: path.join(OUT, `${id}-${mode}.png`), ...(clip ? { clip } : {}) });
    }
  }
  await page.setViewportSize({ width: 1200, height: 900 });
  const tokens = path.join(ROOT, "design/web/tokens.css");
  for (const [id, fn] of Object.entries(SCREENS)) {
    if (!want(id)) continue;
    for (const mode of ["light", "dark"]) {
      const html = `<!doctype html><html class="${mode}" data-theme="${mode}"><meta charset="utf-8"><link rel="stylesheet" href="file://${tokens}"><link rel="stylesheet" href="file://${path.join(__dirname, "screens.css")}"><body><div id="shot">${fn()}</div></body></html>`;
      const file = path.join(os.tmpdir(), `sotto-v2-${id}-${mode}.html`);
      fs.writeFileSync(file, html);
      await page.goto(`file://${file}`);
      await page.evaluate(() => document.fonts.ready);
      // "N more lines ↓" for clamped prompt bodies: count lines hidden under the fade.
      await page.evaluate(() => {
        for (const note of document.querySelectorAll("[data-more]")) {
          const body = note.parentElement?.querySelector(".ibody");
          if (!body) continue;
          const lh = Number.parseFloat(getComputedStyle(body).lineHeight);
          const hidden = Math.round((body.scrollHeight - body.clientHeight) / lh);
          note.textContent = hidden > 0 ? `${hidden} more ${hidden === 1 ? "line" : "lines"} ↓` : "";
          if (hidden <= 0) body.classList.remove("clamp");
        }
      });
      await page.locator("#shot").screenshot({ path: path.join(OUT, `${id}-${mode}.png`) });
    }
  }
  await browser.close();
})();
