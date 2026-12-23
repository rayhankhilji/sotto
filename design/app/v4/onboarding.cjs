#!/usr/bin/env node
// Onboarding v5 mockups (design/app/ONBOARDING.md): every step and state, light and dark, at 2x, to
// design/app/png/onboarding/. Same pipeline as mockups.cjs: tokens only (lint.cjs), Playwright, file:// pages.
//   NODE_PATH=$(npm root -g) node design/app/v4/onboarding.cjs [--only name,name]
const fs = require("node:fs");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const { chromium } = require("playwright");
const M = require("./mockups.cjs");

const { icon, app, esc, ROOT } = M;
const OUT = path.join(ROOT, "design/app/png/onboarding");
const IMAGES = path.join(ROOT, "design/images");
const APP_ICON = `file://${path.join(ROOT, "design/icon/icon-1024.png")}`;
const FOCUS = {
  "onboard-1-welcome": "50% 60%",
  "onboard-2-microphone": "50% 50%",
  "onboard-3-accessibility": "45% 55%",
  "onboard-4-dictation": "50% 55%",
  "onboard-5-ready": "50% 55%",
};
const STEPS = ["Welcome", "Microphone", "Typing", "Model", "Try it", "Done"];

// ---------- pieces ----------
const painting = (name) =>
  `<div class="slot framed"><img src="file://${path.join(IMAGES, `${name}.jpg`)}" data-tx="raw" data-image="${name}" style="object-position:${FOCUS[name]}" alt=""></div>`;
const dots = `<span class="dots"><i></i><i></i><i></i></span>`;
const CHIP = {
  waiting: (t = "Waiting") => `<span class="schip">${dots}${t}</span>`,
  allowed: (t = "Allowed") => `<span class="schip allowed">${icon("check", "icon-small")}${t}</span>`,
  needs: (t = "Needs you") => `<span class="schip needs">${icon("chevronRight", "icon-small")}${t}</span>`,
  skipped: (t = "Skipped") => `<span class="schip skipped">${icon("close", "icon-small")}${t}</span>`,
  bad: (t) => `<span class="schip bad">${icon("warning", "icon-small")}${t}</span>`,
};
const btn = (label, kind = "secondary", extra = "") => `<span class="btn ${kind}${extra}">${label}</span>`;
const back = btn("Back", "tertiary c2");
const keycap = (k) => `<span class="keycap small">${k}</span>`;
const ghost = () =>
  `<svg viewBox="${M.LOGO.mark.smallBox.join(" ")}" style="height:var(--l-icon-small);width:auto"><path d="${M.LOGO.mark.small}" fill="currentColor"/></svg>`;

/** One onboarding frame. step: 1-6 (1 shows the lockup instead of progress). */
function frame({ img, step, title, lede, stage, left = back, right = [], two = false }) {
  const prog =
    step === 1
      ? `<div class="prog"><div class="lockup">${M.lockup("var(--l-lockup-xheight)")}</div></div>`
      : `<div class="prog"><span class="t-caption c3">${step} of 6 · ${STEPS[step - 1]}</span><div class="track"><i style="width:${(step / 6) * 100}%"></i></div></div>`;
  return `<div class="ob${two ? " two" : ""}"><div class="lights"><i></i><i></i><i></i></div>${painting(img)}
  <div class="col">${prog}<h1 class="title">${title}</h1><p class="lede">${lede}</p><div class="stage">${stage}</div>
  <div class="foot">${left}<span class="grow"></span>${right.join("")}</div></div></div>`;
}
const who = (ic, title, meta, chip, on = false) =>
  `<div class="who"><span class="tile${on ? " on" : ""}">${icon(ic)}</span><span class="grow"><span class="t-title">${title}</span><span class="t-meta c2">${meta}</span></span>${chip}</div>`;

