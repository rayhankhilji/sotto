/**
 * Print the matrix eval: overall score, by work type, harness kind and model provider, the most-failed checks
 * and the work-type classifier's accuracy.
 *
 *   bun packages/core/evals/matrix/report.ts [--outputs path] [--failures] [--json]
 */
import { loadCatalog, targetById } from "../../../../catalog/catalog.ts";
import {
  classify,
  failureCounts,
  groupBy,
  loadCases,
  loadOutputs,
  mean,
  scoreAll,
  targetModel,
} from "./score.ts";

const argv = process.argv.slice(2);
const at = argv.indexOf("--outputs");
const c = loadCatalog();
const cases = loadCases();
const outputs = at === -1 ? loadOutputs() : loadOutputs(argv[at + 1]);
const scored = scoreAll(c, cases, outputs);
const pct = (x: number) => `${(x * 100).toFixed(1)}%`;
const kind = (h: string) => targetById(c, h)?.kind ?? "?";
const prov = (h: string, m: string | null) => {
  const t = targetById(c, h);
  return t ? targetModel(c, t, m).provider : "?";
};
const classes = classify(c, cases);

if (argv.includes("--json")) {
  console.log(
    JSON.stringify({
      overall: mean(scored.map((s) => s.score)),
      byWorkType: groupBy(scored, (s) => cases.find((k) => k.id === s.output.case)?.workType ?? "?"),
      byKind: groupBy(scored, (s) => kind(s.output.harness)),
      byProvider: groupBy(scored, (s) => prov(s.output.harness, s.output.model)),
      failures: failureCounts(scored),
      classifier: mean(classes.map((x) => (x.ok ? 1 : 0))),
    }),
  );
  process.exit(0);
}

const table = (title: string, rows: [string, number, number][]) => {
  console.log(`\n${title}`);
  for (const [k, v, n] of rows) console.log(`  ${k.padEnd(22)} ${pct(v).padStart(6)}  (${n})`);
};
console.log(
  `matrix: ${cases.length} cases, ${outputs.length} prompts, overall ${pct(mean(scored.map((s) => s.score)))}`,
);
table(
  "by work type",
  groupBy(scored, (s) => cases.find((k) => k.id === s.output.case)?.workType ?? "?"),
);
table(
  "by harness kind",
  groupBy(scored, (s) => kind(s.output.harness)),
);
table(
  "by model provider",
  groupBy(scored, (s) => prov(s.output.harness, s.output.model)),
);
console.log("\nmost-failed checks (failed / applicable)");
for (const [k, f, t] of failureCounts(scored).filter(([, f]) => f > 0))
  console.log(`  ${k.padEnd(22)} ${f}/${t}`);
console.log(`\nwork-type classifier (top two): ${pct(mean(classes.map((x) => (x.ok ? 1 : 0))))}`);
for (const x of classes.filter((x) => !x.ok))
  console.log(`  ${x.id}: wanted ${x.want}, got ${x.got.join(", ") || "none"}`);
if (argv.includes("--failures")) {
  for (const s of scored.filter((s) => s.score < 1)) {
    const bad = s.checks.filter((x) => !x.pass).map((x) => (x.detail ? `${x.name} (${x.detail})` : x.name));
    console.log(
      `\n${s.output.case} / ${s.output.harness} / ${s.output.model ?? "default"}: ${pct(s.score)}\n  ${bad.join("\n  ")}`,
    );
  }
}
