import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import type { CompileMode, CompileRequest } from "@sotto/contracts";
import { parseIntent, type RawIntent } from "../src/intent.ts";

/** One eval case: a realistic request, what a good model would answer (for the fake), and what must hold. */
export interface Fixture {
  id: string;
  field: string;
  kind: "fresh" | "followup" | "ambiguous" | "verbatim" | "minimal";
  note?: string;
  request: CompileRequest;
  /** The deterministic suite's model reply: an intent, or the cleaned text in verbatim mode. */
  fake: RawIntent | string;
  expect: {
    mode: CompileMode;
    kind: "prompt" | "question";
    /** Lexicon ids retrieval must offer. */
    candidates: string[];
    /** The user's words that must survive into the prompt. */
    keepVerbatim?: string[];
    scope?: "minimal" | "normal" | "ambitious";
    /** Lexicon ids the model must choose (the term that names the central decision). */
    terms?: string[];
    /** Real repo paths the prompt must name. */
    paths?: string[];
    /** Snippets the rendered prompt must contain given the fake reply (deterministic suite only). */
    contains?: string[];
  };
  /** Ambiguous cases: the user's answer and the fake reply after it. */
  answer?: { answer: string; fake: RawIntent };
}

const dir = join(import.meta.dir, "fixtures");

function fail(file: string, why: string): never {
  throw new Error(`Fixture ${file}: ${why}`);
}

/** Load every fixture, checking the shape at the boundary so a bad edit fails loudly. */
export function loadFixtures(): Fixture[] {
  return readdirSync(dir)
    .filter((f) => f.endsWith(".json"))
    .sort()
    .map((file) => {
      const raw = JSON.parse(readFileSync(join(dir, file), "utf8")) as Fixture;
      if (`${raw.id}.json` !== file) fail(file, "id must match the file name");
      if (!raw.request?.utterance || !raw.request.target?.agent || !raw.request.context?.gatheredAt) {
        fail(file, "request needs utterance, target.agent and context.gatheredAt");
      }
      if (typeof raw.fake !== "string" && !parseIntent(JSON.stringify(raw.fake)).ok)
        fail(file, "fake is not a valid intent");
      if (!raw.expect || !Array.isArray(raw.expect.candidates)) fail(file, "expect.candidates is required");
      return raw;
    });
}
