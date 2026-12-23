import { createInterface } from "node:readline/promises";
import type {
  AgentKind,
  CompiledPrompt,
  CompileRequest,
  CompileResult,
  ContextPack,
  Target,
} from "@sotto/contracts";
import { questionId } from "@sotto/core";
import { isAgentKind } from "./config.ts";
import type { Runtime, Stage } from "./runtime.ts";
import { type Style, statusLine, styleFor } from "./style.ts";

export interface CompileFlags {
  utterance: string;
  target?: string | undefined;
  model?: string | undefined;
  learn?: boolean | undefined;
  json?: boolean | undefined;
  answer?: string | undefined;
  cwd: string;
}

const STAGE_TEXT: Record<Stage, string> = {
  lexicon: "Finding the right words",
  intent: "Working out what you mean",
  question: "Checking for ambiguity",
  render: "Writing the prompt",
  fidelity: "Checking nothing got lost",
};

/** `sotto "ramble"`: gather, compile, print. Returns the process exit code. */
export async function runCompile(runtime: Runtime, flags: CompileFlags): Promise<number> {
  const out = process.stdout;
  const err = process.stderr;
  const status = statusLine(err);
  const controller = new AbortController();
  const onInterrupt = () => controller.abort();
  process.once("SIGINT", onInterrupt);

  try {
    status.set("Reading the repo");
    // Open the model connection while the repo is read; warm never throws, and the compile reuses it.
    void runtime.warm();
    const context = await runtime.gatherContext({ cwd: flags.cwd });
    const request: CompileRequest = {
      utterance: flags.utterance,
      target: chooseTarget(flags.target, context, runtime.getConfig().defaultTarget),
      context,
    };
    if (flags.learn) request.learn = true;
    if (flags.answer) request.answers = { [questionId(flags.utterance)]: flags.answer };

    let { result, model } = await compileOnce(runtime, request, flags.model, controller.signal, status);

    // One clarifying question at most; answer it here when a person is at the keyboard.
    if (result.kind === "question" && !flags.json && process.stdin.isTTY && err.isTTY) {
      const answer = await ask(result, styleFor(err));
      if (!answer) return 130;
      request.answers = { [result.id]: answer };
      ({ result, model } = await compileOnce(runtime, request, flags.model, controller.signal, status));
    }

    if (flags.json) {
      out.write(`${JSON.stringify({ ...result, model }, null, 2)}\n`);
      return result.kind === "prompt" ? 0 : 3;
    }
    if (result.kind === "question") {
      err.write(
        `${questionText(result, styleFor(err))}\nAnswer with: sotto ${JSON.stringify(flags.utterance)} --answer "<choice>"\n`,
      );
      return 3;
    }
    printPrompt(result, model, context);
    return 0;
  } finally {
    status.clear();
    process.off("SIGINT", onInterrupt);
  }
}

async function compileOnce(
  runtime: Runtime,
  request: CompileRequest,
  model: string | undefined,
  signal: AbortSignal,
  status: ReturnType<typeof statusLine>,
): Promise<{ result: CompileResult; model: string }> {
  try {
    return await runtime.compile(request, {
      model,
      signal,
      onStage: (stage) => status.set(STAGE_TEXT[stage]),
    });
  } finally {
    status.clear();
  }
}

/**
 * --target wins; then the agent whose shell we're running in (each sets a marker env var: Claude Code
 * CLAUDECODE=1, Gemini CLI GEMINI_CLI=1, Codex CODEX_THREAD_ID); then the agent whose session we read;
 * then the configured default.
 */
export function chooseTarget(
  flag: string | undefined,
  context: ContextPack,
  fallback: Target,
  env: Record<string, string | undefined> = process.env,
): Target {
  if (flag) return { agent: flag as AgentKind };
  if (env.CLAUDECODE === "1") return { agent: "claude-code" };
  if (env.GEMINI_CLI === "1") return { agent: "gemini-cli" };
  if (env.CODEX_THREAD_ID) return { agent: "codex" };
  if (context.session) return { agent: context.session.agent };
  return fallback;
}

export function validTarget(value: string | undefined): boolean {
  return value === undefined || isAgentKind(value);
}

function printPrompt(result: CompiledPrompt, model: string, context: ContextPack): void {
  const out = process.stdout;
  const err = process.stderr;
  const s = styleFor(out);
  // The prompt goes to stdout alone, so `sotto "…" | pbcopy` copies exactly the prompt.
  out.write(`${out.isTTY ? highlightTerms(result.prompt, result, s) : result.prompt}\n`);
  if (!err.isTTY) return;
  const e = styleFor(err);
  const lines: string[] = [""];
  for (const term of result.terms) {
    lines.push(`  ${e.bold(term.term)}  ${e.dim(`settles ${term.settles}`)}`);
    if (term.gloss) lines.push(`  ${" ".repeat(term.term.length)}  ${e.dim(term.gloss)}`);
  }
  const fidelity = result.fidelity;
  const kept = fidelity.specificsPreserved ? "your words kept" : "some of your words were rephrased";
  const facts = [
    result.profile,
    model,
    `${(result.timings.totalMs / 1000).toFixed(1)} s`,
    kept,
    context.repo ? context.repo.name : undefined,
  ].filter(Boolean);
  lines.push(e.dim(`  ${facts.join(" · ")}`));
  if (fidelity.untracedClaims.length > 0) {
    lines.push(e.dim(`  not from what you said: ${fidelity.untracedClaims.join("; ")}`));
  }
  err.write(`${lines.join("\n")}\n`);
}

function highlightTerms(prompt: string, result: CompiledPrompt, s: Style): string {
  let text = prompt;
  for (const term of result.terms) {
    const escaped = term.term.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
    text = text.replace(new RegExp(`\\b${escaped}\\b`, "gi"), (m) => s.bold(m));
  }
  return text;
}

function questionText(q: Extract<CompileResult, { kind: "question" }>, s: Style): string {
  const options = q.options.map((o, i) => `  ${s.bold(String(i + 1))}  ${o}`).join("\n");
  return `${s.bold(q.question)}\n${options}\n${s.dim(`  ${q.why}`)}`;
}

/** Number picks an option; anything else is taken as a free answer. Empty input cancels. */
async function ask(q: Extract<CompileResult, { kind: "question" }>, s: Style): Promise<string | undefined> {
  process.stderr.write(`${questionText(q, s)}\n`);
  const rl = createInterface({ input: process.stdin, output: process.stderr });
  try {
    const raw = (await rl.question(s.dim("  Pick a number or type your answer: "))).trim();
    if (!raw) return undefined;
    const index = Number(raw);
    return Number.isInteger(index) && q.options[index - 1] !== undefined ? q.options[index - 1] : raw;
  } finally {
    rl.close();
  }
}
