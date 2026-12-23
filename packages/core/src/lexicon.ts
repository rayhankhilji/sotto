/**
 * Lexicons: curated field vocabularies. A term may only enter a prompt if it lives here.
 * Files are untrusted input (hand-edited JSON), so they are parsed by a hand-written validator
 * that reports every problem with its path, not just the first.
 */

export interface LexiconEntry {
  /** "<field>/<slug>", e.g. "graphics/global-illumination". */
  id: string;
  term: string;
  field: string;
  /** How people actually say it, in plain words. Lowercase. */
  aliases: string[];
  /** One plain line. Shown as the gloss in learn mode. */
  definition: string;
  /** The decision this term commits the agent to. */
  settles: string;
  /** What the agent should then do. Rendered next to the term. */
  implies: string;
  /** Stack identifiers (as @sotto/context reports them) where the term applies or is especially likely. */
  stackHints: string[];
  /** Links that were opened and confirmed to describe the term. */
  sources: string[];
}

export interface Lexicon {
  field: string;
  title: string;
  version: number;
  entries: LexiconEntry[];
}

export class LexiconError extends Error {
  readonly problems: string[];
  constructor(source: string, problems: string[]) {
    super(
      `Lexicon ${source} is invalid:\n${problems.map((p) => `  - ${p}`).join("\n")}\n` +
        "Fix the listed fields (see lexicons/lexicon.schema.json) and reload.",
    );
    this.name = "LexiconError";
    this.problems = problems;
  }
}

const SLUG = /^[a-z0-9]+(?:-[a-z0-9]+)*$/;
const FIELD = /^[a-z0-9]+(?:-[a-z0-9]+)*$/;

function isRecord(v: unknown): v is Record<string, unknown> {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}

function stringField(obj: Record<string, unknown>, key: string, path: string, problems: string[]): string {
  const v = obj[key];
  if (typeof v !== "string" || v.trim().length === 0) {
    problems.push(`${path}.${key} must be a non-empty string`);
    return "";
  }
  if (v !== v.trim()) problems.push(`${path}.${key} has leading or trailing whitespace`);
  return v;
}

function stringList(
  obj: Record<string, unknown>,
  key: string,
  path: string,
  problems: string[],
  minItems: number,
): string[] {
  const v = obj[key];
  if (!Array.isArray(v)) {
    problems.push(`${path}.${key} must be an array of strings`);
    return [];
  }
  const out: string[] = [];
  v.forEach((item, i) => {
    if (typeof item !== "string" || item.trim().length === 0) {
      problems.push(`${path}.${key}[${i}] must be a non-empty string`);
    } else out.push(item);
  });
  if (out.length < minItems) problems.push(`${path}.${key} needs at least ${minItems} item(s)`);
  if (new Set(out).size !== out.length) problems.push(`${path}.${key} has duplicates`);
  return out;
}

const ENTRY_KEYS = new Set([
  "id",
  "term",
  "field",
  "aliases",
  "definition",
  "settles",
  "implies",
  "stackHints",
  "sources",
]);

/**
 * Parse an unknown value as a Lexicon. Throws LexiconError listing every problem.
 * `source` names the file in messages.
 */
export function validateLexicon(value: unknown, source = "lexicon"): Lexicon {
  const problems: string[] = [];
  if (!isRecord(value)) throw new LexiconError(source, ["root must be an object"]);
  const field = stringField(value, "field", "$", problems);
  if (field && !FIELD.test(field)) problems.push(`$.field "${field}" must be a lowercase slug`);
  const title = stringField(value, "title", "$", problems);
  const version = value.version;
  if (typeof version !== "number" || !Number.isInteger(version) || version < 1) {
    problems.push("$.version must be a positive integer");
  }
  const rawEntries = value.entries;
  const entries: LexiconEntry[] = [];
  if (!Array.isArray(rawEntries) || rawEntries.length === 0) {
    problems.push("$.entries must be a non-empty array");
  } else {
    const ids = new Set<string>();
    const aliasOwner = new Map<string, string>();
    rawEntries.forEach((raw, i) => {
      const path = `$.entries[${i}]`;
      if (!isRecord(raw)) {
        problems.push(`${path} must be an object`);
        return;
      }
      for (const key of Object.keys(raw)) {
        if (!ENTRY_KEYS.has(key)) problems.push(`${path} has unknown key "${key}"`);
      }
      const entry: LexiconEntry = {
        id: stringField(raw, "id", path, problems),
        term: stringField(raw, "term", path, problems),
        field: stringField(raw, "field", path, problems),
        aliases: stringList(raw, "aliases", path, problems, 1),
        definition: stringField(raw, "definition", path, problems),
        settles: stringField(raw, "settles", path, problems),
        implies: stringField(raw, "implies", path, problems),
        stackHints: stringList(raw, "stackHints", path, problems, 0),
        sources: stringList(raw, "sources", path, problems, 1),
      };
      const label = entry.id || path;
      if (entry.field && field && entry.field !== field) {
        problems.push(`${label}: field "${entry.field}" does not match file field "${field}"`);
      }
      if (entry.id) {
        const [prefix, slug, ...rest] = entry.id.split("/");
        if (prefix !== field || !slug || !SLUG.test(slug) || rest.length > 0) {
          problems.push(`${label}: id must be "${field}/<lowercase-slug>"`);
        }
        if (ids.has(entry.id)) problems.push(`${label}: duplicate id`);
        ids.add(entry.id);
      }
      for (const alias of entry.aliases) {
        if (alias !== alias.toLowerCase()) problems.push(`${label}: alias "${alias}" must be lowercase`);
        const owner = aliasOwner.get(alias);
        if (owner && owner !== label) problems.push(`${label}: alias "${alias}" is also used by ${owner}`);
        aliasOwner.set(alias, label);
      }
      for (const url of entry.sources) {
        if (!/^https:\/\/[^\s]+$/.test(url)) problems.push(`${label}: source "${url}" must be an https URL`);
      }
      for (const key of ["definition", "settles", "implies"] as const) {
        if (entry[key].length > 240)
          problems.push(`${label}: ${key} is over 240 characters; keep it to one line`);
      }
      entries.push(entry);
    });
  }
  if (problems.length > 0) throw new LexiconError(source, problems);
  return { field, title, version: version as number, entries };
}

/** Every entry across lexicons, keyed by id. Throws if two lexicons claim the same id. */
export function indexEntries(lexicons: readonly Lexicon[]): Map<string, LexiconEntry> {
  const map = new Map<string, LexiconEntry>();
  for (const lex of lexicons) {
    for (const e of lex.entries) {
      if (map.has(e.id)) throw new LexiconError(lex.field, [`duplicate id ${e.id} across lexicons`]);
      map.set(e.id, e);
    }
  }
  return map;
}
