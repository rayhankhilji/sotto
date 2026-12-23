import { mkdir, rename, writeFile } from "node:fs/promises";
import { dirname, join } from "node:path";
import type { UserTerm } from "@sotto/contracts";
import { ConfigError } from "./config.ts";

/** The user's own names and project words. They live beside config.json, never in the repo's lexicons. */
export const TERMS_FILE = "user-terms.json";
const MAX_TERMS = 500;
const MAX_TERM = 80;
const MAX_DEFINITION = 300;

export function termsPath(configPath: string): string {
  return join(dirname(configPath), TERMS_FILE);
}

/**
 * Validate and tidy a list from the app or the file: trimmed, empty dropped, the first of any
 * case-insensitive duplicate kept. Anything malformed is an error naming the entry, not a silent drop.
 */
export function cleanTerms(raw: unknown, source = "terms"): UserTerm[] {
  if (!Array.isArray(raw))
    throw new ConfigError(`${source} must be a list.`, 'Example: [{"term": "SottoKit"}]');
  const seen = new Set<string>();
  const out: UserTerm[] = [];
  raw.forEach((item, i) => {
    const { term, definition } = (item && typeof item === "object" ? item : {}) as Record<string, unknown>;
    if (typeof term !== "string" || (definition !== undefined && typeof definition !== "string")) {
      throw new ConfigError(
        `${source}[${i}] must be { term, definition? } with strings.`,
        `Got ${JSON.stringify(item)}.`,
      );
    }
    const t = term.trim().replace(/\s+/g, " ");
    const d = definition?.trim().replace(/\s+/g, " ") ?? "";
    if (!t || seen.has(t.toLowerCase())) return;
    if (t.length > MAX_TERM || d.length > MAX_DEFINITION) {
      throw new ConfigError(
        `${source}[${i}] is too long.`,
        `Keep terms under ${MAX_TERM} characters and definitions under ${MAX_DEFINITION}.`,
      );
    }
    seen.add(t.toLowerCase());
    out.push(d ? { term: t, definition: d } : { term: t });
  });
  if (out.length > MAX_TERMS) throw new ConfigError(`${source} has over ${MAX_TERMS} terms.`, "Remove some.");
  return out;
}

/** Missing file → no terms. A broken file is an error with the path, like config.json. */
export async function loadTerms(path: string): Promise<UserTerm[]> {
  const file = Bun.file(path);
  if (!(await file.exists())) return [];
  let raw: unknown;
  try {
    raw = JSON.parse(await file.text());
  } catch {
    throw new ConfigError(`${path} isn't valid JSON.`, "Fix the file, or delete it to start with no terms.");
  }
  return cleanTerms(raw, path);
}

export async function saveTerms(terms: UserTerm[], path: string): Promise<void> {
  await mkdir(dirname(path), { recursive: true });
  const temp = `${path}.${process.pid}.tmp`;
  await writeFile(temp, `${JSON.stringify(terms, null, 2)}\n`);
  await rename(temp, path);
}
