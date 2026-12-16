import { describe, expect, test } from "bun:test";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { modelFamily } from "../packages/core/src/profiles.ts";
import { generate, OUTPUT } from "./build.ts";
import {
  FILES,
  loadCatalog,
  loadSchemas,
  presentSpecifics,
  resolveModel,
  schemaErrors,
  scoreWorkTypes,
  targetById,
  targetForBundleId,
  targetForProcess,
  targetForUrl,
  whenHolds,
} from "./catalog.ts";
import { validate } from "./validate.ts";

const ROOT = join(import.meta.dir, "..");
const c = loadCatalog();
const { targets, hosts } = c.targets;

function slug(heading: string): string {
  return heading
    .trim()
    .toLowerCase()
    .replace(/[^\w\- ]/g, "")
    .replace(/ /g, "-");
}

/** Every `source` string anywhere in a value. */
function sources(v: unknown, out: string[] = []): string[] {
  if (Array.isArray(v)) for (const x of v) sources(x, out);
  else if (typeof v === "object" && v !== null) {
    for (const [k, x] of Object.entries(v)) {
      if (k === "source" && typeof x === "string") out.push(x);
      else sources(x, out);
    }
  }
  return out;
}

function dupes(xs: string[]): string[] {
  return xs.filter((x, i) => xs.indexOf(x) !== i);
}

describe("catalog schemas", () => {
  test.each([...FILES])("%s.json conforms to its schema", (file) => {
    expect(schemaErrors(file)).toEqual([]);
  });

  test("the validator rejects what it should", () => {
    const set = loadSchemas();
    const good = JSON.parse(readFileSync(join(import.meta.dir, "providers.json"), "utf8"));
    expect(validate(good, "providers.schema.json", set)).toEqual([]);
    const p = good.providers[0];
    const bad = { ...good, providers: [{ ...p, layout: "html", extra: 1, source: "notes.md" }] };
    delete bad.providers[0].name;
    const errors = validate(bad, "providers.schema.json", set);
    expect(errors.some((e) => e.includes('missing "name"'))).toBe(true);
    expect(errors.some((e) => e.includes('"html" is not one of'))).toBe(true);
    expect(errors.some((e) => e.includes('unexpected property "extra"'))).toBe(true);
    expect(errors.some((e) => e.includes("does not match"))).toBe(true);
    expect(() => validate(1, "x.schema.json", { "x.schema.json": { maxItems: 1 } })).toThrow(/unsupported/);
  });
});

