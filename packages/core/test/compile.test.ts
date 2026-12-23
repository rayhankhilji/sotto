import { describe, expect, test } from "bun:test";
import type { CompiledPrompt, CompileRequest } from "@sotto/contracts";
import { builtinLexicons } from "../src/builtin.ts";
import { type CoreTermUse, compile, questionId, restatesStack, retarget } from "../src/compile.ts";
import { CompileError } from "../src/errors.ts";
import { checkFidelity } from "../src/fidelity.ts";
import { extractIntent } from "../src/intent.ts";
import { indexEntries } from "../src/lexicon.ts";
import { resolveProfile } from "../src/profiles.ts";
import { render, SUGGESTIONS_LABEL } from "../src/render.ts";
import { retrieve } from "../src/retrieve.ts";
import { FakeLLM, intentReply } from "./fake-llm.ts";
import { pack, repo, session } from "./helpers.ts";

const lexicons = builtinLexicons();

const pool =
  "um so I want like a first person walk through an abandoned swimming pool, broken tiles, a little water left in the deep end, " +
  "and low sunlight coming through the broken windows, I want to see it hit the wet tiles and light up a wall the sun never touches";

function poolRequest(overrides: Partial<CompileRequest> = {}): CompileRequest {
  return {
    utterance: pool,
    target: { agent: "claude-code", model: "claude-opus-5-5" },
    context: pack({ repo: repo(["three.js", "vite", "typescript"]) }),
    ...overrides,
  };
}

const poolReply = intentReply({
  outcome: "Build a first-person walk through an abandoned swimming pool, running in the browser.",
  specifics: [
    "broken tiles, a little water left in the deep end",
    "low sunlight coming through the broken windows",
    "I want to see it hit the wet tiles and light up a wall the sun never touches",
  ],
  constraints: ["Build it in the existing three.js app."],
  avoid: ["a horror game"],
  doneWhen: ["From the deep end, the wall opposite the windows is lit only by bounced sunlight."],
  suggestions: ["Footstep echoes that change between the tiles and the water."],
  terms: [
    {
      id: "graphics/global-illumination",
      replaces: "light up a wall the sun never touches",
      use: "Sunlight bouncing onto a wall the sun never touches is global illumination: work out what can be baked ahead of time and what has to react as I move.",
    },
  ],
});

