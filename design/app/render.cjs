// Renders the v3 mockups in design/app/png/ at @2x, dark and light (DIRECTION-v3).
// Overlay states are frozen frames of the motion prototype (prototype/overlay.html?autoplay&capture), taken at
// the tour's named marks, so the mockups and the video can't drift apart. Window screens are HTML + screens.css.
//   NODE_PATH=$(npm root -g) node design/app/render.cjs [prefix…]
require("./prototype/motion.js");

const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { chromium } = require("playwright");

const ROOT = path.join(__dirname, "../..");
const OUT = path.join(__dirname, "png");
const PROTO = path.join(__dirname, "prototype/overlay.html");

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
const AGENT = {
  "claude-code": "Claude Code",
  codex: "Codex",
  cursor: "Cursor",
  "gemini-cli": "Gemini",
};
const words = (s) => s.split(/\s+/).filter(Boolean).length;
const mark = () =>
  '<svg width="22" height="16" viewBox="0 0 22 16"><path d="M2 2.5 L18 8 L2 13.5" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/></svg>';

/** The prompt as plain text with real breaks; added terms underlined in the accent. */
function promptHtml(e, lines = Infinity) {
  let text = e.renders[e.agent].prompt;
  if (lines !== Infinity) text = text.split("\n").filter(Boolean).slice(0, 1).join(" ");
  let html = esc(text);
  for (const t of e.terms) {
    const at = html.toLowerCase().indexOf(esc(t.term).toLowerCase());
    if (at >= 0)
      html = `${html.slice(0, at)}<span class="u">${html.slice(at, at + t.term.length)}</span>${html.slice(at + t.term.length)}`;
  }
  if (lines !== Infinity) return html;
  return html
    .split("\n")
    .map((l) =>
      !l.trim()
        ? '<span class="gap"></span>'
        : /^- /.test(l)
          ? `<div class="li">${l}</div>`
          : `<div>${l}</div>`,
    )
    .join("");
}

// ---------- window ----------
function win(active, content, { width = 760, height = 620 } = {}) {
  const seg = ["History", "Lexicon", "Settings"]
    .map((s) => `<span class="${s === active ? "on" : ""}">${s}</span>`)
    .join("");
  return `<div class="win" style="width:${width}px;height:${height}px">
    <div class="tb"><div class="lights"><i></i><i></i><i></i></div><span class="brand">${mark()}</span><div class="seg">${seg}</div></div>
    <div class="content"><div class="col">${content}</div></div>
  </div>`;
}
const SEARCH =
  '<svg width="13" height="13" viewBox="0 0 13 13" fill="none" stroke="currentColor" stroke-width="1.6"><circle cx="5.6" cy="5.6" r="4.3"/><path d="M8.8 8.8 12 12" stroke-linecap="round"/></svg>';

const HISTORY = [
  ["pool-hall-followup", "14:41"],
  ["pool-hall", "14:32"],
  ["platformer-jump", "11:08"],
];

function history(openId) {
  const prompts = HISTORY.map(([id]) => ex(id));
  const said = prompts.reduce((a, e) => a + words(e.utterance), 0);
  const sent = prompts.reduce((a, e) => a + words(e.renders[e.agent].prompt), 0);
  const terms = prompts.reduce((a, e) => a + e.terms.length, 0);
  const top = `<div class="top"><span class="stat">${prompts.length} prompts · ${said} words said → ${sent} sent · ${terms} terms added</span><span class="sp"></span><span class="search">${SEARCH} Search</span></div>`;
  const rows = HISTORY.map(([id, time]) => {
    const e = ex(id);
    const open = id === openId;
    const meta = `<div class="meta"><span class="agent">${AGENT[e.agent]}</span><span>${e.repo.name}</span><span class="sp"></span><span>${time}</span></div>`;
    return `<div class="entry${open ? " open" : ""}">
      <div class="said"><div class="clamp">${esc(M.cleanDictation(e.utterance))}</div></div>
      ${
        open
          ? `<div class="full">${promptHtml(e)}</div><div class="acts"><span class="cap">${AGENT[e.agent]} <span class="kc">⇥</span></span><span class="sp"></span><span class="cap">Copy <span class="kc">⌘C</span></span><span class="cap primary">Insert again <span class="kc">↵</span></span></div>`
          : `<div class="sent">${promptHtml(e, 1)}</div>${meta}`
      }
    </div>`;
  }).join("");
  return win("History", top + rows, { height: openId ? 1000 : 664 });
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
    ...g.entries.filter((x) => x.id !== openId).slice(0, 5),
  ];
  const rows = list
    .map((t) =>
      t.id === openId
        ? `<div class="lrow open"><div class="lt">${esc(t.term)}</div><div class="ld">${esc(t.definition)}</div>
          <dl class="kv"><dt>Settles</dt><dd>${esc(t.settles)}</dd><dt>Then the agent</dt><dd>${esc(t.implies)}</dd>
          <dt>People say</dt><dd class="pills">${t.aliases.map((a) => `<span>${esc(a)}</span>`).join("")}</dd>
          <dt>When the repo has</dt><dd>${esc(t.stackHints.join(" · "))}</dd></dl></div>`
        : `<div class="lrow"><div class="lt">${esc(t.term)}</div><div class="ld">${esc(t.definition)}</div></div>`,
    )
    .join("");
  return win(
    "Lexicon",
    `<div class="top"><span class="stat">${total} terms in ${lexicons.length} fields</span><span class="sp"></span><span class="search">${SEARCH} Search terms and phrases</span></div>${chips}<div class="list">${rows}</div>`,
    { height: 960 },
  );
}

