import graphics from "../../../lexicons/graphics.json" with { type: "json" };
import { type Lexicon, validateLexicon } from "./lexicon.ts";

/**
 * The lexicons that ship with Sotto, imported statically so a compiled binary carries them.
 * Validated once, on first use.
 */
const RAW: Record<string, unknown> = { graphics };

let cached: Lexicon[] | undefined;

export function builtinLexicons(): Lexicon[] {
  cached ??= Object.entries(RAW).map(([name, value]) => validateLexicon(value, `lexicons/${name}.json`));
  return cached;
}
