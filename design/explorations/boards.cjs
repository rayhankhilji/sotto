// Exploration boards: three directions, rendered to PNG. Not shipped; see design/BRAND.md for the decision.
// Run: node design/explorations/boards.cjs
const { chromium } = require("playwright");
const fs = require("node:fs");
const path = require("node:path");

const ramble = `ok so the pool hall scene, the lighting's all wrong, it's kind of flat? I want it like those late-night pool halls where the only light is the lamps over the tables and everything else kind of falls off into dark, bit smoky, and the felt should like glow green under them. it's three.js, has to stay smooth on my laptop`;

const prompt = (
  t,
) => `Relight the pool hall scene in this three.js project so it reads as a late-night pool hall.

&lt;keep_verbatim&gt;
- "the only light is the lamps over the tables"
- "everything else kind of falls off into dark"
- a bit smoky; the felt should "glow green" under the lamps
&lt;/keep_verbatim&gt;

Use one shadow-casting spot per lamp with ${t("inverse-square falloff")}. Add ${t("volumetric fog")} so the cones read in the smoke. ${t("Bake")} the static room; keep only the lamps realtime.

Avoid: a bright, evenly lit showroom.
Done when: the tables are the brightest thing on screen, the walls sit near black without crushing, and it holds 60 fps on a MacBook Air.`;

