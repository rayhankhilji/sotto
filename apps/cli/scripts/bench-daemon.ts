/**
 * How lean is the daemon: binary size, cold start to the sotto.hello reply, idle RSS and idle CPU.
 *
 *   bun apps/cli/scripts/bench-daemon.ts [path/to/sotto] [--runs 20] [--idle-s 10]
 *
 * Cold start = spawn to the hello reply on stdout (the Mac app's first round trip). Idle CPU = user+sys
 * ticks over the idle window after hello, read from /proc (Linux only); 0 means no timers firing.
 */
import { mkdtemp } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";

const args = process.argv.slice(2);
const opt = (name: string, fallback: string) => {
  const i = args.indexOf(`--${name}`);
  return i === -1 ? fallback : (args[i + 1] ?? fallback);
};
const bin =
  args.find((a, i) => !a.startsWith("--") && !args[i - 1]?.startsWith("--")) ??
  "apps/cli/dist/sotto-linux-x64";
const runs = Number(opt("runs", "20"));
const idleS = Number(opt("idle-s", "10"));
const env = { ...process.env, SOTTO_CONFIG_DIR: await mkdtemp(join(tmpdir(), "sotto-bench-")) };
const HELLO = `${JSON.stringify({ jsonrpc: "2.0", id: 1, method: "sotto.hello", params: { client: "bench", version: "0" } })}\n`;

async function start() {
  const started = performance.now();
  const proc = Bun.spawn([bin, "daemon"], { stdin: "pipe", stdout: "pipe", stderr: "ignore", env });
  proc.stdin.write(HELLO);
  proc.stdin.flush();
  const reader = proc.stdout.getReader();
  let text = "";
  while (!text.includes("\n")) {
    const { value, done } = await reader.read();
    if (done) throw new Error("daemon exited before replying");
    text += new TextDecoder().decode(value);
  }
  const ms = performance.now() - started;
  if (!text.includes('"protocol":1')) throw new Error(`unexpected reply: ${text}`);
  reader.releaseLock();
  return { proc, ms };
}

function ticks(pid: number): number {
  const stat = require("node:fs").readFileSync(`/proc/${pid}/stat`, "utf8") as string;
  const fields = stat.slice(stat.lastIndexOf(")") + 2).split(" ");
  return Number(fields[11]) + Number(fields[12]); // utime + stime, in clock ticks
}

function rssMb(pid: number): number {
  const status = require("node:fs").readFileSync(`/proc/${pid}/status`, "utf8") as string;
  const kb = Number(/VmRSS:\s+(\d+)/.exec(status)?.[1] ?? 0);
  return kb / 1024;
}

const times: number[] = [];
for (let i = 0; i < runs; i++) {
  const { proc, ms } = await start();
  times.push(ms);
  proc.stdin.end();
  await proc.exited;
}
times.sort((a, b) => a - b);
const pct = (p: number) => times[Math.min(times.length - 1, Math.ceil((p / 100) * times.length) - 1)] ?? 0;

const { proc } = await start();
await Bun.sleep(1000);
const rssAfterHello = rssMb(proc.pid);
const before = ticks(proc.pid);
await Bun.sleep(idleS * 1000);
const idleTicks = ticks(proc.pid) - before;
const rssIdle = rssMb(proc.pid);
proc.stdin.end();
await proc.exited;

const size = Bun.file(bin).size / 1024 / 1024;
console.log(`binary          ${size.toFixed(1)} MB  (${bin})`);
console.log(
  `cold start      p50 ${pct(50).toFixed(0)} ms  p95 ${pct(95).toFixed(0)} ms  (spawn → hello reply, n=${runs})`,
);
console.log(
  `idle RSS        ${rssAfterHello.toFixed(1)} MB after hello, ${rssIdle.toFixed(1)} MB after ${idleS} s`,
);
console.log(`idle CPU        ${idleTicks} ticks in ${idleS} s`);