// ---------- 1 Welcome ----------
const welcome = () =>
  frame({
    img: "onboard-1-welcome",
    step: 1,
    two: true,
    title: "Say it loosely.<br>Send it precisely.",
    lede: "Hold fn and talk. Your agent gets the prompt an expert would write; anywhere else, Sotto types what you say.",
    stage: `<div class="card ex"><span class="k t-caption c3">YOU SAY</span>
      <p class="said">“ok the jump feels floaty, make it snappier, and let me jump just after I run off a ledge”</p><hr>
      <span class="k t-caption c3">${app("claude-code", "s16")}CLAUDE CODE GETS</span>
      <div class="p"><div>Make the platformer's jump feel snappy:</div><div>- Fall faster than you rise; keep the apex short.</div><div>- Add 100 ms of <span class="term">coyote time</span> at ledges.</div></div></div>`,
    left: `<span class="note t-meta c3">About two minutes</span>`,
    right: [btn("Get started", "primary")],
  });

// ---------- 2 Microphone ----------
function meter(live) {
  const n = 42;
  return `<div class="meter48${live ? " live" : ""}">${Array.from({ length: n }, (_, i) => {
    const env = Math.sin((Math.PI * (i + 0.5)) / n) ** 0.7;
    const h = live
      ? Math.max(0.05, env * (0.35 + 0.65 * Math.abs(Math.sin(i * 1.7) * Math.cos(i * 0.6))))
      : 0;
    return `<i style="height:${(h * 100).toFixed(1)}%"></i>`;
  }).join("")}</div>`;
}
const MIC = {
  ask: [CHIP.needs(), false, "The bar moves when Sotto hears you.", [btn("Allow microphone", "primary")]],
  asking: [
    CHIP.waiting(),
    false,
    "Choose Allow in the dialog.",
    [btn("Allow microphone", "primary", " disabled")],
  ],
  allowed: [CHIP.allowed(), true, "Sotto hears you.", [btn("Continue", "primary")]],
  denied: [
    CHIP.needs(),
    false,
    "macOS has the microphone turned off for Sotto.",
    [btn("Open Microphone settings"), btn("Skip for now", "primary")],
  ],
};
const microphone = (state) => {
  const [chip, live, line, right] = MIC[state];
  return frame({
    img: "onboard-2-microphone",
    step: 2,
    title: "Let Sotto hear you",
    lede: "Sotto listens only while you hold the talk key. Audio stays on this Mac and is never saved.",
    stage: `<div class="card pcard">${who("microphone", "Microphone", "To hear you while you hold fn", chip, state === "allowed")}
      ${meter(live)}<span class="mline t-meta c2">${line}</span>
      <span class="fine t-meta c3">You can change this in System Settings › Privacy &amp; Security › Microphone.</span></div>`,
    right,
  });
};
const speech = () =>
  frame({
    img: "onboard-2-microphone",
    step: 2,
    title: "Turn speech into words",
    lede: "macOS turns your voice into text on this Mac. Sotto asks once.",
    stage: `<div class="card pcard">${who("dictation", "Speech Recognition", "To turn what you say into words", CHIP.needs())}
      <span class="mline t-meta c2" style="margin-top:var(--space-20)">Shown only when Parakeet can't run on this Mac.</span>
      <span class="fine t-meta c3">Sotto uses on-device recognition. Nothing you say is sent to Apple.</span></div>`,
    right: [btn("Allow speech recognition", "primary")],
  });

// ---------- 3 Accessibility ----------
function miniList(on) {
  const row = `<div class="mr"><span class="ghost-tile"></span><span class="bar"></span><span class="grow"></span><span class="switch"></span></div>`;
  return `<div class="mini">${row}<div class="mr"><img src="${APP_ICON}" alt=""><span class="t-label">Sotto</span><span class="grow"></span><span class="switch${on ? " on" : ""}"></span></div></div>`;
}
const howto = (done1, done2, on) =>
  `<div class="howto"><div class="hrow"><span class="num${done1 ? " done" : ""}">${done1 ? icon("check", "icon-small") : "1"}</span>Open Accessibility settings.</div>
  <div class="hrow"><span class="num${done2 ? " done" : ""}">${done2 ? icon("check", "icon-small") : "2"}</span>${done2 ? "Sotto is on. Nothing else to do." : "Drag Sotto into the list, or switch it on."}</div>${miniList(on)}</div>`;