describe("compile", () => {
  test("compiles a ramble into a faithful, structured prompt with one model call", async () => {
    const llm = new FakeLLM([poolReply]);
    const res = await compile(poolRequest(), { llm, lexicons });
    expect(llm.requests).toHaveLength(1);
    if (res.kind !== "prompt") throw new Error("expected a prompt");
    expect(res.profile).toBe("claude-code/xml@1");
    expect(res.prompt).toContain("<goal>\nBuild a first-person walk through an abandoned swimming pool");
    expect(res.prompt).toContain("light up a wall the sun never touches");
    expect(res.prompt).toContain(
      "- Sunlight bouncing onto a wall the sun never touches is global illumination",
    );
    // The stack restatement is dropped: the agent can see the repo.
    expect(res.prompt).not.toContain("existing three.js app");
    expect(res.terms as CoreTermUse[]).toEqual([
      {
        term: "global illumination",
        entryId: "graphics/global-illumination",
        replaces: "light up a wall the sun never touches",
        settles: expect.any(String),
        use: expect.stringContaining("global illumination"),
      },
    ]);
    expect(res.fidelity).toEqual({ specificsPreserved: true, untracedClaims: [], ungroundedTerms: [] });
    expect(res.timings.llmMs).toBe(5);
  });

  test("terms the model wasn't offered are dropped, and replaces must be the user's words", async () => {
    const llm = new FakeLLM([
      intentReply({
        outcome: "Build the pool walk.",
        terms: [
          { id: "graphics/raymarching-sdf", replaces: "" },
          { id: "graphics/global-illumination", replaces: "fancy bounce lighting" },
          { id: "made/up", replaces: "" },
        ],
      }),
    ]);
    const res = await compile(poolRequest(), { llm, lexicons });
    if (res.kind !== "prompt") throw new Error("expected a prompt");
    expect(res.terms.map((t) => t.entryId)).toEqual(["graphics/global-illumination"]);
    expect(res.terms[0]?.replaces).toBeUndefined();
  });

  test("learn mode attaches glosses", async () => {
    const res = await compile(poolRequest({ learn: true }), { llm: new FakeLLM([poolReply]), lexicons });
    if (res.kind !== "prompt") throw new Error("expected a prompt");
    expect(res.terms[0]?.gloss).toContain("reflected off other surfaces");
  });

  test("asks one question when readings diverge, then uses the answer without asking again", async () => {
    const ask = intentReply({
      outcome: "Build a synth.",
      question: "Should it be a playable instrument or a sequencer?",
      options: ["A keyboard you play live", "A step sequencer that loops a pattern"],
      why: "One is about live input, the other about patterns.",
    });
    const req: CompileRequest = {
      utterance: "make me a synth thing",
      target: { agent: "codex" },
      context: pack({ repo: repo(["vite"]) }),
    };
    const llm = new FakeLLM([ask, { ...ask, outcome: "Build a step sequencer synth." }]);
    const q = await compile(req, { llm, lexicons });
    expect(q.kind).toBe("question");
    if (q.kind !== "question") return;
    expect(q.id).toBe(questionId(req.utterance));
    expect(q.options).toHaveLength(2);

    const answered = await compile(
      { ...req, answers: { [q.id]: "A step sequencer that loops a pattern" } },
      { llm, lexicons },
    );
    expect(answered.kind).toBe("prompt");
    expect(llm.requests[1]?.messages.at(-1)?.content).toContain(
      'The speaker answered: "A step sequencer that loops a pattern"',
    );
  });

  test("a question with one real option is not a question", async () => {
    const llm = new FakeLLM([intentReply({ question: "Which?", options: ["Same thing", "same thing!"] })]);
    expect((await compile(poolRequest(), { llm, lexicons })).kind).toBe("prompt");
  });

  test("follow-ups are inferred from the session and render symptom → change → keep → show me", async () => {
    const context = pack({
      repo: repo(["three.js"]),
      session: session(
        ["user", "add a flashlight"],
        ["assistant", "Added a spotlight flashlight bound to F with dust particles."],
      ),
    });
    const llm = new FakeLLM([
      intentReply({
        outcome: "Make the dust visible in the flashlight beam.",
        symptom: "I can't see the dust in the beam",
        keep: ["the flashlight on F"],
        doneWhen: ["Show me the beam against the dark wall, with dust on and off."],
        scope: "minimal",
      }),
    ]);
    const res = await compile(
      {
        utterance: "no I still can't see the dust in the beam",
        target: { agent: "claude-code", model: "claude-sonnet-5-5" },
        context,
      },
      { llm, lexicons },
    );
    if (res.kind !== "prompt") throw new Error("expected a prompt");
    expect(llm.requests[0]?.messages.at(-1)?.content).toContain("<mode>followup</mode>");
    expect(res.prompt.startsWith("I can't see the dust in the beam. Make the dust visible")).toBe(true);
    expect(res.prompt).toContain("Keep the flashlight on F.");
    expect(res.prompt).toContain("stop and report");
    expect((res.intent as { symptom?: string }).symptom).toBe("I can't see the dust in the beam");
  });

  test("verbatim mode cleans dictation and falls back when the model rewrites", async () => {
    const req: CompileRequest = {
      utterance: "um tell sam the the deck is ready",
      target: { agent: "other" },
      context: pack({ app: { name: "Messages" } }),
    };
    const good = await compile(req, { llm: new FakeLLM(["Tell Sam the deck is ready."]), lexicons });
    expect(good.kind === "prompt" && good.prompt).toBe("Tell Sam the deck is ready.");
    expect(good.kind === "prompt" && good.profile).toBe("other/verbatim@1");

    const chatty = await compile(req, {
      llm: new FakeLLM(["Sure! Here's a message you could send to Sam about the deck."]),
      lexicons,
    });
    if (chatty.kind !== "prompt") throw new Error("expected a prompt");
    expect(chatty.prompt).toBe("Tell sam the deck is ready.");
    expect(chatty.fidelity.untracedClaims).toHaveLength(1);
  });

  test("empty speech is a clear error, before any model call", async () => {
    const llm = new FakeLLM([]);
    const err = await compile(poolRequest({ utterance: "  um  uh " }), { llm, lexicons }).catch(
      (e: unknown) => e,
    );
    expect(err).toBeInstanceOf(CompileError);
    expect((err as CompileError).code).toBe("empty_utterance");
    expect(llm.requests).toHaveLength(0);
  });

  test("progress stages arrive in order", async () => {
    const stages: string[] = [];
    await compile(poolRequest(), { llm: new FakeLLM([poolReply]), lexicons, onStage: (s) => stages.push(s) });
    expect(stages).toEqual(["lexicon", "intent", "render", "fidelity"]);
  });
});