describe("catalog sources", () => {
  const all = [c.targets, c.providers, c.clauses, c.models, c.workTypes].flatMap((x) => sources(x));
  const anchors = new Map<string, Set<string>>();

  test("every source names a research file and heading that exist", () => {
    const missing: string[] = [];
    for (const src of all) {
      const [file = "", anchor] = src.split("#");
      const full = join(ROOT, file);
      if (!existsSync(full)) {
        missing.push(src);
        continue;
      }
      let set = anchors.get(file);
      if (!set) {
        const headings = readFileSync(full, "utf8")
          .split("\n")
          .filter((l) => l.startsWith("#"))
          .map((l) => slug(l.replace(/^#+/, "")));
        set = new Set(headings);
        anchors.set(file, set);
      }
      if (anchor && !set.has(anchor)) missing.push(src);
    }
    expect(missing).toEqual([]);
  });

  test("every guidance line cites a source", () => {
    const lines = [
      ...targets.flatMap((t) => t.guidance),
      ...c.providers.flatMap((p) => Object.values(p.guidance).flat()),
      ...c.models.flatMap((m) => m.guidance ?? []),
    ];
    expect(lines.length).toBeGreaterThan(100);
    expect(lines.filter((g) => !g.source.startsWith("research/"))).toEqual([]);
  });

  test("every harness and provider research note backs a catalog entry", () => {
    const cited = new Set(all.map((s) => s.split("#")[0]));
    const notes = (dir: string) =>
      readdirSync(join(ROOT, dir))
        .filter((f) => f.endsWith(".md"))
        .map((f) => `${dir}/${f}`);
    const uncited = [
      ...notes("research/targets/harnesses"),
      ...notes("research/targets/providers"),
      "research/work-types.md",
    ].filter((f) => !cited.has(f));
    expect(uncited).toEqual([]);
  });
});

describe("catalog references", () => {
  const providerIds = new Set(c.providers.map((p) => p.id));
  const modelIds = new Set(c.models.map((m) => m.id));
  const clauseIds = new Set(c.clauses.map((x) => x.id));

  test("ids are unique", () => {
    expect(dupes(targets.map((t) => t.id))).toEqual([]);
    expect(dupes(c.providers.map((p) => p.id))).toEqual([]);
    expect(dupes(c.models.map((m) => m.id))).toEqual([]);
    expect(dupes(c.clauses.map((x) => x.id))).toEqual([]);
    expect(dupes(c.workTypes.map((w) => w.id))).toEqual([]);
    expect(dupes(c.workTypes.flatMap((w) => w.clauses.map((x) => x.id)))).toEqual([]);
  });

  test("targets name providers and models that exist", () => {
    for (const t of targets) {
      if (t.provider !== null)
        expect({ t: t.id, ok: providerIds.has(t.provider) }).toEqual({ t: t.id, ok: true });
      for (const m of [...t.models, ...(t.defaultModel ? [t.defaultModel] : [])]) {
        expect({ t: t.id, m, ok: modelIds.has(m) }).toEqual({ t: t.id, m, ok: true });
      }
      if (t.defaultModel) expect(t.models).toContain(t.defaultModel);
    }
  });

  test("models and providers name clauses and providers that exist", () => {
    for (const m of c.models) {
      expect({ m: m.id, ok: providerIds.has(m.provider) }).toEqual({ m: m.id, ok: true });
      for (const id of m.clauses ?? [])
        expect({ m: m.id, id, ok: clauseIds.has(id) }).toEqual({ m: m.id, id, ok: true });
    }
    for (const p of c.providers) for (const id of p.clauses) expect(clauseIds.has(id)).toBe(true);
  });

  test("work-type conditions name specifics the work type defines", () => {
    for (const w of c.workTypes) {
      const ids = new Set(w.specify.map((s) => s.id));
      const whens = [...w.clauses.map((x) => x.when), ...w.doneWhen.map((d) => d.when)];
      if (w.question) whens.push(w.question.when);
      for (const when of whens) {
        for (const id of [...(when.missing ?? []), ...(when.present ?? [])]) {
          expect({ w: w.id, id, ok: ids.has(id) }).toEqual({ w: w.id, id, ok: true });
        }
        expect(Boolean(when.always || when.missing?.length || when.present?.length)).toBe(true);
      }
    }
  });

  test("every regex compiles", () => {
    const regexes = [
      ...c.models.map((m) => m.match),
      ...c.workTypes.flatMap((w) => [
        ...w.cues.strong,
        ...w.cues.weak,
        ...w.specify.flatMap((s) => s.detect),
      ]),
    ];
    for (const r of regexes) expect(() => new RegExp(r, "u")).not.toThrow();
  });

  test("active clauses are the compiler's text, word for word", () => {
    const source = readFileSync(join(ROOT, "packages/core/src/clauses.ts"), "utf8");
    for (const x of c.clauses.filter((x) => x.status === "active")) {
      expect({ id: x.id, inCompiler: source.includes(JSON.stringify(x.text)) }).toEqual({
        id: x.id,
        inCompiler: true,
      });
    }
  });
});

describe("model resolution", () => {
  test("every specific model id resolves to its own entry", () => {
    for (const m of c.models.filter((m) => !m.fallback)) {
      expect({ id: m.id, got: resolveModel(c, m.id).id }).toEqual({ id: m.id, got: m.id });
    }
  });

  test("every fallback catches its own family name", () => {
    for (const m of c.models.filter((m) => m.fallback && m.id !== "unknown")) {
      expect({ id: m.id, got: resolveModel(c, m.id).id }).toEqual({ id: m.id, got: m.id });
    }
  });

  test("vendor-prefixed and suffixed ids resolve like the bare id", () => {
    expect(resolveModel(c, "anthropic/claude-sonnet-5.5[1m]").id).toBe("claude-sonnet-5-5");
    expect(resolveModel(c, "openai/gpt-6.2-sol").id).toBe("gpt-6.2-sol");
    expect(resolveModel(c, "gpt-6.2-astra").id).toBe("gpt-6.2-astra");
    expect(resolveModel(c, "gpt-6").id).toBe("gpt-6-astra");
    expect(resolveModel(c, "deepseek/deepseek-v4.1-flash-1214").id).toBe("deepseek-flash");
    expect(resolveModel(c, "qwen/qwen3-coder").id).toBe("qwen3-coder-plus");
    expect(resolveModel(c, "kimi-for-coding").id).toBe("kimi-k2.7-code");
    expect(resolveModel(c, "z-ai/glm-5.4").id).toBe("glm-5.4");
    expect(resolveModel(c, "llama3.3:70b").id).toBe("llama");
    expect(resolveModel(c, "something-new").id).toBe("unknown");
    expect(resolveModel(c, undefined).id).toBe("unknown");
  });

  test("legacyFamily is what the current model switch returns for the id", () => {
    for (const m of c.models.filter((m) => m.id !== "unknown")) {
      expect({ id: m.id, family: modelFamily(m.id, "other") }).toEqual({ id: m.id, family: m.legacyFamily });
    }
  });
});

describe("targets", () => {
  const LAYOUT = {
    "claude-code": "claude-xml",
    codex: "codex-md",
    cursor: "cursor-md",
    "gemini-cli": "gemini-md",
    other: "generic-md",
  } as const;

  test("the five contract agent ids are catalog targets with their current layout", () => {
    for (const [id, layout] of Object.entries(LAYOUT)) {
      expect(targetById(c, id)?.legacyAgent).toBe(id as keyof typeof LAYOUT);
      expect(targetById(c, id)?.profile).toBe(layout);
    }
  });

  test("a target that maps to a named agent keeps that agent's layout", () => {
    for (const t of targets.filter((t) => t.legacyAgent && t.legacyAgent !== "other")) {
      expect({ id: t.id, profile: t.profile }).toEqual({
        id: t.id,
        profile: LAYOUT[t.legacyAgent ?? "other"],
      });
    }
  });

  test("the user's named tools are all in the catalog", () => {
    for (const id of [
      "devin-web",
      "devin-desktop",
      "devin-cli",
      "claude-code",
      "claude-web",
      "chatgpt-web",
      "codex",
      "deepseek-web",
      "qwen-web",
      "qwen-code",
      "paradev",
      "t3-code",
      "t3-chat",
      "cursor",
      "grok-build-cli",
      "grok-build-web",
    ]) {
      expect(targetById(c, id)?.id).toBe(id);
    }
  });

  test("detection signals are unambiguous", () => {
    const bundles = [
      ...targets.flatMap((t) => t.detection.bundleIds),
      ...hosts.terminals.map((h) => h.bundleId),
    ];
    expect(dupes([...bundles, ...hosts.browsers.map((h) => h.bundleId)])).toEqual([]);
    expect(dupes(targets.flatMap((t) => t.detection.processes))).toEqual([]);
    expect(dupes(targets.flatMap((t) => t.detection.titleNames))).toEqual([]);
    expect(
      dupes(targets.flatMap((t) => t.detection.web.map((w) => `${w.host}${w.pathPrefix ?? ""}`))),
    ).toEqual([]);
    for (const t of targets) for (const p of t.detection.processes) expect(p).toBe(p.toLowerCase());
  });

  test("detection finds the right target", () => {
    expect(targetForBundleId(c, "com.todesktop.230313mzl4w4u92")?.id).toBe("cursor");
    expect(targetForBundleId(c, "com.t3tools.t3code")?.id).toBe("t3-code");
    expect(targetForBundleId(c, "com.superset.desktop")?.id).toBe("paradev");
    expect(targetForBundleId(c, "com.openai.chat")?.legacyAgent).toBe("codex");
    expect(
      targetForProcess(c, "node", ["node", "/usr/lib/node_modules/@openai/codex/bin/codex.js"])?.id,
    ).toBe("codex");
    expect(targetForProcess(c, "grok")?.id).toBe("grok-build-cli");
    expect(targetForUrl(c, "https://claude.ai/code/session_1")?.id).toBe("claude-web-code");
    expect(targetForUrl(c, "https://claude.ai/chat/abc")?.id).toBe("claude-web");
    expect(targetForUrl(c, "https://chatgpt.com/codex/tasks")?.id).toBe("codex-cloud");
    expect(targetForUrl(c, "https://www.kimi.com/chat")?.id).toBe("kimi-web");
    expect(targetForUrl(c, "https://cursor.com/pricing")).toBeUndefined();
    expect(targetForUrl(c, "https://cursor.com/agents")?.legacyAgent).toBe("cursor");
    expect(targetForUrl(c, "https://chat.deepseek.com/")?.id).toBe("deepseek-web");
  });

  test("the generated Swift is in sync (run `bun catalog/build.ts` if this fails)", () => {
    expect(readFileSync(OUTPUT, "utf8")).toBe(generate());
  });
});

describe("work types", () => {
  const top = (text: string) => scoreWorkTypes(c, text)[0]?.id;

  test("cues pick the work type a specialist would", () => {
    expect(top("the player's jump feels floaty in the godot platformer, add coyote time")).toBe("game");
    expect(top("make a 30 second vertical trailer, quick cuts, three shots, music under the voiceover")).toBe(
      "video",
    );
    expect(top("design an enclosure in openscad with 2 mm walls and m3 screw holes, 0.2 mm clearance")).toBe(
      "cad",
    );
    expect(top("the login page crashes with a stack trace when the email is empty")).toBe("bug-fix");
    expect(top("refactor the auth module, split it into smaller files")).toBe("refactor");
    expect(top("retopo the character mesh in blender, keep it under 10k tris, export glb")).toBe(
      "3d-modelling",
    );
    expect(top("add a swiftui settings screen to the ios app")).toBe("apple-app");
    expect(top("compare the three vector databases and give me a table with sources")).toBe("research");
    expect(top("ok so")).toBeUndefined();
  });

  test("specifics already said are found, and their clauses drop out", () => {
    const cad = c.workTypes.find((w) => w.id === "cad");
    if (!cad) throw new Error("no cad");
    const said = presentSpecifics(cad, "a bracket in mm, 3d printed, 0.2 mm clearance");
    expect(said).toEqual(expect.arrayContaining(["units", "tolerances", "process"]));
    const clause = cad.clauses.find((x) => x.id === "cad-params");
    expect(clause && whenHolds(clause.when, said)).toBe(false);
    expect(clause && whenHolds(clause.when, [])).toBe(true);
  });

  test("work-type clauses state no numbers the user did not say", () => {
    for (const w of c.workTypes) {
      for (const x of [...w.clauses.map((x) => x.text), ...w.doneWhen.map((d) => d.text)]) {
        expect({ id: w.id, x, digits: /\d/.test(x) }).toEqual({ id: w.id, x, digits: false });
      }
    }
  });
});