function settings() {
  const row = (name, sub, ctrl, tile = "") =>
    `<div class="row">${tile}<div class="rm"><div class="rn">${name}</div>${sub ? `<div class="rs">${sub}</div>` : ""}</div>${ctrl}</div>`;
  const tile = (t) => `<span class="tile">${t}</span>`;
  const g = (title, rows, note = "") =>
    `<div class="group"><h3>${title}</h3><div class="rows">${rows}</div>${note ? `<p class="note">${note}</p>` : ""}</div>`;
  const icon = {
    mac: '<svg width="16" height="14" viewBox="0 0 16 14" fill="none" stroke="currentColor" stroke-width="1.4"><rect x="1.5" y="1.5" width="13" height="8.5" rx="1.5"/><path d="M5 12.5h6" stroke-linecap="round"/></svg>',
    key: '<svg width="16" height="16" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linecap="round"><circle cx="5.5" cy="10.5" r="3.5"/><path d="M8 8l6-6M11.5 4.5l1.8 1.8"/></svg>',
    cloud:
      '<svg width="17" height="12" viewBox="0 0 17 12" fill="none" stroke="currentColor" stroke-width="1.4"><path d="M4.5 10.8h8.3a3.2 3.2 0 0 0 .4-6.4A4.6 4.6 0 0 0 4.4 5a2.9 2.9 0 0 0 .1 5.8z"/></svg>',
  };
  return win(
    "Settings",
    [
      g(
        "Talk key",
        row(
          "Hold to talk",
          "Release to compile. Double-tap for hands-free; tap again to finish.",
          '<span class="kc" style="height:26px;min-width:34px;font-size:13px">fn</span><span class="cap">Change</span>',
        ) + row("Open at login", "", '<span class="toggle on"></span>'),
      ),
      g(
        "Model",
        row(
          "Compile with",
          "Auto uses the first one that answers, top to bottom.",
          '<span class="cap">Auto · Ollama qwen3:8b</span>',
        ) +
          row(
            "Ollama on this Mac",
            "qwen3:8b · free, private, works offline",
            '<span class="st ok"><i></i>Detected · 640 ms</span>',
            tile(icon.mac),
          ) +
          row(
            "OpenRouter",
            "Key in your Keychain · anthropic/claude-sonnet-5.5",
            '<span class="st ok"><i></i>Tested · 1.2 s</span>',
            tile(icon.key),
          ) +
          row(
            "Anthropic, OpenAI, Groq, Gemini",
            "Paste a key; it stays in your Keychain",
            '<span class="cap">Add key</span>',
            tile(icon.key),
          ) +
          row(
            "Sotto Cloud",
            "We run the model for you. Free to start.",
            '<span class="cap">Sign in</span>',
            tile(icon.cloud),
          ),
      ),
      g(
        "Agents",
        row(
          "Default agent",
          "Used when Sotto can't tell which agent you're talking to.",
          '<span class="cap">Auto</span>',
        ) +
          row(
            "Review before inserting",
            "Show the card first. Off: it goes straight in and the pill shows a check.",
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
            '<span class="toggle"></span>',
          ),
      ),
      g(
        "Privacy",
        row(
          "Speech",
          "Apple's on-device recogniser. Audio never leaves this Mac.",
          '<span class="cap">On this Mac</span>',
        ),
        "Your repo, sessions and words stay on this Mac. With a hosted model only the trimmed request for that prompt is sent. No telemetry. Keys live in your Keychain.",
      ),
    ].join(""),
    { height: 1036 },
  );
}

