import { describe, expect, test } from "bun:test";
import type { Intent, Target } from "@sotto/contracts";
import { askBefore } from "../src/clauses.ts";
import { modelFamily, resolveProfile } from "../src/profiles.ts";
import { type Brief, render, SUGGESTIONS_LABEL } from "../src/render.ts";

function intent(overrides: Partial<Intent> = {}): Intent {
  return {
    outcome: "Build a first-person walk through an abandoned swimming pool, in the browser",
    specifics: ["low sunlight comes through the broken windows", "light up a wall the sun never touches"],
    constraints: ["Keep it in the existing three.js app"],
    avoid: ["a sci-fi corridor"],
    doneWhen: ["the view back into the room is as convincing as the opening shot"],
    keep: [],
    suggestions: ["A flashlight for the darker rooms"],
    scope: "normal",
    ...overrides,
  };
}

function brief(overrides: Partial<Brief> = {}, i: Partial<Intent> = {}): Brief {
  return {
    mode: "compile",
    intent: intent(i),
    symptom: "",
    terms: ["The light bouncing off the walls is global illumination: work out what can be baked."],
    references: [],
    files: [],
    ...overrides,
  };
}

const r = (b: Brief, target: Target) => render(b, resolveProfile(target));

describe("render: structure per target", () => {
  test("Claude gets XML-tagged sections, goal first and the check last", () => {
    const out = r(brief(), { agent: "claude-code" });
    expect(out.startsWith("<goal>\nBuild a first-person walk")).toBe(true);
    for (const tag of ["in_my_words", "approach", "constraints", "done_when", "not_decided"]) {
      expect(out).toContain(`<${tag}>`);
    }
    expect(out).toContain("- light up a wall the sun never touches\n");
    expect(out).toContain("- Avoid a sci-fi corridor.");
    expect(out.indexOf("<done_when>")).toBeGreaterThan(out.indexOf("<constraints>"));
    expect(out).toContain("show the checks you ran");
  });

  test("Codex gets Markdown Goal / Context / Constraints / Done when", () => {
    const out = r(brief({ selection: "TypeError: x is undefined" }), { agent: "codex" });
    const order = ["## Goal", "## Context", "## Constraints", "## Done when"].map((h) => out.indexOf(h));
    expect(order.every((i) => i >= 0)).toBe(true);
    expect([...order].sort((a, b) => a - b)).toEqual(order);
    expect(out).toContain("```\nTypeError: x is undefined\n```");
    expect(out).not.toContain("<goal>");
  });

  test("Gemini gets one style, constraints first and the task last", () => {
    const out = r(brief(), { agent: "gemini-cli" });
    expect(out.startsWith("## Constraints")).toBe(true);
    expect(out.indexOf("## Task")).toBeGreaterThan(out.indexOf("## Done when"));
    expect(out).not.toMatch(/<\w+>/);
  });

  test("Cursor @-mentions files the repo confirmed", () => {
    const out = r(brief({ files: ["src/scene.ts"] }), { agent: "cursor" });
    expect(out).toContain("@src/scene.ts");
  });

  test("short briefs are compact prose for every target", () => {
    const b = brief(
      { terms: [] },
      { specifics: [], constraints: [], avoid: [], suggestions: [], doneWhen: ["the jump fires"] },
    );
    for (const agent of ["claude-code", "codex", "gemini-cli", "cursor", "other"] as const) {
      const out = r(b, { agent, model: "unknown-model" });
      expect(out).toBe(
        "Build a first-person walk through an abandoned swimming pool, in the browser.\n\nDone when: The jump fires.",
      );
    }
  });

  test("suggestions are always under their label", () => {
    for (const agent of ["claude-code", "codex", "gemini-cli", "cursor", "other"] as const) {
      const out = r(brief(), { agent });
      expect(out.indexOf("A flashlight for the darker rooms")).toBeGreaterThan(
        out.indexOf(SUGGESTIONS_LABEL),
      );
    }
  });

  test("rendering is deterministic", () => {
    expect(r(brief(), { agent: "codex" })).toBe(r(brief(), { agent: "codex" }));
  });
});