const AX = {
  ask: [CHIP.needs(), howto(false, false, false), [btn("Open Accessibility", "primary")]],
  waiting: [
    CHIP.waiting(),
    howto(true, false, true),
    [btn("Open Accessibility"), btn("Skip for now", "primary")],
  ],
  stale: [
    CHIP.needs(),
    `<div class="stale">${icon("warning")}<div><div class="t-body">Switched on and still waiting?</div>
     <div class="t-label c2">macOS can keep the switch for an older copy of Sotto. Reset clears it and asks again.</div>
     ${btn("Reset and ask again")}</div></div>`,
    [btn("Skip for now", "primary")],
  ],
  allowed: [CHIP.allowed(), howto(true, true, true), [btn("Continue", "primary")]],
};
const accessibility = (state) => {
  const [chip, body, right] = AX[state];
  return frame({
    img: "onboard-3-accessibility",
    step: 3,
    title: "Let Sotto type for you",
    lede: "To put prompts where your cursor is, macOS needs Sotto switched on in Accessibility. Sotto never reads your screen.",
    stage: `<div class="card pcard">${who("accessibility", "Accessibility", "To type into your apps", chip, state === "allowed")}${body}</div>`,
    right,
  });
};
const helper = () => `<div class="ob-desk">
  <div class="sys"><div class="side"><i></i><i></i><i></i><i class="on"></i><i></i><i></i><i></i></div>
    <div class="main"><span class="t-title">Accessibility</span>
      <div class="list"><div class="mr"><span class="ghost-tile"></span><span class="bar"></span><span class="grow"></span><span class="switch on"></span></div>
      <div class="mr"><span class="ghost-tile"></span><span class="bar"></span><span class="grow"></span><span class="switch"></span></div>
      <div class="drop">${icon("plus", "icon-small")}Drop to add Sotto</div></div></div></div>
  <div class="helper"><img src="${APP_ICON}" alt=""><span class="grow"><span class="t-title">Drag Sotto into the list</span><span class="t-meta c2">Then switch it on.</span></span><span class="x">${icon("close", "icon-small")}</span></div>
</div>`;

// ---------- 4 Model ----------
function mrow({ title, meta, chip = "", on = false, open = false, more = "" }) {
  return `<div class="mrow${open ? " open" : ""}"><div class="head"><span class="radio${on ? " on" : ""}"></span><span class="grow"><span class="t-title">${title}</span><span class="t-meta c2">${meta}</span></span>${chip}</div>${open ? `<div class="more">${more}</div>` : ""}</div>`;
}
const keyRow = (open, extra = "") =>
  mrow({
    title: "Your API key",
    meta: "Anthropic, OpenAI, OpenRouter, Groq or Gemini",
    on: open,
    open,
    more: `<span class="field">sk-ant-api03-••••••••••••••••7Hq2</span>${extra || `<span class="t-meta c2">Anthropic key. Stored in your Keychain.</span>`}`,
  });
