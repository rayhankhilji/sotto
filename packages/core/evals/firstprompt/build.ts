/**
 * Outcome eval: does a prompt get a better *built result* than the person's own words? Each case is a request that
 * yields one self-contained HTML file. One builder model, same settings and one turn for every arm, builds from:
 * the raw text, and each compiled prompt (run files from live.ts, record `run` r feeds build repeat r). Then every
 * build is loaded in headless Chrome (console errors, the same scripted interaction, the same screenshots), checked
 * element by element against what the person asked for, and the arms' screenshots are ranked blind per repeat in a
 * random, recorded order. Spends money: run `scripts/openrouter-budget.sh` first. Never part of `bun test`.
 *
 *   bun packages/core/evals/firstprompt/build.ts --out <dir> --case <id>[,<id>] --arm <name>=<run.json> ... \
 *     [--repeat 2] [--builder anthropic/claude-sonnet-5.6] [--checker anthropic/claude-sonnet-5.6] \
 *     [--ranker anthropic/claude-opus-5.6] [--steps build,play,check,rank]
 *
 * Needs `playwright-core` (PLAYWRIGHT_CORE=<path to its index.mjs> or installed) and Chrome (CHROME=<path>).
 * Prompts and built files go to <dir> only, never the log.
 */
import { randomInt } from "node:crypto";
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { type FirstPromptCase, loadCases, promptOf, type RunFile } from "./score.ts";

const argv = process.argv.slice(2);
const flag = (name: string) => {
  const i = argv.indexOf(name);
  return i === -1 ? undefined : argv[i + 1];
};
const out = flag("--out");
const ids = flag("--case")?.split(",") ?? [];
if (!out || !ids.length) {
  console.error("usage: build.ts --out <dir> --case <id>[,<id>] --arm <name>=<run.json> ...");
  process.exit(2);
}
const repeat = Number(flag("--repeat") ?? 2) || 2;
const builder = flag("--builder") ?? "anthropic/claude-sonnet-5.6";
const checker = flag("--checker") ?? "anthropic/claude-sonnet-5.6";
const ranker = flag("--ranker") ?? "anthropic/claude-opus-5.6";
const steps = (flag("--steps") ?? "build,play,check,rank").split(",");
const arms: { name: string; run: RunFile | null }[] = [{ name: "raw", run: null }];
argv.forEach((a, i) => {
  if (a !== "--arm") return;
  const [name, file] = (argv[i + 1] as string).split("=") as [string, string];
  arms.push({ name, run: JSON.parse(readFileSync(file, "utf8")) });
});
const cases = loadCases("all").filter((c) => ids.includes(c.id));
const KEY = process.env.OPENROUTER_API_KEY ?? "proxy-injected";
let spent = 0;

/** What the builder is told, identically for every arm: one file, one turn. */
const BUILD_SYSTEM =
  "You are a coding agent working in an empty folder. Build what the user asks for as one complete, self-contained `index.html` (inline CSS and JavaScript; libraries may be loaded from a CDN such as jsdelivr or unpkg). Reply with the whole file in a single ```html code block and nothing else.";

interface Reply {
  text: string;
  finish: string;
  cost: number;
}

async function chat(model: string, messages: unknown[], maxTokens: number, json = false): Promise<string> {
  return (await call(model, messages, maxTokens, json)).text;
}

/** One completion. Thinking stays low: it counts against max_tokens, and a cut-off file is a broken build. */
async function call(model: string, messages: unknown[], maxTokens: number, json = false): Promise<Reply> {
  for (let attempt = 0; attempt < 3; attempt++) {
    const res = await fetch("https://openrouter.ai/api/v1/chat/completions", {
      method: "POST",
      headers: { Authorization: `Bearer ${KEY}`, "Content-Type": "application/json" },
      body: JSON.stringify({
        model,
        messages,
        max_tokens: maxTokens,
        reasoning: { effort: "low" },
        usage: { include: true },
        ...(json ? { response_format: { type: "json_object" } } : {}),
      }),
    });
    const body = (await res.json()) as {
      choices?: { message?: { content?: string }; finish_reason?: string }[];
      usage?: { cost?: number };
      error?: { message: string };
    };
    const cost = body.usage?.cost ?? 0;
    spent += cost;
    const text = body.choices?.[0]?.message?.content;
    if (text) return { text, finish: body.choices?.[0]?.finish_reason ?? "", cost };
    console.error(`  ${model}: ${body.error?.message ?? "empty reply"}; retrying`);
  }
  throw new Error(`${model} gave no reply`);
}

