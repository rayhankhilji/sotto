import type { UserTerm } from "@sotto/contracts";

/**
 * The user's own words (names, project words). Speech-to-text and models break them apart or recase them
 * ("moss runner", "Sotto kit"); every spoken variant maps back to the user's spelling. Pure.
 */

const escapeRe = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");

/** "moss-runner" and "SottoKit" match their spaced, hyphenated, recased and joined forms. */
function pattern(term: string): RegExp | undefined {
  const parts = term
    .trim()
    .split(/[\s\-_.]+|(?<=[a-z0-9])(?=[A-Z])/)
    .filter(Boolean)
    .map(escapeRe);
  if (parts.length === 0) return undefined;
  return new RegExp(`(?<![\\p{L}\\p{N}])${parts.join("[\\s\\-_.]*")}(?![\\p{L}\\p{N}])`, "giu");
}

/** The user terms said (in any spoken form) somewhere in `text`. */
export function heardTerms(text: string, terms: readonly UserTerm[]): UserTerm[] {
  return terms.filter((t) => {
    const re = pattern(t.term);
    return re ? re.test(text) : false;
  });
}

/** Every variant of a user term in `text`, written the user's way. Text without one comes back unchanged. */
export function protectSpellings(text: string, terms: readonly UserTerm[]): string {
  let out = text;
  // Longest first, so "Sotto Cloud" is matched before "Sotto" can take part of it.
  for (const t of [...terms].sort((a, b) => b.term.length - a.term.length)) {
    const re = pattern(t.term);
    if (re) out = out.replace(re, t.term.trim());
  }
  return out;
}
