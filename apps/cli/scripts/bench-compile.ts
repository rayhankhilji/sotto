/**
 * Where compile.run's time goes, per stage, the way the Mac app drives the daemon: at key-down provider.warm and
 * context.gather, then the user talks, then compile.run. Works with either engine binary; the stage split comes
 * from the result's `timings.stages` (the Rust engine) and the progress notifications.
 *
 *   bun apps/cli/scripts/bench-compile.ts [path/to/sotto] [--runs 10] [--ttft 600] [--tps 200] [--talk 1500]
 *   scripts/openrouter-budget.sh && bun apps/cli/scripts/bench-compile.ts apps/engine/target/release/sotto \
 *     --model openrouter/<vendor>/<model> --runs 5
 *
 * Without --model it runs against a local fake model that answers the design examples' recorded intents
 * (design/examples/intents.json) after a fixed time to first token (--ttft) plus generation at --tps tokens a
 * second (4 characters a token), streamed when the request asks for it. --only <ids> picks examples;
 * --json <path> writes every sample. --proxy serves the fake model over TLS behind a local CONNECT proxy (as a
 * corporate HTTPS_PROXY would) and counts the tunnels the engine opens.
 */
import { mkdtempSync, writeFileSync } from "node:fs";
import { createConnection, createServer } from "node:net";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";

const ROOT = resolve(import.meta.dir, "../../..");
const args = process.argv.slice(2);
const opt = (name: string, fallback: string) => {
  const i = args.indexOf(`--${name}`);
  return i === -1 ? fallback : (args[i + 1] ?? fallback);
};
const bin = resolve(
  args.find((a, i) => !a.startsWith("--") && !args[i - 1]?.startsWith("--")) ??
    "apps/engine/target/release/sotto",
);
const runs = Number(opt("runs", "10"));
const ttft = Number(opt("ttft", "600"));
const tps = Number(opt("tps", "200"));
const talk = Number(opt("talk", "1500"));
const live = opt("model", "");
const jsonOut = opt("json", "");
const only = opt("only", "");
const viaProxy = args.includes("--proxy");

interface Example {
  id: string;
  utterance: string;
  agent: string;
}
const examples = (await Bun.file(join(ROOT, "design/examples/examples.json")).json()) as Example[];
const intents = (await Bun.file(join(ROOT, "design/examples/intents.json")).json()) as Record<
  string,
  unknown
>;
const replyFor = (said: string) => {
  const example = examples.find((e) => said.includes(e.utterance.slice(0, 40)));
  return JSON.stringify(intents[example?.id ?? "pool-hall"]);
};

const dir = mkdtempSync(join(tmpdir(), "sotto-bench-compile-"));
let tls: { cert: string; key: string } | undefined;
if (viaProxy && !live) {
  // A throwaway CA and a localhost certificate it signs (rustls won't take a CA certificate as the server's).
  const at = (name: string) => join(dir, name);
  const steps = [
    ["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1", "-subj", "/CN=bench CA"].concat([
      "-keyout",
      at("ca.key"),
      "-out",
      at("ca.pem"),
    ]),
    [
      "req",
      "-newkey",
      "rsa:2048",
      "-nodes",
      "-subj",
      "/CN=localhost",
      "-keyout",
      at("key.pem"),
      "-out",
      at("leaf.csr"),
    ],
    [
      "x509",
      "-req",
      "-in",
      at("leaf.csr"),
      "-CA",
      at("ca.pem"),
      "-CAkey",
      at("ca.key"),
      "-CAcreateserial",
      "-days",
      "1",
    ].concat(["-extfile", at("ext.cnf"), "-out", at("cert.pem")]),
  ];
  writeFileSync(at("ext.cnf"), "subjectAltName=DNS:localhost\nbasicConstraints=CA:FALSE\n");
  for (const step of steps) {
    if (Bun.spawnSync(["openssl", ...step], { stderr: "ignore" }).exitCode !== 0) {
      throw new Error("openssl couldn't make a test certificate");
    }
  }
  tls = {
    cert: await Bun.file(join(dir, "cert.pem")).text(),
    key: await Bun.file(join(dir, "key.pem")).text(),
  };
}

