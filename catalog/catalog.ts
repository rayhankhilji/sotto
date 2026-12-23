/**
 * The target catalog: harnesses, providers, models and work types, as data. Every guidance line cites a
 * research file (see research/targets/README.md). The Rust engine embeds the same JSON; this module is the
 * typed TypeScript view used by the tests, the evals and the Swift generator.
 */
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { type SchemaSet, validate } from "./validate.ts";

export interface Guidance {
  text: string;
  source: string;
}

export type Layout = "claude-xml" | "codex-md" | "cursor-md" | "gemini-md" | "generic-md";
export type LegacyAgent = "claude-code" | "codex" | "cursor" | "gemini-cli" | "other";
export type Confidence = "verified" | "reported" | "unverified";

export interface WebSignal {
  host: string;
  pathPrefix?: string;
}

export interface Target {
  id: string;
  name: string;
  kind: "terminal" | "editor" | "desktop" | "web";
  vendor: string;
  provider: string | null;
  legacyAgent: LegacyAgent | null;
  profile: Layout;
  profileSource: "harness" | "model";
  style: "agent" | "chat" | "builder" | "orchestrator";
  surface: {
    repoAccess: boolean;
    runsCommands: boolean;
    editsFiles: boolean;
    fileRefs: "backtick" | "at-mention";
  };
  /** What the tool can do with the user's project, and so what the prompt asks it to hand back. */
  capability: { tools: "edit-run" | "edit" | "none"; deliverable: DeliverableKind; source: string };
  detection: {
    bundleIds: string[];
    processes: string[];
    argvMarkers: string[];
    web: WebSignal[];
    titleNames: string[];
  };
  modelPolicy: "provider" | "any" | "routed" | "inner-agent";
  defaultModel: string | null;
  /** Aliases the harness documents ("opus" in Claude Code), normalised, mapped to catalog model ids. */
  modelAliases?: { aliases: Record<string, string>; source: string };
  models: string[];
  contextFiles: string[];
  guidance: Guidance[];
  source: string;
  confidence: { detection: Confidence; models: Confidence };
}

export interface Host {
  bundleId: string;
  name: string;
}

export type DeliverableKind = "repo" | "pull-request" | "reply" | "builder";

export interface Deliverable {
  id: DeliverableKind | "reply-any";
  text: string;
  /** Model clause ids that already say this. */
  coveredBy: string[];
  source: string;
}

export interface TargetsFile {
  version: 1;
  hosts: { terminals: Host[]; browsers: Host[]; source: string };
  deliverables: Deliverable[];
  targets: Target[];
}

export type GuidanceKey =
  "structure" | "scope" | "verbosity" | "reasoning" | "toolUse" | "doneWhen" | "contextBudget" | "pitfalls";

export interface Provider {
  id: string;
  name: string;
  layout: Layout;
  structure: "xml" | "markdown" | "either-one-style" | "prose";
  constraintsFirst: boolean;
  verbosity: "concise" | "verbose" | "unknown";
  clauses: string[];
  guidance: Record<GuidanceKey, Guidance[]>;
  source: string;
}

export type Scope = "minimal" | "normal" | "ambitious";

export interface Clause {
  id: string;
  order: number;
  status: "active" | "proposed";
  when: {
    modes?: ("compile" | "followup")[];
    scopes?: Scope[];
    needsDoneWhen?: boolean;
    needsRunsCommands?: boolean;
    changesCode?: boolean;
    readOnly?: boolean;
    workTypes?: string[];
  };
  /** May contain {today}, filled from the context pack's date. */
  text: string;
  /** Regex (lower case): specialist suggestions this clause contradicts, left out when it is rendered. */
  drops?: string;
  source: string;
}

export type LegacyFamily =
  | "claude-sonnet-5.5"
  | "claude-opus-5.5"
  | "claude-fable-5.2"
  | "claude"
  | "gpt-6"
  | "gpt-6.2"
  | "gpt-6.3"
  | "gpt"
  | "gemini"
  | "unknown";

export interface Model {
  id: string;
  name: string;
  provider: string;
  match: string;
  contextWindow: number;
  reasoning: "always" | "adaptive" | "optional" | "none";
  legacyFamily: LegacyFamily;
  clauses?: string[];
  constraintStyle?: "ask-before";
  guidance?: Guidance[];
  fallback?: boolean;
  limited?: boolean;
  source: string;
}