describe("render: follow-ups", () => {
  test("symptom, change, keep, show me", () => {
    const b = brief(
      {
        mode: "followup",
        symptom: "the wall textures repeat, I can see the same worn patch all the way down the hall",
        terms: [],
      },
      {
        outcome: "Give the walls more variation",
        specifics: [],
        constraints: [],
        avoid: [],
        keep: ["the lighting", "the tile layout"],
        doneWhen: ["Show me the hallway from the same spot before and after"],
        suggestions: [],
      },
    );
    const out = r(b, { agent: "claude-code" });
    expect(out).toBe(
      "The wall textures repeat, I can see the same worn patch all the way down the hall. Give the walls more variation.\n\n" +
        "Keep the lighting and the tile layout. Show me the hallway from the same spot before and after.",
    );
  });
});

describe("render: model clauses", () => {
  const minimal = brief({}, { scope: "minimal" });
  const ambitious = brief({}, { scope: "ambitious" });

  test("Sonnet 5.5 gets stop-and-report only when the change is minimal", () => {
    expect(r(minimal, { agent: "claude-code", model: "claude-sonnet-5-5" })).toContain("stop and report");
    expect(r(brief(), { agent: "claude-code", model: "claude-sonnet-5-5" })).not.toContain("stop and report");
  });

  test("Fable 5.2: ownership only when ambitious; never becomes ask-before", () => {
    const b = brief({}, { scope: "ambitious", constraints: ["Never delete the save files"] });
    const out = r(b, { agent: "claude-code", model: "claude-fable-5.2" });
    expect(out).toContain("owner and long-term maintainer");
    expect(out).toContain("Ask before deleting the save files.");
    expect(r(minimal, { agent: "claude-code", model: "claude-fable-5.2" })).not.toContain("owner");
  });

  test("Opus 5.5 gets checklist continuation on ambitious runs", () => {
    expect(r(ambitious, { agent: "claude-code", model: "claude-opus-5-5" })).toContain("checklist");
  });

  test("GPT-6 is told not to over-test or stop to ask", () => {
    const out = r(minimal, { agent: "codex", model: "gpt-6-astra" });
    expect(out).toContain("Do not write tests for reversible, low-impact changes");
    expect(out).toContain("instruction to act");
  });

  test("Gemini on long runs surfaces questions first", () => {
    expect(r(ambitious, { agent: "gemini-cli", model: "gemini-4-carbon" })).toContain("list any questions");
  });

  test("no clause shouts or adds a persona", () => {
    for (const model of [
      "claude-sonnet-5-5",
      "claude-opus-5-5",
      "claude-fable-5.2",
      "gpt-6-astra",
      "gpt-6.3-astra",
      "gemini-4-neon",
    ]) {
      for (const b of [minimal, ambitious, brief()]) {
        const out = r(b, { agent: "codex", model });
        expect(out).not.toMatch(/\b(IMPORTANT|CRITICAL|MUST|NEVER)\b/);
        expect(out).not.toMatch(/you are an? (expert|world-class|senior)/i);
      }
    }
  });
});

describe("profiles", () => {
  test("model ids resolve to families however they are written", () => {
    expect(modelFamily("anthropic/claude-sonnet-5.5", "other")).toBe("claude-sonnet-5.5");
    expect(modelFamily("claude-opus-5-5[1m]", "other")).toBe("claude-opus-5.5");
    expect(modelFamily("openai/gpt-6.3-astra", "other")).toBe("gpt-6.3");
    expect(modelFamily("gpt-6-astra", "other")).toBe("gpt-6");
    expect(modelFamily("gpt-6.2-sol", "other")).toBe("gpt-6.2");
    expect(modelFamily(undefined, "codex")).toBe("gpt-6.2");
    expect(resolveProfile({ agent: "claude-code" }).id).toBe("claude-code/xml@1");
  });

  test("ask-before only rewrites clear prohibitions", () => {
    expect(askBefore("Don't touch the shaders")).toBe("Ask before touching the shaders");
    expect(askBefore("Never use a CDN")).toBe("Never use a CDN");
    expect(askBefore("Keep it small")).toBe("Keep it small");
  });
});