function promptFor(c: FirstPromptCase, arm: (typeof arms)[number], r: number): string | null {
  if (!arm.run) return c.typed;
  const recs = arm.run.records.filter((x) => x.id === c.id && x.variant === "typed");
  const rec = recs.find((x) => (x.run ?? 0) === r) ?? recs[0];
  return rec ? promptOf(rec) : null;
}

const dirFor = (c: FirstPromptCase) => join(out, c.id.replace("@", "_"));
const file = (c: FirstPromptCase, arm: string, r: number, ext: string) =>
  join(dirFor(c), `${arm}-${r}.${ext}`);

async function build() {
  const jobs = cases.flatMap((c) =>
    arms.flatMap((arm) => Array.from({ length: repeat }, (_, r) => ({ c, arm, r }))),
  );
  await Promise.all(
    jobs.map(async ({ c, arm, r }) => {
      mkdirSync(dirFor(c), { recursive: true });
      if (existsSync(file(c, arm.name, r, "html"))) return;
      const prompt = promptFor(c, arm, r);
      if (!prompt) return console.error(`  no prompt for ${c.id} ${arm.name} ${r}`);
      writeFileSync(file(c, arm.name, r, "prompt.md"), prompt);
      const t0 = performance.now();
      const reply = await call(
        builder,
        [
          { role: "system", content: BUILD_SYSTEM },
          { role: "user", content: prompt },
        ],
        64000,
      );
      const html = /```html\s*([\s\S]*?)(?:```|$)/.exec(reply.text)?.[1] ?? reply.text;
      writeFileSync(file(c, arm.name, r, "html"), html);
      const seconds = (performance.now() - t0) / 1000;
      writeFileSync(
        file(c, arm.name, r, "build.json"),
        JSON.stringify({ builder, chars: html.length, finish: reply.finish, cost: reply.cost, seconds }),
      );
      console.log(
        `built ${c.id} ${arm.name}#${r}: ${html.length} chars, ${reply.finish}, $${reply.cost.toFixed(3)}, ${seconds.toFixed(0)}s`,
      );
    }),
  );
}

/**
 * Runs in the page: the centre of the control a person would press to start (a button whose own text starts with
 * a start word beats a hint in the instructions such as "<b>Tap Space</b> to step"), or null. A string, so this
 * project's types (no DOM) don't apply to it.
 */
const FIND_START = `(() => {
  const re = /^\\s*(start|play|begin|enter|click|tap|press|new game|launch|cross|walk)/i;
  let best = null;
  for (const el of document.querySelectorAll("body *")) {
    const own = Array.from(el.childNodes).filter((n) => n.nodeType === 3).map((n) => n.textContent || "").join("");
    if (!re.test(own || (el.children.length === 0 ? el.textContent || "" : ""))) continue;
    const r = el.getBoundingClientRect();
    const style = getComputedStyle(el);
    if (r.width < 4 || r.height < 4 || style.visibility === "hidden" || style.display === "none") continue;
    const control = el.matches("button, a, [role=button], input");
    const area = r.width * r.height * (control ? 0.0001 : 1);
    if (!best || area < best.area) best = { x: r.x + r.width / 2, y: r.y + r.height / 2, area };
  }
  return best;
})()`;

/** The same scripted interaction for every build of a case, by what kind of thing it is. */
function kindOf(c: FirstPromptCase): "game" | "pointer" | "static" {
  if (/game|play|walk/.test(c.typed)) return "game";
  if (/mouse|hover|drag|scroll/.test(c.typed)) return "pointer";
  return "static";
}