export interface When {
  always?: true;
  missing?: string[];
  present?: string[];
}

export interface WorkType {
  id: string;
  name: string;
  axis: "domain" | "task" | "context";
  changesCode: boolean;
  cues: { strong: string[]; weak: string[] };
  specify: { id: string; label: string; detect: string[] }[];
  /** text: a repo with no identified stack; knownStack: an identified stack; noRepo: nothing to look at ("" drops it). */
  clauses: { id: string; text: string; knownStack?: string; noRepo: string; when: When }[];
  question: { text: string; options: string[]; when: When } | null;
  doneWhen: { text: string; when: When }[];
  /** Suggestions a specialist would make; the extraction model picks the ones that fit. */
  checklist: string[];
  /** The deliverable line for a tool that can't edit files, when this work isn't code. */
  reply?: string;
  source: string;
}

/** Phrases that make any request read-only ("tell me what you find before fixing anything"). */
export interface ReadOnly {
  cues: string[];
  source: string;
}

export interface Catalog {
  targets: TargetsFile;
  readOnly: ReadOnly;
  providers: Provider[];
  clauses: Clause[];
  models: Model[];
  workTypes: WorkType[];
}

export const CATALOG_DIR = import.meta.dir;
export const FILES = ["targets", "providers", "models", "work-types"] as const;
export type CatalogFile = (typeof FILES)[number];

export function readJson(name: string): unknown {
  return JSON.parse(readFileSync(join(CATALOG_DIR, name), "utf8"));
}

export function loadSchemas(): SchemaSet {
  const set: SchemaSet = {};
  for (const name of ["common", ...FILES]) {
    const file = `${name}.schema.json`;
    const schema = readJson(join("schema", file));
    if (typeof schema !== "object" || schema === null || Array.isArray(schema))
      throw new Error(`${file}: not an object`);
    set[file] = schema as SchemaSet[string];
  }
  return set;
}

/** Schema violations for one catalog file; empty when it conforms. */
export function schemaErrors(file: CatalogFile, set: SchemaSet = loadSchemas()): string[] {
  return validate(readJson(`${file}.json`), `${file}.schema.json`, set);
}

let cached: Catalog | undefined;

/** Loads and schema-checks the catalog. Throws on any violation, so the casts below are earned. */
export function loadCatalog(): Catalog {
  if (cached) return cached;
  const set = loadSchemas();
  const errors = FILES.flatMap((f) => schemaErrors(f, set).map((e) => `${f}.json ${e}`));
  if (errors.length) throw new Error(`catalog does not match its schemas:\n${errors.join("\n")}`);
  const targets = readJson("targets.json") as TargetsFile;
  const providers = readJson("providers.json") as { providers: Provider[] };
  const models = readJson("models.json") as { clauses: Clause[]; models: Model[] };
  const workTypes = readJson("work-types.json") as { readOnly: ReadOnly; workTypes: WorkType[] };
  cached = {
    targets,
    readOnly: workTypes.readOnly,
    providers: providers.providers,
    clauses: models.clauses,
    models: models.models,
    workTypes: workTypes.workTypes,
  };
  return cached;
}

// ---------- resolution ----------

/** "anthropic/claude-sonnet-5.5[1m]" → "claude-sonnet-5-5". The same normalisation the compiler uses. */
export function normaliseModelId(model: string): string {
  const bare = model.toLowerCase().split("/").pop() ?? "";
  return bare
    .replace(/\[.*?\]/g, "")
    .replace(/[._:\s]+/g, "-")
    .replace(/-+$/, "");
}

/** The first model whose match finds the normalised id; the "unknown" entry when none does. */
export function resolveModel(catalog: Catalog, model: string | undefined | null): Model {
  const unknown = catalog.models.find((m) => m.id === "unknown");
  if (!unknown) throw new Error("catalog has no unknown model");
  if (!model) return unknown;
  const id = normaliseModelId(model);
  return catalog.models.find((m) => new RegExp(m.match).test(id)) ?? unknown;
}

/**
 * The model a harness runs under a name it was given: an alias it documents, `default`/`auto` (its default,
 * returned as null so the caller applies the harness default), else the name resolved as any model id.
 */
export function aliasedModelId(target: Target, model: string): string | null {
  const id = normaliseModelId(model);
  if (id === "" || id === "default" || id === "auto") return null;
  return target.modelAliases?.aliases[id] ?? model;
}