const boards = {
  point: {
    title: "A · Point",
    fonts: "family=Host+Grotesk:wght@300..800&family=Spline+Sans+Mono:wght@300..700",
    css: `
      :root{--bg:#0E0F11;--s1:#17181B;--s2:#202226;--line:#2B2D32;--t1:#EDEDEA;--t2:#A6A8AC;--t3:#73757A;--acc:#FFD43D;--accbg:rgba(255,212,61,.14)}
      body{background:var(--bg);color:var(--t1);font-family:"Host Grotesk"}
      .mono{font-family:"Spline Sans Mono"}
      h1{font-weight:600;letter-spacing:-.025em}
      .term{color:var(--acc);background:var(--accbg);border-radius:4px;padding:0 3px}
      .card{background:var(--s1);border:1px solid var(--line);border-radius:14px}
      .chip.on{background:var(--t1);color:var(--bg)}
      .chip{border:1px solid var(--line);border-radius:7px}
      .raw{color:var(--t3)}
    `,
    mark: `<svg viewBox="0 0 64 64" width="44"><path d="M8 19 L46 30.5 M8 45 L46 33.5" stroke="#EDEDEA" stroke-width="5" stroke-linecap="round"/><circle cx="55" cy="32" r="4.5" fill="#FFD43D"/></svg>`,
    word: `<span style="font-weight:650;letter-spacing:-.03em;font-size:34px">sotto</span>`,
    h1: "Say it loosely.<br>Send it precisely.",
    sub: "Hold a key and ramble. Sotto reads your repo, works out what you mean and writes the prompt a specialist would, for the model you are using.",
    swatches: [
      ["#0E0F11", "Graphite 950"],
      ["#17181B", "Graphite 900"],
      ["#2B2D32", "Line"],
      ["#A6A8AC", "Text 2"],
      ["#EDEDEA", "Text 1"],
      ["#FFD43D", "Signal"],
      ["#FAFAF8", "Light bg"],
    ],
    notes: [
      "Yellow has one job: it marks what Sotto added.",
      "Mark: a decrescendo hairpin (play softer) that resolves to one point.",
      "Host Grotesk + Spline Sans Mono. Dark first, light equal.",
      "Sits beside a terminal without imitating one.",
    ],
  },
  tally: {
    title: "B · Tally",
    fonts: "family=Schibsted+Grotesk:wght@400..800&family=Azeret+Mono:wght@300..700",
    css: `
      :root{--bg:#14110F;--s1:#1C1815;--s2:#26211D;--line:#3A332D;--t1:#F1ECE6;--t2:#B3AAA0;--t3:#7D746B;--acc:#FF4433;--accbg:rgba(255,68,51,.16)}
      body{background:var(--bg);color:var(--t1);font-family:"Azeret Mono"}
      .mono{font-family:"Azeret Mono"}
      h1{font-family:"Schibsted Grotesk";font-weight:800;letter-spacing:-.04em;text-transform:none}
      .term{color:#FF8A7D;border-bottom:2px solid var(--acc)}
      .card{background:var(--s1);border:1px solid var(--line);border-radius:4px}
      .chip.on{background:var(--acc);color:#14110F}
      .chip{border:1px solid var(--line);border-radius:2px;text-transform:uppercase;letter-spacing:.08em;font-size:11px!important}
      .raw{color:var(--t2)}
    `,
    mark: `<svg viewBox="0 0 64 64" width="44"><rect x="6" y="14" width="52" height="36" rx="4" fill="none" stroke="#F1ECE6" stroke-width="4"/><circle cx="32" cy="32" r="8" fill="#FF4433"/></svg>`,
    word: `<span style="font-family:'Azeret Mono';font-weight:600;letter-spacing:.12em;font-size:26px">SOTTO</span>`,
    h1: "On air for your agent.",
    sub: "A tally light for your intent. Talk while you work; Sotto cuts the take into the prompt your model needs.",
    swatches: [
      ["#14110F", "Studio black"],
      ["#1C1815", "Desk"],
      ["#3A332D", "Rule"],
      ["#B3AAA0", "Text 2"],
      ["#F1ECE6", "Text 1"],
      ["#FF4433", "Tally"],
      ["#F4EFE9", "Light bg"],
    ],
    notes: [
      "Recording studio: tally lamp, VU ladders, take numbers.",
      "Mono-led (Azeret) with a heavy grotesk for headlines.",
      "Red reads as 'recording', which is right while listening and wrong for the result.",
      "Warm blacks drift toward the retro-terminal look.",
    ],
  },
  score: {
    title: "C · Score",
    fonts: "family=Hanken+Grotesk:ital,wght@0,300..800;1,300..800&family=Geist+Mono:wght@300..700",
    css: `
      :root{--bg:#FFFFFF;--s1:#F5F6F8;--s2:#ECEEF2;--line:#DDE0E6;--t1:#0D1020;--t2:#4A4F60;--t3:#7C8191;--acc:#2D3BF0;--accbg:rgba(45,59,240,.08)}
      body{background:var(--bg);color:var(--t1);font-family:"Hanken Grotesk"}
      .mono{font-family:"Geist Mono"}
      h1{font-weight:500;letter-spacing:-.03em}
      .term{color:var(--acc);background:var(--accbg);border-radius:3px;padding:0 2px}
      .card{background:#fff;border:1px solid var(--line);border-radius:10px;box-shadow:0 1px 0 rgba(13,16,32,.04),0 12px 32px -12px rgba(13,16,32,.18)}
      .chip.on{background:var(--acc);color:#fff;border-color:var(--acc)}
      .chip{border:1px solid var(--line);border-radius:99px}
      .raw{color:var(--t2);font-style:italic}
      .staff{background:repeating-linear-gradient(var(--line) 0 1px,transparent 1px 9px);height:37px}
    `,
    mark: `<svg viewBox="0 0 64 64" width="44"><g stroke="#C7CBD4" stroke-width="1.5"><path d="M4 20H60M4 28H60M4 36H60M4 44H60"/></g><path d="M14 24 L50 32 L14 40" fill="none" stroke="#2D3BF0" stroke-width="4" stroke-linecap="round" stroke-linejoin="round"/></svg>`,
    word: `<span style="font-weight:500;font-style:italic;letter-spacing:-.02em;font-size:32px">sotto voce</span>`,
    h1: "Direction, written for the player.",
    sub: "Like the markings on a score: you say how it should feel, Sotto writes the exact instruction your model plays from.",
    swatches: [
      ["#FFFFFF", "Paper white"],
      ["#F5F6F8", "Surface"],
      ["#DDE0E6", "Staff line"],
      ["#4A4F60", "Text 2"],
      ["#0D1020", "Ink"],
      ["#2D3BF0", "Ultramarine"],
      ["#0B0D1A", "Dark bg"],
    ],
    notes: [
      "Music-score metaphor: staff lines, dynamics, italic directions.",
      "Light first; cool white rather than paper cream.",
      "Ultramarine reads as 'link' and as every AI product's blue.",
      "The metaphor needs explaining; builders do not read scores.",
    ],
  },
};

