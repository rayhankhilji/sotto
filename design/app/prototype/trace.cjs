// Records a Chromium performance trace of the real-time tour (not frame-stepped) and reports, for every morph
// (marked with performance.mark in overlay.js), the compositor's frames (presented, no update needed, dropped),
// the longest main-thread task, and any Layout or Paint on the renderer's main thread after the state-change frame.
// Run: NODE_PATH=$(npm root -g) node design/app/prototype/trace.cjs [--seconds=58] [--out=trace.json]
const { chromium } = require("playwright");
const fs = require("node:fs");
const path = require("node:path");

const flag = (n, d) => {
  const a = process.argv.find((x) => x.startsWith(`--${n}=`));
  return a ? a.slice(n.length + 3) : d;
};
const SECONDS = Number(flag("seconds", "58"));
const OUT = flag("out", "");
// The first frame of a morph is the state change (content is built, text is pasted): layout is expected there.
const SKIP_MS = Number(flag("skip", "34"));

(async () => {
  const browser = await chromium.launch({ args: ["--enable-gpu-rasterization", "--ignore-gpu-blocklist"] });
  const page = await browser.newPage({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 2 });
  const cdp = await page.context().newCDPSession(page);
  const events = [];
  cdp.on("Tracing.dataCollected", (e) => events.push(...e.value));
  const done = new Promise((r) => cdp.once("Tracing.tracingComplete", r));
  const file = `file://${path.join(__dirname, "overlay.html")}?autoplay&nohud`;
  await cdp.send("Tracing.start", {
    transferMode: "ReportEvents",
    traceConfig: {
      includedCategories: [
        "devtools.timeline",
        "disabled-by-default-devtools.timeline",
        "disabled-by-default-devtools.timeline.frame",
        "blink.user_timing",
        "benchmark",
        "cc",
      ],
    },
  });
  await page.goto(file);
  await page.waitForFunction(() => globalThis.__ready === true);
  await page.waitForTimeout(SECONDS * 1000);
  await cdp.send("Tracing.end");
  await done;
  await browser.close();
  if (OUT) fs.writeFileSync(OUT, JSON.stringify({ traceEvents: events }));

  // the renderer main thread is the one that ran the page's performance marks
  const marks = events.filter((e) => e.cat.includes("blink.user_timing") && /-(start|end)$/.test(e.name));
  if (!marks.length) throw new Error("no morph marks in the trace");
  const { pid, tid } = marks[0];
  const main = events.filter((e) => e.pid === pid && e.tid === tid);
  const windows = [];
  const open = new Map();
  for (const m of marks.sort((a, b) => a.ts - b.ts)) {
    const name = m.name.replace(/-(start|end)$/, "");
    if (m.name.endsWith("-start")) open.set(name, m.ts);
    else if (open.has(name)) {
      windows.push({ name, a: open.get(name), b: m.ts });
      open.delete(name);
    }
  }
  // frames: the compositor's per-frame reporter says presented or dropped
  const reports = events.filter((e) => e.name === "PipelineReporter" && e.ph === "b");
  const state = (e) => e.args?.frame_reporter?.state ?? e.args?.chrome_frame_reporter?.state ?? "";
  const rows = [];
  for (const w of windows) {
    const a = w.a + SKIP_MS * 1000;
    const inW = (e) => e.ts >= a && e.ts <= w.b;
    const count = (names) => main.filter((e) => inW(e) && names.includes(e.name) && e.ph !== "E").length;
    const rep = reports.filter(inW);
    const by = (re) => rep.filter((e) => re.test(state(e))).length;
    const tasks = main.filter((e) => inW(e) && e.name === "RunTask" && e.ph === "X").map((e) => e.dur / 1000);
    rows.push({
      morph: w.name,
      ms: Math.round((w.b - w.a) / 1000),
      frames: rep.length,
      presented: by(/PRESENTED/),
      noUpdate: by(/NO_UPDATE/),
      dropped: by(/DROPPED/),
      layout: count(["Layout"]),
      paint: count(["Paint", "PaintImage"]),
      styleRecalc: count(["UpdateLayoutTree"]),
      maxMainTaskMs: +Math.max(0, ...tasks).toFixed(1),
    });
  }
  console.table(rows);
  const sum = (k) => rows.reduce((s, r) => s + r[k], 0);
  console.log(
    JSON.stringify({
      morphs: rows.length,
      presented: sum("presented"),
      dropped: sum("dropped"),
      layout: sum("layout"),
      paint: sum("paint"),
      frames: sum("frames"),
      maxMainTaskMs: Math.max(...rows.map((r) => r.maxMainTaskMs)),
    }),
  );
})();
