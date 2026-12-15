/**
 * Smoke test with real models: talks to `sotto daemon` in your real environment (your config, your keys,
 * your local models) from a real repo, and prints what a person would see. Run via scripts/smoke.sh.
 */
import type { CompileResult } from "@sotto/contracts";
import { DaemonClient } from "./lib/rpc.ts";
import { sottoCommand } from "./lib/sotto.ts";

const [cwd = process.cwd(), ...words] = process.argv.slice(2);
const utterance =
  words.join(" ") ||
  "so when I hold the key and talk it should show the compiled prompt in a little card and not jump around while it streams";

const command = sottoCommand();
if (!command) {
  console.error("smoke: apps/cli isn't on this branch yet, and SOTTO_BIN isn't set.");
  process.exit(2);
}

const env = Object.fromEntries(
  Object.entries(process.env).filter((e): e is [string, string] => e[1] !== undefined),
);
const daemon = new DaemonClient([...command, "daemon"], { cwd, env });
const time = async <T>(label: string, run: () => Promise<T>): Promise<T> => {
  const started = performance.now();
  const value = await run();
  console.log(`${label.padEnd(16)} ${Math.round(performance.now() - started)} ms`);
  return value;
};

try {
  const hello = await time("hello", () =>
    daemon.request("sotto.hello", { client: "smoke", version: "0.0.0" }),
  );
  console.log(`sotto ${hello.version}, protocol ${hello.protocol}`);
  const providers = await time("providers.list", () => daemon.request("providers.list", {}));
  console.log(
    `available: ${
      providers
        .filter((p) => p.available)
        .map((p) => p.label)
        .join(", ") || "none"
    }`,
  );
  const context = await time("context.gather", () => daemon.request("context.gather", { cwd }));
  console.log(`repo: ${context.repo?.name ?? "none"} [${context.repo?.stack.join(", ") ?? ""}]`);
  const result: CompileResult = await time("compile.run", () =>
    daemon.request(
      "compile.run",
      { requestId: "smoke", utterance, target: { agent: "claude-code" }, context },
      60_000,
    ),
  );
  if (result.kind === "question") {
    console.log(`\nquestion: ${result.question}\n  ${result.options.join("\n  ")}`);
  } else {
    console.log(`\n${result.profile}\n${"-".repeat(60)}\n${result.prompt}\n${"-".repeat(60)}`);
    console.log(`terms: ${result.terms.map((t) => t.term).join(", ") || "none"}`);
    console.log(`fidelity: ${JSON.stringify(result.fidelity)}`);
    const codex = await time("compile.retarget", () =>
      daemon.request("compile.retarget", { requestId: "smoke", target: { agent: "codex" } }),
    );
    if (codex.kind === "prompt") console.log(`\n${codex.profile}\n${codex.prompt}`);
  }
} catch (error) {
  console.error(`smoke failed: ${error instanceof Error ? error.message : String(error)}`);
  if (daemon.stderr) console.error(`daemon stderr:\n${daemon.stderr}`);
  process.exitCode = 1;
} finally {
  await daemon.close();
}