function fakeModel() {
  return Bun.serve({
    port: 0,
    hostname: "127.0.0.1",
    ...(tls ? { tls } : {}),
    async fetch(req) {
      if (req.method === "HEAD") return new Response(null, { status: 404 });
      const path = new URL(req.url).pathname;
      if (path === "/v1/models") return Response.json({ data: [{ id: "fake", owned_by: "bench" }] });
      const body = (await req.json()) as { messages: { content: string }[]; stream?: boolean };
      const text = replyFor(body.messages.at(-1)?.content ?? "");
      const genMs = ((text.length / 4) * 1000) / tps;
      const usage = { prompt_tokens: 3000, completion_tokens: Math.round(text.length / 4) };
      if (!body.stream) {
        await Bun.sleep(ttft + genMs);
        return Response.json({
          choices: [{ message: { role: "assistant", content: text }, finish_reason: "stop" }],
          usage,
        });
      }
      const pieces = text.match(/.{1,16}/gs) ?? [];
      const stream = new ReadableStream({
        async start(controller) {
          const send = (data: unknown) =>
            controller.enqueue(new TextEncoder().encode(`data: ${JSON.stringify(data)}\n\n`));
          await Bun.sleep(ttft);
          for (const piece of pieces) {
            send({ choices: [{ delta: { content: piece }, finish_reason: null }] });
            await Bun.sleep(genMs / pieces.length);
          }
          send({ choices: [{ delta: {}, finish_reason: "stop" }], usage });
          controller.enqueue(new TextEncoder().encode("data: [DONE]\n\n"));
          controller.close();
        },
      });
      return new Response(stream, { headers: { "content-type": "text/event-stream" } });
    },
  });
}

const server = live ? null : fakeModel();
// A CONNECT proxy in front of the fake model: every tunnel it opens is a fresh TCP connect, CONNECT and TLS.
let tunnels = 0;
const proxy = tls
  ? createServer((client) => {
      client.once("data", () => {
        tunnels++;
        const upstream = createConnection(server?.port ?? 0, "127.0.0.1", () => {
          client.write("HTTP/1.1 200 Connection established\r\n\r\n");
          client.pipe(upstream).pipe(client);
        });
        upstream.on("error", () => client.destroy());
        client.on("error", () => upstream.destroy());
      });
    }).listen(0, "127.0.0.1")
  : null;
if (proxy) await new Promise((done) => proxy.once("listening", done));
const proxyPort = (proxy?.address() as { port: number } | null)?.port;
const env: Record<string, string> = {
  ...(process.env as Record<string, string>),
  SOTTO_CONFIG_DIR: dir,
  SOTTO_CLOUD_KEY: "",
  OLLAMA_HOST: "127.0.0.1:9",
};
if (server) {
  env.OPENAI_COMPATIBLE_BASE_URL = `${tls ? "https://localhost" : "http://127.0.0.1"}:${server.port}/v1`;
  env.OPENROUTER_API_KEY = "";
}
if (proxyPort) {
  // Only the daemon under test talks to this local proxy, and only to the local fake model.
  Object.assign(env, { HTTPS_PROXY: `http://127.0.0.1:${proxyPort}`, NO_PROXY: "", no_proxy: "" });
  env.https_proxy = env.HTTPS_PROXY as string;
  env.SSL_CERT_FILE = join(dir, "ca.pem");
} else if (!env.OPENROUTER_API_KEY) {
  env.OPENROUTER_API_KEY = "proxy-injected";
}

const proc = Bun.spawn([bin, "daemon"], { stdin: "pipe", stdout: "pipe", stderr: "inherit", env });
type Message = {
  id?: number;
  method?: string;
  params?: Record<string, unknown>;
  result?: unknown;
  error?: unknown;
};
const waiters = new Map<number, (m: Message) => void>();
const listeners: ((m: Message, at: number) => void)[] = [];
void (async () => {
  let buf = "";
  for await (const chunk of proc.stdout) {
    buf += new TextDecoder().decode(chunk);
    for (let i = buf.indexOf("\n"); i >= 0; i = buf.indexOf("\n")) {
      const message = JSON.parse(buf.slice(0, i)) as Message;
      buf = buf.slice(i + 1);
      const at = performance.now();
      if (message.id != null) waiters.get(message.id)?.(message);
      else for (const l of listeners) l(message, at);
    }
  }
})();
let nextId = 0;
const call = (method: string, params: unknown) =>
  new Promise<Message>((done) => {
    const id = ++nextId;
    waiters.set(id, done);
    proc.stdin.write(`${JSON.stringify({ jsonrpc: "2.0", id, method, params })}\n`);
    proc.stdin.flush();
  });