describe("retarget", () => {
  test("re-renders the same intent for another target with zero model calls", async () => {
    const llm = new FakeLLM([poolReply]);
    const req = poolRequest();
    const first = (await compile(req, { llm, lexicons })) as CompiledPrompt;
    const codex = retarget(first, { ...req, target: { agent: "codex" } }, { lexicons });
    expect(llm.requests).toHaveLength(1);
    expect(codex.profile).toBe("codex/md@1");
    expect(codex.prompt).toContain("## Goal");
    expect(codex.intent).toBe(first.intent);
    expect(codex.fidelity).toEqual(first.fidelity);
    const gemini = retarget(first, { ...req, target: { agent: "gemini-cli" }, learn: true }, { lexicons });
    expect(gemini.prompt.startsWith("## Constraints")).toBe(true);
    expect(gemini.terms[0]?.gloss).toBeDefined();
  });
});

describe("performance", () => {
  test("retrieve + render + fidelity stay under 20 ms on realistic input", async () => {
    const req = poolRequest();
    const { intent: raw } = await extractIntent(new FakeLLM([poolReply]), {
      utterance: pool,
      mode: "compile",
      context: req.context,
      candidates: [],
    });
    const entries = indexEntries(lexicons);
    retrieve(pool, req.context, lexicons); // warm the index, as the daemon does once
    const runs = 20;
    const t0 = performance.now();
    for (let i = 0; i < runs; i++) {
      retrieve(pool, req.context, lexicons);
      const intent = { ...raw, keep: [] };
      const prompt = render(
        {
          mode: "compile",
          intent,
          symptom: "",
          terms: ["Global illumination: x."],
          references: [],
          files: [],
        },
        resolveProfile(req.target),
      );
      checkFidelity({
        utterance: pool,
        context: req.context,
        intent,
        terms: [],
        prompt,
        entries,
        suggestionsLabel: SUGGESTIONS_LABEL,
      });
    }
    const perRun = (performance.now() - t0) / runs;
    expect(perRun).toBeLessThan(20);
  });
});

describe("restatesStack", () => {
  const stack = ["next.js", "react", "stripe", "postgres", "three.js", "expo", "react-native", "typescript"];
  test("drops lines that only repeat the repo's stack", () => {
    expect(
      restatesStack("Use Next.js, Stripe, and Postgres as currently configured.", stack, "it charges twice"),
    ).toBe(true);
    expect(restatesStack("Use Three.js for the 3D rendering.", stack, "an ocean at dusk")).toBe(true);
    expect(
      restatesStack("Stack: Expo, React Native, TypeScript", stack, "the keyboard covers the field"),
    ).toBe(true);
  });
  test("keeps real limits, and anything the speaker named", () => {
    expect(restatesStack("Must support polyphonic input via keyboard.", stack, "a synth")).toBe(false);
    expect(restatesStack("No new tables in Postgres.", stack, "store the votes")).toBe(false);
    expect(restatesStack("Use Stripe.", stack, "take payments with stripe")).toBe(false);
  });
});

describe("tidying the model's brief", () => {
  const laggy =
    "ok so the lighting looks kinda flat and fake, I want the sun coming through the windows and bouncing around the room, like realistic, but it can't get laggy on my laptop, it's an M1 air";
  const req: CompileRequest = {
    utterance: laggy,
    target: { agent: "codex" },
    context: pack({ repo: repo(["three.js", "vite"]) }),
  };

  test("vague adjectives, limits said twice and phrases already in the outcome are said once", async () => {
    const reply = intentReply({
      outcome: "Make the sun come through the windows and bounce around the room.",
      specifics: [
        "Realistic",
        "It's an M1 air",
        "it can't get laggy on my laptop",
        "the sun coming through the windows",
      ],
      constraints: ["Keep it running smoothly on my M1 Air laptop.", "It must run smoothly on the M1 Air."],
    });
    const res = await compile(req, { llm: new FakeLLM([reply]), lexicons });
    if (res.kind !== "prompt") throw new Error("expected a prompt");
    expect(res.intent.specifics).toEqual([]);
    expect(res.intent.constraints).toEqual(["Keep it running smoothly on my M1 Air laptop."]);
    expect(res.prompt.match(/M1 Air/gi)).toHaveLength(1);
    expect(res.prompt).not.toMatch(/^- ?Realistic/m);
  });

  test("a term sentence that doesn't name the term falls back to the term and what it settles", async () => {
    const reply = intentReply({
      outcome: "Make the sun come through the windows and bounce around the room.",
      terms: [{ id: "graphics/global-illumination", replaces: "", use: "Make it look amazing." }],
    });
    const res = await compile(req, { llm: new FakeLLM([reply]), lexicons });
    if (res.kind !== "prompt") throw new Error("expected a prompt");
    expect(res.prompt).toContain("Global illumination: indirect light is actually modelled");
    expect(res.prompt).not.toContain("look amazing");
  });

  test("folders the user named are pointed at by their real path", async () => {
    const reply = intentReply({ outcome: "Report which lexicon entries the evals never use." });
    const context = pack({
      repo: {
        ...repo(["typescript"]),
        tree: ["lexicons/ (9 files)", "packages/core/evals/ (37 files)", "src/"],
      },
    });
    const res = await compile(
      {
        utterance: "make a report of which lexicon entries the evals never use",
        target: { agent: "cursor" },
        context,
      },
      { llm: new FakeLLM([reply]), lexicons },
    );
    if (res.kind !== "prompt") throw new Error("expected a prompt");
    expect(res.prompt).toContain("Files: @lexicons/ @packages/core/evals/");
  });
});