async function play() {
  const pw = await import(process.env.PLAYWRIGHT_CORE ?? "playwright-core");
  const proxy = process.env.HTTPS_PROXY ?? process.env.https_proxy;
  const browser = await pw.chromium.launch({
    executablePath: process.env.CHROME ?? "/usr/bin/google-chrome",
    args: [
      "--use-gl=swiftshader",
      "--enable-unsafe-swiftshader",
      "--ignore-gpu-blocklist",
      "--autoplay-policy=no-user-gesture-required",
    ],
    ...(proxy ? { proxy: { server: proxy } } : {}),
  });
  for (const c of cases)
    for (const arm of arms)
      for (let r = 0; r < repeat; r++) {
        const html = file(c, arm.name, r, "html");
        if (!existsSync(html)) continue;
        const ctx = await browser.newContext({
          viewport: { width: 1280, height: 720 },
          ignoreHTTPSErrors: true,
        });
        const page = await ctx.newPage();
        const errors: string[] = [];
        page.on("pageerror", (e: Error) => errors.push(`pageerror: ${e.message.slice(0, 200)}`));
        page.on("console", (m: { type: () => string; text: () => string }) => {
          if (m.type() === "error") errors.push(`console: ${m.text().slice(0, 200)}`);
        });
        const shots: string[] = [];
        const shot = async (label: string) => {
          const p = file(c, arm.name, r, `${shots.length}-${label}.png`);
          await page.screenshot({ path: p });
          shots.push(p);
        };
        try {
          await page.goto(`file://${html}`, { waitUntil: "load", timeout: 30000 });
          // Software GL is slow: give generation up to 60 s to finish ("loading", "shaping", "generating" gone).
          for (let t = 0; t < 60; t++) {
            const busy = await page.evaluate(
              "/loading|shaping|generating|building|preparing/i.test(document.body ? document.body.textContent : '')",
            );
            if (!busy) break;
            await page.waitForTimeout(1000);
          }
          await page.waitForTimeout(1500);
          await shot("load");
          // Start it the way a person would: a start or play button if there is one, else a click, Enter and Space.
          const target = (await page.evaluate(FIND_START)) as { x: number; y: number } | null;
          await page.mouse.click(target?.x ?? 640, target?.y ?? 360);
          await page.keyboard.press("Enter");
          await page.waitForTimeout(2500);
          const kind = kindOf(c);
          if (kind === "game") {
            for (const k of ["w", "ArrowUp"]) await page.keyboard.down(k);
            await page.waitForTimeout(3000);
            await shot("walk");
            await page.keyboard.down("Shift");
            await page.waitForTimeout(4000);
            await shot("run");
            await page.keyboard.up("Shift");
            for (const k of ["w", "ArrowUp"]) await page.keyboard.up(k);
            await page.waitForTimeout(6000);
            await shot("later");
          } else if (kind === "pointer") {
            for (let i = 0; i < 40; i++)
              await page.mouse.move(640 + 220 * Math.cos(i / 4), 360 + 140 * Math.sin(i / 4), { steps: 2 });
            await shot("pointer");
            await page.mouse.move(1200, 100, { steps: 5 });
            await page.waitForTimeout(2500);
            await shot("idle");
          } else {
            await page.mouse.move(700, 400, { steps: 5 });
            await page.waitForTimeout(1500);
            await shot("hover");
          }
        } catch (e) {
          errors.push(`load: ${(e as Error).message.slice(0, 200)}`);
        }
        writeFileSync(file(c, arm.name, r, "play.json"), JSON.stringify({ errors, shots }, null, 2));
        console.log(`played ${c.id} ${arm.name}#${r}: ${errors.length} errors, ${shots.length} screenshots`);
        await ctx.close();
      }
  await browser.close();
}

const image = (p: string) => ({
  type: "image_url",
  image_url: { url: `data:image/png;base64,${readFileSync(p).toString("base64")}` },
});

/** Every element the person asked for, checked against the build's screenshots and its source. */
async function check() {
  const jobs = cases.flatMap((c) =>
    arms.flatMap((arm) => Array.from({ length: repeat }, (_, r) => ({ c, arm, r }))),
  );
  await Promise.all(
    jobs.map(async ({ c, arm, r }) => {
      const playFile = file(c, arm.name, r, "play.json");
      if (!existsSync(playFile) || existsSync(file(c, arm.name, r, "check.json"))) return;
      const { shots, errors } = JSON.parse(readFileSync(playFile, "utf8")) as {
        shots: string[];
        errors: string[];
      };
      const elements = c.mustKeep.filter((g) => !g.only || g.only === "typed").map((g) => g.label);
      const source = readFileSync(file(c, arm.name, r, "html"), "utf8").slice(0, 120000);
      const text = `A person asked an AI tool for this:\n<<<\n${c.typed}\n>>>\n\nBelow are screenshots of what was built (in order: ${shots.map((s) => /\.\d+-(\w+)\.png$/.exec(s)?.[1] ?? "shot").join(", ")}; the scripted input was: click, hold W/Up, then hold Shift as well, then release) and its full source. Console errors: ${errors.length ? errors.join(" | ") : "none"}.\n\nFor each element the person asked for, say whether the build delivers it: "yes" (implemented and working as asked), "partial" (present but clearly weaker than asked, or broken), or "no". Judge from the screenshots and the source together. Elements: ${JSON.stringify(elements)}.\n\nAlso say whether the page runs (renders and responds without fatal errors).\n\nReply with JSON: {"runs": true|false, "elements": {"<element>": "yes"|"partial"|"no"}, "note": "<one sentence>"}\n\nSource:\n<<<\n${source}\n>>>`;
      const reply = await chat(
        checker,
        [{ role: "user", content: [{ type: "text", text }, ...shots.map(image)] }],
        2000,
        true,
      );
      writeFileSync(file(c, arm.name, r, "check.json"), reply);
      console.log(`checked ${c.id} ${arm.name}#${r}`);
    }),
  );
}