// ---------- overlay states (frozen prototype frames at tour marks) ----------
const OVERLAYS = [
  ["overlay-1-pill", "pill-silence", "pill"],
  ["overlay-2-listening", "listening", "pill"],
  ["overlay-3-locked", "locked", "pill"],
  ["overlay-4-compiling", "compiling", "pill"],
  ["overlay-5-card", "card", "card"],
  ["overlay-6-card-codex", "card-codex", "card"],
  ["overlay-7-insert-and-send", "card-send", "card"],
  ["overlay-8-pager", "card-page", "card"],
  ["overlay-9-card-cursor", "card-cursor", "card"],
  ["overlay-10-question", "question", "card"],
  ["overlay-11-error", "error", "card"],
  ["overlay-12-inserted", "inserted", "pill"],
];
const SCREENS = {
  "window-history": () => history(""),
  "window-history-expanded": () => history("pool-hall"),
  "window-lexicon": lexicon,
  "window-settings": settings,
};

(async () => {
  fs.mkdirSync(OUT, { recursive: true });
  const only = process.argv.slice(2);
  const want = (id) => !only.length || only.some((p) => id.startsWith(p));
  const browser = await chromium.launch();
  const page = await browser.newPage({
    deviceScaleFactor: 2,
    viewport: { width: 1440, height: 900 },
  });
  page.on("pageerror", (e) => console.error("pageerror:", e.message));
  const shots = OVERLAYS.filter(([id]) => want(id));
  if (shots.length) {
    for (const mode of ["dark", "light"]) {
      await page.goto(`file://${PROTO}?autoplay&capture&nocamera&theme=${mode}`);
      await page.waitForFunction(() => globalThis.__ready === true);
      // mockups show the product only: no tour captions or key hints
      await page.addStyleTag({ content: "#hud { display: none !important; }" });
      const marks = await page.evaluate(() => globalThis.__marks);
      const list = shots.map((s) => [...s, marks[s[1]]]).sort((a, b) => a[3] - b[3]);
      let t = 0;
      for (const [id, , kind, at] of list) {
        // frame-step like the recording, so every spring sees the same clock
        while (t < at - 1e-6) {
          const d = Math.min(1 / 60, at - t);
          await page.evaluate((ms) => globalThis.__advance(ms), d * 1000);
          t += d;
        }
        const s = await page.evaluate(() => globalThis.__shape());
        const pad = kind === "pill" ? { l: 150, r: 230, t: 80, b: 70 } : { l: 48, r: 48, t: 48, b: 56 };
        const x = Math.max(0, s.x - pad.l);
        const y = Math.max(0, s.y - pad.t);
        const w = Math.min(1440 - x, s.w + pad.l + pad.r);
        const h = Math.min(900 - y, s.h + pad.t + pad.b);
        await page.screenshot({
          path: path.join(OUT, `${id}-${mode}.png`),
          clip: { x, y, width: w, height: h },
        });
        console.log(id, mode);
      }
    }
  }
  await page.setViewportSize({ width: 1200, height: 900 });
  const tokens = path.join(ROOT, "design/web/tokens.css");
  for (const [id, fn] of Object.entries(SCREENS)) {
    if (!want(id)) continue;
    for (const mode of ["dark", "light"]) {
      const html = `<!doctype html><html class="${mode}"><meta charset="utf-8"><link rel="stylesheet" href="file://${tokens}"><link rel="stylesheet" href="file://${path.join(__dirname, "screens.css")}"><body><div id="shot">${fn()}</div></body></html>`;
      const file = path.join(os.tmpdir(), `sotto-v3-${id}-${mode}.html`);
      fs.writeFileSync(file, html);
      await page.goto(`file://${file}`);
      await page.evaluate(() => document.fonts.ready);
      await page.locator("#shot").screenshot({ path: path.join(OUT, `${id}-${mode}.png`) });
      console.log(id, mode);
    }
  }
  await browser.close();
})();