const cloudRow = () => mrow({ title: "Sotto Cloud", meta: "Free to start. We run the model for you." });
const MODEL = {
  scanning: [
    mrow({ title: "On this Mac", meta: "Looking for Ollama and LM Studio…", chip: CHIP.waiting() }),
    keyRow(false),
    cloudRow(),
    [btn("Test and continue", "primary", " disabled")],
  ],
  found: [
    mrow({
      title: "Ollama",
      meta: "qwen3-coder:30b, found on this Mac",
      chip: CHIP.allowed("Found"),
      on: true,
      open: true,
      more: `<span class="select">qwen3-coder:30b${icon("chevronDown", "icon-small")}</span><span class="t-meta c3">The largest coding model, picked for you.</span>`,
    }),
    keyRow(false),
    cloudRow(),
    [btn("Test and continue", "primary")],
  ],
  testing: [
    mrow({ title: "On this Mac", meta: "Nothing found. Install Ollama or LM Studio." }),
    keyRow(true),
    cloudRow(),
    [btn(`<span class="spin"></span>Testing`, "primary", " disabled")],
  ],
  error: [
    mrow({ title: "On this Mac", meta: "Nothing found. Install Ollama or LM Studio." }),
    keyRow(
      true,
      `<span class="t-meta" style="color:var(--danger)">That key didn't work (401 from Anthropic).</span>`,
    ),
    cloudRow(),
    [btn("Skip for now"), btn("Test again", "primary")],
  ],
};
const model = (state) => {
  const [a, b, c, right] = MODEL[state];
  return frame({
    img: "onboard-4-dictation",
    step: 4,
    title: "Pick who writes prompts",
    lede: "Sotto writes prompts with a language model. One on this Mac is free and private; you can change it any time.",
    stage: `<div class="card mcard">${a}${b}${c}</div>`,
    right,
  });
};

// ---------- 5 Try it ----------
const wave = () =>
  `<span class="wave">${Array.from({ length: 14 }, (_, i) => `<i style="height:${(25 + 75 * Math.abs(Math.sin(i * 1.3) * Math.cos(i * 0.4))).toFixed(0)}%"></i>`).join("")}</span>`;
const TRY = {
  ready: ["", `<span class="caret"></span>`, "", [btn("Skip for now", "primary")]],
  listening: [
    `<div class="pill" style="left:var(--space-16);top:calc(var(--space-48) + var(--space-8))">${ghost()}${wave()}</div>`,
    `<span class="caret"></span>`,
    "dim",
    [btn("Skip for now", "primary")],
  ],
  card: [
    `<div class="overlay mini-card"><div class="top">${ghost()}<span class="grow t-label">Practice · nothing is sent</span></div>
     <div class="prompt"><p>Relight the pool hall so it reads as late night:</p><ul><li>Only the lamps over the tables are lit.</li><li>Let everything else fall off into dark.</li></ul></div>
     <div class="bar"><span class="grow"></span><span class="o-btn">${icon("copy", "icon-small")}Copy</span><span class="o-btn primary">Insert<span class="o-key">⏎</span></span></div></div>`,
    `<span class="caret"></span>`,
    "",
    [btn("Skip for now", "primary")],
  ],
  inserted: [
    "",
    `Relight the pool hall so it reads as late night:<br>- Only the lamps over the tables are lit.<br>- Let everything else fall off into dark.<span class="caret"></span>`,
    "",
    [btn("Continue", "primary")],
  ],
};
const tryIt = (state) => {
  const [over, text, dim, right] = TRY[state];
  const top =
    state === "inserted"
      ? `<span class="ok t-label">${icon("check", "icon-small")}That's it. In an agent, Insert types it into the chat.</span>`
      : `<span class="t-caption c3">PRACTICE</span><span class="grow"></span><span class="t-meta c3">Hold</span>${keycap("fn")}`;
  return frame({
    img: "onboard-5-ready",
    step: 5,
    title: "Try it here",
    lede: "Hold fn and ask for a change to any project. Let go, and the prompt appears below. Nothing is sent.",
    stage: `<div class="well2"><div class="top">${top}</div><div class="text${dim ? " dim" : ""}">${text}</div>${over}</div>`,
    left: `${back}<span class="btn tertiary c2" style="margin-left:var(--space-16)">Use a different key</span>`,
    right,
  });
};