export function targetById(catalog: Catalog, id: string): Target | undefined {
  return catalog.targets.targets.find((t) => t.id === id);
}

export function targetForBundleId(catalog: Catalog, bundleId: string): Target | undefined {
  return catalog.targets.targets.find((t) => t.detection.bundleIds.includes(bundleId));
}

/** By executable name, then by argv markers (Node-based installs run as `node …/cli.js`). */
export function targetForProcess(catalog: Catalog, name: string, argv: string[] = []): Target | undefined {
  const lower = name.toLowerCase();
  const byName = catalog.targets.targets.find((t) => t.detection.processes.includes(lower));
  if (byName) return byName;
  const args = argv.slice(0, 4).map((a) => a.toLowerCase());
  return catalog.targets.targets.find((t) =>
    t.detection.argvMarkers.some((m) => args.some((a) => a.includes(m.toLowerCase()))),
  );
}

/** Web signals in match order: a site with a path prefix before the bare host it sits under. */
export function webSignals(catalog: Catalog): { signal: WebSignal; target: Target }[] {
  const all = catalog.targets.targets.flatMap((target) =>
    target.detection.web.map((signal) => ({ signal, target })),
  );
  return [...all.filter((s) => s.signal.pathPrefix), ...all.filter((s) => !s.signal.pathPrefix)];
}

export function targetForUrl(catalog: Catalog, url: string): Target | undefined {
  let parsed: URL;
  try {
    parsed = new URL(url);
  } catch {
    return undefined;
  }
  if (parsed.protocol !== "https:" && parsed.protocol !== "http:") return undefined;
  const host = parsed.hostname.toLowerCase().replace(/^www\./, "");
  const path = parsed.pathname || "/";
  return webSignals(catalog).find(
    ({ signal }) =>
      (host === signal.host || host.endsWith(`.${signal.host}`)) &&
      (signal.pathPrefix === undefined || path.startsWith(signal.pathPrefix)),
  )?.target;
}

// ---------- work types ----------

export interface WorkTypeScore {
  id: string;
  score: number;
}

const STRONG = 3;
const WEAK = 1;
/** A strong cue in the repo's stack (Godot, SwiftUI, OpenSCAD): the project's own tools say what the work is. */
const STACK_STRONG = 2;
/** A work type needs one strong cue, or three weak ones, to count. */
export const WORK_TYPE_THRESHOLD = 3;

/**
 * Scores every work type by its cues: each strong cue the request matches adds 3, each weak cue 1. The repo's
 * stack (`context`) adds less: a strong cue it matches adds 2 and a weak one 1, so a Unity repo leans towards
 * games and needs one more word of evidence in the request. Highest first; on a tie the one with more evidence in the request,
 * then catalog order.
 */
export function scoreWorkTypes(catalog: Catalog, text: string, context = ""): WorkTypeScore[] {
  const lower = text.toLowerCase();
  const ctx = context.toLowerCase();
  const hits = (cues: string[], s: string) => (s ? cues.filter((c) => new RegExp(c, "u").test(s)).length : 0);
  return catalog.workTypes
    .map((w) => {
      const said = hits(w.cues.strong, lower) * STRONG + hits(w.cues.weak, lower) * WEAK;
      const stack = hits(w.cues.strong, ctx) * STACK_STRONG + hits(w.cues.weak, ctx) * WEAK;
      return { id: w.id, said, score: said + stack };
    })
    .filter((s) => s.score >= WORK_TYPE_THRESHOLD)
    .sort((a, b) => b.score - a.score || b.said - a.said)
    .map(({ id, score }) => ({ id, score }));
}

/** The specify ids of a work type that the text already covers. */
/** The request asks for no code change ("before fixing anything", "don't change anything"). */
export function readOnlyRequest(catalog: Catalog, text: string): boolean {
  const lower = text.toLowerCase();
  return catalog.readOnly.cues.some((c) => new RegExp(c, "u").test(lower));
}

export function presentSpecifics(work: WorkType, text: string): string[] {
  const lower = text.toLowerCase();
  return work.specify.filter((s) => s.detect.some((d) => new RegExp(d, "u").test(lower))).map((s) => s.id);
}

export function whenHolds(when: When, present: string[]): boolean {
  if (when.always) return true;
  if (when.missing) return when.missing.some((m) => !present.includes(m));
  if (when.present) return when.present.every((p) => present.includes(p));
  return false;
}
