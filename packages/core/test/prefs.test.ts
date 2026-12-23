import { describe, expect, test } from "bun:test";
import type { AgentKind, CompileResult } from "@sotto/contracts";
import { loadFixtures } from "../evals/fixtures.ts";
import { builtinLexicons } from "../src/builtin.ts";
import { compile, retarget } from "../src/compile.ts";
import { FakeLLM, intentReply } from "./fake-llm.ts";

const lexicons = builtinLexicons();
const fixtures = loadFixtures();
const AGENTS: AgentKind[] = ["claude-code", "codex", "cursor", "gemini-cli", "other"];

/** Every fixture's prompt (or question) for every agent, with the given options: the text the user would see. */
async function outputs(extra: object = {}): Promise<Record<string, string>> {
  const out: Record<string, string> = {};
  for (const fx of fixtures) {
    const result: CompileResult = await compile(fx.request, {
      llm: new FakeLLM([fx.fake]),
      lexicons,
      ...extra,
    });
    if (result.kind === "question") {
      out[fx.id] = JSON.stringify({ q: result.question, o: result.options });
      continue;
    }
    for (const agent of AGENTS) {
      const other = retarget(result, { ...fx.request, target: { agent } }, { lexicons, ...extra });
      out[`${fx.id} → ${agent}`] = `${other.prompt}\n${JSON.stringify(other.fidelity)}`;
    }
  }
  return out;
}

describe("defaults reproduce the shipped output", () => {
  test("no prefs", async () => {
    expect(await outputs()).toMatchSnapshot();
  });

  test("every preference set to its default, and an empty user lexicon, change nothing", async () => {
    const prefs = { askQuestion: true, doneWhen: true, keepVerbatim: true };
    expect(await outputs({ prefs, userTerms: [] })).toEqual(await outputs());
  });
});

function fixture(id: string) {
  const fx = fixtures.find((f) => f.id === id);
  if (!fx) throw new Error(`no fixture ${id}`);
  return fx;
}

const lastMessage = (llm: FakeLLM) => llm.requests[0]?.messages.at(-1)?.content ?? "";

describe("agent preferences", () => {
  test("askQuestion: false compiles instead of asking, and tells the model not to ask", async () => {
    const fx = fixture("web-dashboard-ambiguous");
    expect((await compile(fx.request, { llm: new FakeLLM([fx.fake]), lexicons })).kind).toBe("question");
    const llm = new FakeLLM([fx.fake]);
    const result = await compile(fx.request, { llm, lexicons, prefs: { askQuestion: false } });
    expect(result.kind).toBe("prompt");
    expect(lastMessage(llm)).toContain("Never ask");
  });

  test("doneWhen: false leaves out the check, and its report-back clause, for every layout", async () => {
    const fx = fixture("graphics-pool-fresh");
    const prefs = { doneWhen: false };
    const result = await compile(fx.request, { llm: new FakeLLM([fx.fake]), lexicons, prefs });
    if (result.kind !== "prompt") throw new Error("expected a prompt");
    expect(result.intent.doneWhen.length).toBeGreaterThan(0); // kept for retargets
    for (const agent of AGENTS) {
      const other = retarget(result, { ...fx.request, target: { agent } }, { lexicons, prefs });
      expect(other.prompt).not.toMatch(/done when|done_when|checks you ran/i);
      expect(other.fidelity.untracedClaims).toEqual([]);
    }
    // Retarget follows the target agent's preferences: one that wants the check gets it back.
    const codex = retarget(result, { ...fx.request, target: { agent: "codex" } }, { lexicons });
    expect(codex.prompt).toContain("## Done when");
  });

  test("keepVerbatim: false drops quoted phrasing but keeps names, numbers and files", async () => {
    const fx = fixture("graphics-pool-fresh");
    const llm = new FakeLLM([fx.fake]);
    const result = await compile(fx.request, { llm, lexicons, prefs: { keepVerbatim: false } });
    if (result.kind !== "prompt") throw new Error("expected a prompt");
    expect(lastMessage(llm)).toContain("words of your own");
    expect(result.prompt).not.toMatch(/in my words|in_my_words/i);
    expect(result.fidelity.specificsPreserved).toBe(true);

    const reply = intentReply({
      outcome: "Speed up the list.",
      specifics: ["it takes 300ms", "kind of sluggish"],
    });
    const req = {
      utterance: "the list is kind of sluggish, it takes 300ms",
      target: { agent: "codex" as const },
      context: fx.request.context,
    };
    const fast = await compile(req, { llm: new FakeLLM([reply]), lexicons, prefs: { keepVerbatim: false } });
    if (fast.kind !== "prompt") throw new Error("expected a prompt");
    expect(fast.prompt).toContain("300ms");
    expect(fast.prompt).not.toContain("sluggish");
  });

  test("model tunes the render as if the target named it", async () => {
    const fx = fixture("graphics-pool-fresh");
    const fable = { ...fx.request, target: { agent: "claude-code" as const, model: "claude-fable-5-2" } };
    const expected = await compile(fable, { llm: new FakeLLM([fx.fake]), lexicons });
    const viaPrefs = await compile(fx.request, {
      llm: new FakeLLM([fx.fake]),
      lexicons,
      prefs: { model: "claude-fable-5-2" },
    });
    if (expected.kind !== "prompt" || viaPrefs.kind !== "prompt") throw new Error("expected prompts");
    expect(viaPrefs.prompt).toBe(expected.prompt);
    const plain = await compile(fx.request, { llm: new FakeLLM([fx.fake]), lexicons });
    expect(plain.kind === "prompt" && plain.prompt).not.toBe(viaPrefs.prompt);
  });
});

describe("the user's own terms", () => {
  const userTerms = [
    { term: "moss-runner", definition: "the platformer this repo builds" },
    { term: "SottoKit" },
  ];
  const context = { gatheredAt: "2026-12-16T10:00:00Z" };

  test("heard terms reach the model with their spelling, and come back written the user's way", async () => {
    const reply = intentReply({
      outcome: "Make the jump in moss runner feel snappy.",
      specifics: ["the jump in moss runner feels floaty"],
      doneWhen: ["Jumping in moss runner feels snappy."],
    });
    const llm = new FakeLLM([reply]);
    const req = {
      utterance: "the jump in moss runner feels floaty, make it snappy",
      target: { agent: "cursor" as const },
      context,
    };
    const result = await compile(req, { llm, lexicons, userTerms });
    if (result.kind !== "prompt") throw new Error("expected a prompt");
    expect(lastMessage(llm)).toContain("- moss-runner: the platformer this repo builds");
    expect(lastMessage(llm)).not.toContain("SottoKit"); // not said, not sent
    expect(result.prompt).toContain("moss-runner");
    expect(result.prompt).not.toMatch(/moss runner/i);
    expect(result.fidelity).toEqual({ specificsPreserved: true, untracedClaims: [], ungroundedTerms: [] });
    const other = retarget(result, { ...req, target: { agent: "claude-code" } }, { lexicons, userTerms });
    expect(other.prompt).not.toMatch(/moss runner/i);
  });

  test("verbatim mode keeps the user's spelling too", async () => {
    const req = {
      utterance: "tell sam the sotto kit build is green",
      target: { agent: "other" as const },
      context,
      mode: "verbatim" as const,
    };
    const result = await compile(req, {
      llm: new FakeLLM(["Tell Sam the Sotto Kit build is green."]),
      lexicons,
      userTerms,
    });
    if (result.kind !== "prompt") throw new Error("expected a prompt");
    expect(result.prompt).toBe("Tell Sam the SottoKit build is green.");
  });
});
