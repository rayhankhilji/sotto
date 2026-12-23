import { describe, expect, test } from "bun:test";
import type { CompileRequest } from "@sotto/contracts";
import { inferMode } from "../src/mode.ts";
import { pack, repo, session } from "./helpers.ts";

function req(utterance: string, overrides: Partial<CompileRequest> = {}): CompileRequest {
  return {
    utterance,
    target: { agent: "claude-code" },
    context: pack({ repo: repo(["three.js"]) }),
    ...overrides,
  };
}

describe("inferMode", () => {
  test("a request with no session is a compile", () => {
    expect(inferMode(req("build a forest at sunset"))).toBe("compile");
  });

  test("reacting to the agent's last turn is a follow-up", () => {
    const context = pack({
      repo: repo(["three.js"]),
      session: session(["user", "add fog"], ["assistant", "Added exponential fog to the forest scene."]),
    });
    expect(inferMode(req("no, it's still way too dark", { context }))).toBe("followup");
    expect(inferMode(req("the fog in the forest scene hides the campfire", { context }))).toBe("followup");
  });

  test("a fresh request mid-session stays a compile", () => {
    const context = pack({ session: session(["assistant", "Added fog."]) });
    expect(inferMode(req("new project: a synth with four oscillators", { context }))).toBe("compile");
    expect(inferMode(req("build a synth with four oscillators", { context }))).toBe("compile");
  });

  test("when the user spoke last there is nothing to react to", () => {
    const context = pack({ session: session(["assistant", "Done."], ["user", "thanks"]) });
    expect(inferMode(req("still too dark", { context }))).toBe("compile");
  });

  test("outside any agent context it is clean dictation", () => {
    const r = req("tell sam I'm running late", {
      target: { agent: "other" },
      context: pack({ app: { name: "Messages" } }),
    });
    expect(inferMode(r)).toBe("verbatim");
  });
});