function html(key, b) {
  const t = (s) => `<span class="term">${s}</span>`;
  const sw = b.swatches
    .map(
      ([c, n]) =>
        `<div class="sw"><i style="background:${c}"></i><span>${n}<br><code>${c}</code></span></div>`,
    )
    .join("");
  return `<!doctype html><meta charset=utf-8><link rel=stylesheet href="https://fonts.googleapis.com/css2?${b.fonts}&display=block">
<style>
*{box-sizing:border-box}body{margin:0;width:1600px;height:1000px;padding:56px 64px;display:grid;grid-template-columns:1fr 440px;gap:56px}
${b.css}
.brand{display:flex;align-items:center;gap:14px}
.tag{font-size:13px;color:var(--t3);margin-top:6px}
h1{font-size:76px;line-height:.98;margin:56px 0 18px}
.sub{font-size:20px;line-height:1.45;color:var(--t2);max-width:640px;margin:0 0 40px}
.raw{font-size:15px;line-height:1.5;max-width:780px;margin:0 0 14px}
.card{padding:20px 22px;max-width:820px}
.card pre{margin:0;white-space:pre-wrap;font-size:13.5px;line-height:1.6;color:var(--t1)}
.bar{display:flex;gap:8px;margin-bottom:14px;align-items:center}
.chip{font-size:13px;padding:4px 10px;color:var(--t2)}
.keys{margin-top:14px;font-size:12px;color:var(--t3);display:flex;gap:16px}
.fid{margin-left:auto;font-size:12px;color:var(--t3)}
aside{border-left:1px solid var(--line);padding-left:40px}
aside h3{font-size:12px;font-weight:500;color:var(--t3);margin:0 0 14px;letter-spacing:.02em}
.sw{display:flex;gap:12px;align-items:center;margin-bottom:8px;font-size:13px}.sw i{width:44px;height:30px;border-radius:6px;border:1px solid var(--line)}.sw code{color:var(--t3);font-size:11px}
ul{padding-left:18px;color:var(--t2);font-size:14px;line-height:1.55}
.name{font-size:14px;color:var(--t3);margin-bottom:24px}
</style>
<main>
<div class="brand">${b.mark}${b.word}</div>
<h1>${b.h1}</h1><p class="sub">${b.sub}</p>
<p class="raw">“${ramble}”</p>
<div class="card"><div class="bar"><span class="chip on">Claude</span><span class="chip">Codex</span><span class="chip">Cursor</span><span class="chip">Gemini</span><span class="fid mono">3 terms added · your words kept</span></div>
<pre class="mono">${prompt(t)}</pre>
<div class="keys mono"><span>Return insert</span><span>⌘Return insert and send</span><span>E edit</span><span>Esc cancel</span></div></div>
</main>
<aside><div class="name">${b.title}</div><h3>Colour</h3>${sw}<h3 style="margin-top:28px">Notes</h3><ul>${b.notes.map((n) => `<li>${n}</li>`).join("")}</ul>${key === "score" ? '<div class="staff"></div>' : ""}</aside>`;
}

(async () => {
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 1600, height: 1000 } });
  for (const [key, b] of Object.entries(boards)) {
    const file = path.join(require("node:os").tmpdir(), `sotto-board-${key}.html`);
    fs.writeFileSync(file, html(key, b));
    await page.goto(`file://${file}`, { waitUntil: "networkidle" });
    await page.evaluate(() => document.fonts.ready);
    await page.screenshot({ path: path.join(__dirname, `${key}.png`) });
  }
  await browser.close();
})();
