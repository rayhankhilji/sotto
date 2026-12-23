import { describe, expect, test } from "bun:test";
import { join } from "node:path";
import { builtinLexicons } from "../src/builtin.ts";
import { LexiconError, validateLexicon } from "../src/lexicon.ts";
import { loadLexicons } from "../src/load.ts";

const dir = join(import.meta.dir, "../../../lexicons");

const entry = {
  id: "audio/reverb",
  term: "reverb",
  field: "audio",
  aliases: ["echo in a big room"],
  definition: "Reflections of a sound in a space.",
  settles: "Space is simulated.",
  implies: "Add a convolution reverb.",
  stackHints: [],
  sources: ["https://en.wikipedia.org/wiki/Reverberation"],
};

describe("validateLexicon", () => {
  test("accepts a well-formed lexicon", () => {
    const lex = validateLexicon({ field: "audio", title: "Audio", version: 1, entries: [entry] });
    expect(lex.entries[0]?.id).toBe("audio/reverb");
  });

  test("reports every problem with its path", () => {
    const bad = {
      field: "audio",
      title: "Audio",
      version: 0,
      entries: [
        { ...entry, id: "graphics/reverb", aliases: ["Echo"], sources: ["http://x"], extra: 1 },
        { ...entry, id: "audio/reverb2", aliases: ["echo"], definition: "" },
      ],
    };
    try {
      validateLexicon(bad, "audio.json");
      throw new Error("should have thrown");
    } catch (err) {
      expect(err).toBeInstanceOf(LexiconError);
      const problems = (err as LexiconError).problems.join("\n");
      expect(problems).toContain("$.version must be a positive integer");
      expect(problems).toContain('unknown key "extra"');
      expect(problems).toContain('id must be "audio/<lowercase-slug>"');
      expect(problems).toContain('alias "Echo" must be lowercase');
      expect(problems).toContain("must be an https URL");
      expect(problems).toContain("$.entries[1].definition must be a non-empty string");
      expect((err as Error).message).toContain("audio.json");
    }
  });

  test("rejects an alias claimed by two entries", () => {
    expect(() =>
      validateLexicon({
        field: "audio",
        title: "Audio",
        version: 1,
        entries: [entry, { ...entry, id: "audio/other" }],
      }),
    ).toThrow(/also used by/);
  });
});

describe("shipped lexicons", () => {
  test("every file in lexicons/ validates", async () => {
    const lexicons = await loadLexicons(dir);
    expect(lexicons.length).toBeGreaterThan(0);
    for (const lex of lexicons) expect(lex.entries.length).toBeGreaterThanOrEqual(25);
  });

  test("the bundled set is exactly the files on disk", async () => {
    const onDisk = (await loadLexicons(dir)).map((l) => l.field).sort();
    expect(
      builtinLexicons()
        .map((l) => l.field)
        .sort(),
    ).toEqual(onDisk);
  });

  test("ids are unique across all lexicons", () => {
    const ids = builtinLexicons().flatMap((l) => l.entries.map((e) => e.id));
    expect(new Set(ids).size).toBe(ids.length);
  });

  test("loading a missing directory names it", async () => {
    await expect(loadLexicons(join(dir, "nope"))).rejects.toThrow(/can't read the directory/);
  });
});