const set = await call("config.set", {
  patch: { compileModel: live || "openai-compatible/fake", readGitHub: false },
});
if (set.error) throw new Error(JSON.stringify(set.error));

interface Sample {
  example: string;
  gatherMs: number;
  totalMs: number;
  firstPartialMs: number | null;
  partials: number;
  stages: Record<string, number>;
  calls: { connectMs: number; ttfbMs: number; ms: number; status: number }[];
  tunnels: number;
}
const samples: Sample[] = [];
const picks = examples.filter((e) => (only ? only.split(",").includes(e.id) : e.id !== "share-question"));
for (let run = 0; run < runs; run++) {
  const example = picks[run % picks.length] as Example;
  // Key-down: warm and gather in parallel, as AppController.gather does; then the user talks.
  void call("provider.warm", {});
  const g = performance.now();
  const pack = (await call("context.gather", { cwd: ROOT })).result;
  const gatherMs = performance.now() - g;
  await Bun.sleep(Math.max(0, talk - gatherMs));
  const tunnelsBefore = tunnels;
  const requestId = `bench-${run}`;
  let firstPartial: number | null = null;
  let partials = 0;
  const started = performance.now();
  const listener = (m: Message, at: number) => {
    if (m.method === "compile.partial" && m.params?.requestId === requestId) {
      partials++;
      firstPartial ??= at - started;
    }
  };
  listeners.push(listener);
  const reply = await call("compile.run", {
    requestId,
    utterance: example.utterance,
    target: { agent: example.agent },
    context: pack,
  });
  const totalMs = performance.now() - started;
  listeners.splice(listeners.indexOf(listener), 1);
  if (reply.error) throw new Error(`${example.id}: ${JSON.stringify(reply.error)}`);
  const timings = (reply.result as { timings: { stages?: Record<string, unknown> } }).timings;
  const { calls = [], ...stages } = (timings.stages ?? {}) as Record<string, number> & {
    calls?: Sample["calls"];
  };
  samples.push({
    example: example.id,
    gatherMs,
    totalMs,
    firstPartialMs: firstPartial,
    partials,
    stages,
    calls,
    tunnels: tunnels - tunnelsBefore,
  });
}
proc.stdin.end();
await proc.exited;
server?.stop(true);
proxy?.close();

const pct = (values: number[], p: number) => {
  const sorted = [...values].sort((a, b) => a - b);
  return sorted.length
    ? (sorted[Math.min(sorted.length - 1, Math.floor((p / 100) * sorted.length))] ?? 0)
    : 0;
};
const row = (name: string, values: (number | null | undefined)[]) => {
  const v = values.filter((x): x is number => typeof x === "number");
  if (!v.length) return;
  console.log(
    `${name.padEnd(22)} p50 ${pct(v, 50).toFixed(0).padStart(6)}  p95 ${pct(v, 95).toFixed(0).padStart(6)}  (n=${v.length})`,
  );
};
console.log(
  `${live || `fake model${tls ? " over TLS via a CONNECT proxy" : ""}, ttft ${ttft} ms, ${tps} tok/s`}; ${runs} runs; ${bin.replace(`${ROOT}/`, "")}`,
);
row(
  "context.gather",
  samples.map((s) => s.gatherMs),
);
row(
  "compile.run total",
  samples.map((s) => s.totalMs),
);
row(
  "first compile.partial",
  samples.map((s) => s.firstPartialMs),
);
for (const key of ["prepareMs", "lexiconMs", "intentMs", "renderMs", "fidelityMs"]) {
  row(
    `  ${key}`,
    samples.map((s) => s.stages[key]),
  );
}
row(
  "  model calls",
  samples.map((s) => s.calls.length),
);
row(
  "  call 1 connectMs",
  samples.map((s) => s.calls[0]?.connectMs),
);
row(
  "  call 1 ttfbMs",
  samples.map((s) => s.calls[0]?.ttfbMs),
);
row(
  "  call 1 ms",
  samples.map((s) => s.calls[0]?.ms),
);
if (tls)
  row(
    "  tunnels opened",
    samples.map((s) => s.tunnels),
  );
if (jsonOut) writeFileSync(jsonOut, JSON.stringify(samples, null, 2));
