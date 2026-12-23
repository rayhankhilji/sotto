import { readdir, readFile } from "node:fs/promises";
import { join } from "node:path";
import { type Lexicon, LexiconError, validateLexicon } from "./lexicon.ts";

/**
 * Read and validate every `*.json` lexicon in a directory (skipping the schema file).
 * The only filesystem access in core. Throws LexiconError naming the file and every problem.
 */
export async function loadLexicons(dir: string): Promise<Lexicon[]> {
  let names: string[];
  try {
    names = (await readdir(dir)).filter((n) => n.endsWith(".json") && !n.endsWith(".schema.json")).sort();
  } catch (err) {
    throw new LexiconError(dir, [`can't read the directory: ${(err as Error).message}`]);
  }
  const out: Lexicon[] = [];
  for (const name of names) {
    const path = join(dir, name);
    let value: unknown;
    try {
      value = JSON.parse(await readFile(path, "utf8"));
    } catch (err) {
      throw new LexiconError(path, [`not valid JSON: ${(err as Error).message}`]);
    }
    out.push(validateLexicon(value, path));
  }
  return out;
}
