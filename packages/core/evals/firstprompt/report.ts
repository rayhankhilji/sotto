/**
 * Deterministic report over live runs: coverage (weighted recall of mustHit), facts kept, inventions, length and
 * latency, for dev and held-out, plus where coverage is lost. No model calls; never prints prompt text.
 *
 *   bun packages/core/evals/firstprompt/report.ts [--set main|stages|all] [--raw] <run.json> ... [--cases] [--misses]
 *
 * With the stage set it also prints the stage-appropriate rate: prompts whose shape fits their project stage.
 */
import { readFileSync } from "node:fs";
import {
  type CaseScore,
  type CaseSet,
  loadCases,
  mean,
  promptOf,
  type RunFile,
  rawRun,
  stageFailures,
  summarize,
} from "./score.ts";

const argv = process.argv.slice(2);
const setFlag = argv.indexOf("--set");
const cases = loadCases((setFlag === -1 ? "main" : argv[setFlag + 1]) as CaseSet);
const files: { name: string; run: RunFile }[] = [];
if (argv.includes("--raw")) files.push({ name: "raw first prompt", run: rawRun(cases) });
for (const f of argv.filter((a) => a.endsWith(".json")))
  files.push({ name: f.split("/").pop() as string, run: JSON.parse(readFileSync(f, "utf8")) });

const pct = (x: number) => `${(100 * x).toFixed(1)}%`;
const ms = (x: number | null) => (x === null ? "-" : `${(x / 1000).toFixed(2)}s`);

console.log(
  "| run | split | n | coverage | kept (all-kept) | invented | words p50 | first preview p50 / p95 | total p50 / p95 | errors |",
);
console.log("|---|---|---|---|---|---|---|---|---|---|");
const all: Record<string, CaseScore[]> = {};
for (const { name, run } of files) {
  for (const split of ["dev", "heldout", "stage", "all"] as const) {
    const { summary: s, scores } = summarize(run, cases, (c) => split === "all" || c.split === split);
    if (split === "all") all[name] = scores;
    if (s.n === 0 && split !== "all") continue;
    console.log(
      `| ${name} | ${split} | ${s.n} | ${pct(s.coverage)} | ${pct(s.keptRate)} (${s.keptAll}/${s.n}) | ${s.invented} | ${s.wordsP50 ?? "-"} | ${ms(s.firstPreview.p50)} / ${ms(s.firstPreview.p95)} | ${ms(s.total.p50)} / ${ms(s.total.p95)} | ${s.errors + s.questions} |`,
    );
  }
}

if (argv.includes("--cases")) {
  console.log(`\n| case | split | ${files.map((f) => f.name).join(" | ")} |`);
  console.log(`|---|---|${files.map(() => "---").join("|")}|`);
  for (const c of cases) {
    const cells = files.map(({ name }) => {
      const ss = (all[name] ?? []).filter((s) => s.id === c.id);
      if (!ss.length) return "-";
      const flags = ss.flatMap((s) => [...s.dropped.map((d) => `-${d}`), ...s.invented.map((i) => `+${i}`)]);
      return `${pct(mean(ss.map((s) => s.coverage)))}${flags.length ? ` (${flags.join(", ")})` : ""}`;
    });
    console.log(`| ${c.id} | ${c.split} | ${cells.join(" | ")} |`);
  }
}

if (argv.includes("--misses")) {
  // The concepts each run misses most, weighted, across both variants.
  for (const { name } of files) {
    const miss = new Map<string, number>();
    for (const s of all[name] ?? []) {
      const c = cases.find((x) => x.id === s.id);
      for (const label of s.missed) {
        const w = c?.mustHit.find((g) => g.label === label)?.weight ?? 1;
        const key = `${s.id}: ${label}`;
        miss.set(key, (miss.get(key) ?? 0) + w);
      }
    }
    const top = [...miss.entries()].sort((a, b) => b[1] - a[1]).slice(0, 40);
    console.log(`\nMost-missed concepts, ${name} (weight x variants):`);
    for (const [k, v] of top) console.log(`  ${v}  ${k}`);
  }
}

const stageCases = cases.filter((c) => c.stage);
if (stageCases.length) {
  console.log("\n| run | stage | stage-appropriate | failures |");
  console.log("|---|---|---|---|");
  for (const { name, run } of files) {
    for (const stage of ["greenfield", "early", "established", "all"]) {
      const sub = stageCases.filter((c) => stage === "all" || c.stage === stage);
      let ok = 0;
      let n = 0;
      const why = new Map<string, number>();
      for (const c of sub)
        for (const r of run.records.filter((x) => x.id === c.id)) {
          const p = promptOf(r);
          if (p === null) continue;
          n++;
          const f = stageFailures(c, p);
          if (!f.length) ok++;
          for (const x of f) why.set(x, (why.get(x) ?? 0) + 1);
        }
      if (!n) continue;
      const fails = [...why.entries()].map(([k, v]) => `${k} ${v}`).join("; ");
      console.log(`| ${name} | ${stage} | ${ok}/${n} (${pct(ok / n)}) | ${fails || "-"} |`);
    }
  }
}