// ---------- 6 Done ----------
const done = (skipped) =>
  frame({
    img: "onboard-1-welcome",
    step: 6,
    title: "You're set",
    lede: "Hold fn in any app. In a coding agent you get a prompt; anywhere else, Sotto types what you say.",
    stage: `<div class="card dcard">
      <div class="drow">${icon("microphone", "icon-small")}<span class="t-body grow">Microphone</span>${CHIP.allowed()}</div>
      <div class="drow">${icon("insert", "icon-small")}<span class="t-body grow">Typing</span>${skipped ? `<span class="t-meta c2">Prompts go to the clipboard</span>${btn("Turn on", "secondary", " small")}` : CHIP.allowed()}</div>
      <div class="drow">${icon("models", "icon-small")}<span class="t-body grow">Model</span><span class="t-label c2">Ollama · qwen3-coder</span>${CHIP.allowed()}</div>
      <div class="drow">${icon("shortcuts", "icon-small")}<span class="t-body grow">Talk key</span>${keycap("fn")}</div>
      <div class="drow">${icon("general", "icon-small")}<span class="t-body grow">Open Sotto when you log in</span><span class="switch on"></span></div></div>`,
    left: `<span class="note t-meta c2">${ghost()}Sotto lives in the menu bar.</span>`,
    right: [btn("Open Sotto", "primary")],
  });

// ---------- screens ----------
const BUILD = {
  "1-welcome": welcome,
  "2-microphone-ask": () => microphone("ask"),
  "2-microphone-asking": () => microphone("asking"),
  "2-microphone-allowed": () => microphone("allowed"),
  "2-microphone-denied": () => microphone("denied"),
  "2b-speech": speech,
  "3-accessibility-ask": () => accessibility("ask"),
  "3-accessibility-waiting": () => accessibility("waiting"),
  "3-accessibility-stale": () => accessibility("stale"),
  "3-accessibility-allowed": () => accessibility("allowed"),
  "3-accessibility-helper": helper,
  "4-model-scanning": () => model("scanning"),
  "4-model-found": () => model("found"),
  "4-model-testing": () => model("testing"),
  "4-model-error": () => model("error"),
  "5-try-ready": () => tryIt("ready"),
  "5-try-listening": () => tryIt("listening"),
  "5-try-card": () => tryIt("card"),
  "5-try-inserted": () => tryIt("inserted"),
  "6-done": () => done(false),
  "6-done-skipped": () => done(true),
};
const SCREENS = {};
for (const [k, f] of Object.entries(BUILD)) {
  SCREENS[`onboarding-${k}-dark`] = () => ["dark", f()];
  SCREENS[`onboarding-${k}-light`] = () => ["light", f()];
}
module.exports = { SCREENS, BUILD, OUT };

if (require.main === module) {
  (async () => {
    const problems = [...M.lintCss(fs.readFileSync(path.join(ROOT, "design/app/v4/onboarding.css"), "utf8"))];
    for (const [name, build] of Object.entries(SCREENS))
      problems.push(...M.lintHtml(build()[1]).map((p) => `${name}: ${p}`));
    if (problems.length) {
      console.error(`token lint failed:\n  ${problems.join("\n  ")}`);
      process.exit(1);
    }
    const only = process.argv.includes("--only") ? process.argv[process.argv.indexOf("--only") + 1] : null;
    fs.mkdirSync(OUT, { recursive: true });
    const browser = await chromium.launch(M.LAUNCH);
    for (const [name, build] of Object.entries(SCREENS)) {
      if (only && !only.split(",").some((o) => name.includes(o))) continue;
      const [mode, body] = build();
      const file = await M.shoot(browser, name, mode, body);
      const dest = path.join(OUT, `${name.replace(/^onboarding-/, "")}.png`);
      fs.renameSync(file, dest);
      // 255 colours by median cut (quantize.py): a sixth of the size, flat UI colours exact
      execFileSync("python3", ["-I", path.join(__dirname, "quantize.py"), dest]);
      console.log(`wrote ${path.relative(ROOT, dest)}`);
    }
    await browser.close();
  })();
}
void esc;