test("a term sentence that applies the term without naming it is led by the term", async () => {
  const reply = intentReply({
    outcome: "Make the sun come through the windows.",
    terms: [
      {
        id: "graphics/frame-budget",
        replaces: "laggy",
        use: "Hold a steady frame rate on my M1 Air, so decide which lighting features to scale back to fit that budget.",
      },
    ],
  });
  const res = await compile(
    {
      utterance: "the sun coming through the windows but it can't get laggy on my laptop, it's an M1 air",
      target: { agent: "codex" },
      context: pack({ repo: repo(["three.js"]) }),
    },
    { llm: new FakeLLM([reply]), lexicons },
  );
  if (res.kind !== "prompt") throw new Error("expected a prompt");
  expect(res.prompt).toContain("Frame budget: hold a steady frame rate on my M1 Air");
});

test("an echoed ramble is said once: limits the outcome states, a symptom it repeats", async () => {
  const synth =
    "a little synth where you hold keys and play chords, and it shouldn't click when you let go of the keys";
  const reply = intentReply({
    outcome:
      "Build a little synth where you hold keys and play chords, and it shouldn't click when you let go of the keys.",
    constraints: ["It shouldn't click when you let go of the keys."],
  });
  const res = await compile(
    { utterance: synth, target: { agent: "claude-code" }, context: pack({ repo: repo(["vite"]) }) },
    { llm: new FakeLLM([reply]), lexicons },
  );
  if (res.kind !== "prompt") throw new Error("expected a prompt");
  expect(res.prompt.match(/shouldn't click/g)).toHaveLength(1);
});

test("a term sentence that restates the symptom before a colon keeps only the decision", async () => {
  const reply = intentReply({
    outcome: "Fix the tab bar so it sits above the home bar.",
    symptom: "the tab bar is hiding behind the home bar",
    terms: [
      {
        id: "mobile/safe-area",
        replaces: "",
        use: "The tab bar hides behind the home bar: apply safe-area insets to the layout so it respects the home bar.",
      },
    ],
  });
  const ctx = pack({
    repo: repo(["expo", "react-native"]),
    session: session(
      ["user", "add a bottom tab bar"],
      ["assistant", "Added a custom bottom tab bar with Notes, Search and Settings."],
    ),
  });
  const res = await compile(
    {
      utterance: "the tab bar is hiding behind the home bar on my iphone",
      target: { agent: "codex" },
      context: ctx,
    },
    { llm: new FakeLLM([reply]), lexicons },
  );
  if (res.kind !== "prompt") throw new Error("expected a prompt");
  expect(res.prompt).toContain("home bar. Apply safe-area insets to the layout");
});

test("specifics the user never said are not quoted as theirs", async () => {
  const reply = intentReply({
    outcome: "Make the footsteps stop sounding the same.",
    specifics: ["sound variation (randomised playback)", "same sound every single step"],
  });
  const res = await compile(
    {
      utterance: "the footsteps are the same sound every single step",
      target: { agent: "claude-code" },
      context: pack({ repo: repo(["godot"]) }),
    },
    { llm: new FakeLLM([reply]), lexicons },
  );
  if (res.kind !== "prompt") throw new Error("expected a prompt");
  expect(res.intent.specifics).toEqual(["same sound every single step"]);
});