/** Per case and repeat: the arms' screenshots ranked blind, in a random order that is recorded. */
async function rank() {
  for (const c of cases)
    for (let r = 0; r < repeat; r++) {
      const target = join(dirFor(c), `rank-${r}.json`);
      if (existsSync(target)) continue;
      const present = arms.filter((a) => existsSync(file(c, a.name, r, "play.json")));
      const order = [...present];
      for (let i = order.length - 1; i > 0; i--) {
        const j = randomInt(i + 1);
        [order[i], order[j]] = [order[j] as (typeof order)[number], order[i] as (typeof order)[number]];
      }
      const letters = order.map((_, i) => String.fromCharCode(65 + i));
      const content: unknown[] = [
        {
          type: "text",
          text: `A person asked an AI tool for this:\n<<<\n${c.typed}\n>>>\n\n${order.length} builds were made. Each is shown as the same sequence of screenshots under the same scripted input. Rank them by which best delivers what this person meant: everything they asked for, the look and feel they described, and that it works. Reply with JSON: {"ranking": ["<letter>", ...best first], "reason": "<two sentences>"}`,
        },
      ];
      order.forEach((a, i) => {
        const { shots, errors } = JSON.parse(readFileSync(file(c, a.name, r, "play.json"), "utf8")) as {
          shots: string[];
          errors: string[];
        };
        content.push({ type: "text", text: `Build ${letters[i]} (console errors: ${errors.length}):` });
        content.push(...shots.map(image));
      });
      const reply = await chat(ranker, [{ role: "user", content }], 1500, true);
      const v = JSON.parse(/\{[\s\S]*\}/.exec(reply)?.[0] ?? "{}") as { ranking?: string[]; reason?: string };
      const ranking = (v.ranking ?? []).map((l) => order[letters.indexOf(l)]?.name ?? "?");
      writeFileSync(
        target,
        JSON.stringify({ order: order.map((a) => a.name), ranking, reason: v.reason }, null, 2),
      );
      console.log(`ranked ${c.id}#${r}: ${ranking.join(" > ")}`);
    }
}

function summary() {
  console.log(
    "\n| case | arm | builds | runs | elements yes / partial / no | errors (mean) | rank 1st | mean rank |",
  );
  console.log("|---|---|---|---|---|---|---|---|");
  for (const c of cases)
    for (const arm of arms) {
      let builds = 0;
      let runs = 0;
      let errs = 0;
      const el = { yes: 0, partial: 0, no: 0 };
      let firsts = 0;
      const ranks: number[] = [];
      for (let r = 0; r < repeat; r++) {
        const pf = file(c, arm.name, r, "play.json");
        if (!existsSync(pf)) continue;
        builds++;
        errs += (JSON.parse(readFileSync(pf, "utf8")) as { errors: string[] }).errors.length;
        const cf = file(c, arm.name, r, "check.json");
        if (existsSync(cf)) {
          const v = JSON.parse(/\{[\s\S]*\}/.exec(readFileSync(cf, "utf8"))?.[0] ?? "{}") as {
            runs?: boolean;
            elements?: Record<string, string>;
          };
          if (v.runs) runs++;
          for (const x of Object.values(v.elements ?? {})) if (x in el) el[x as keyof typeof el]++;
        }
        const rf = join(dirFor(c), `rank-${r}.json`);
        if (existsSync(rf)) {
          const at = (JSON.parse(readFileSync(rf, "utf8")) as { ranking: string[] }).ranking.indexOf(
            arm.name,
          );
          if (at === 0) firsts++;
          if (at >= 0) ranks.push(at + 1);
        }
      }
      const mr = ranks.length ? (ranks.reduce((a, b) => a + b, 0) / ranks.length).toFixed(2) : "-";
      console.log(
        `| ${c.id} | ${arm.name} | ${builds} | ${runs}/${builds} | ${el.yes} / ${el.partial} / ${el.no} | ${builds ? (errs / builds).toFixed(1) : "-"} | ${firsts}/${ranks.length} | ${mr} |`,
      );
    }
}

if (steps.includes("build")) await build();
if (steps.includes("play")) await play();
if (steps.includes("check")) await check();
if (steps.includes("rank")) await rank();
summary();
console.log(`\nspent this run: $${spent.toFixed(4)}`);
