/**
 * Text normalisation shared by retrieval and fidelity. Deterministic and cheap: lowercase, fold
 * punctuation and accents, split into tokens, and apply a light stemmer so "shadows", "shadowed" and
 * "shadow" meet. Not linguistics; just enough for spoken English to hit lexicon aliases.
 */

const STOPWORDS = new Set(
  (
    "a an the and or but if then so of to in on at by for with from into onto over under as is are was were be been " +
    "being it its it's this that these those there here i me my we our you your he she they them their his her " +
    "do does did doing have has had just like really kind sort bit some any very much more most also too can could " +
    "would should will shall may might must want wanna gonna need make made get got let lets thing things stuff " +
    "um uh er erm yeah okay ok basically actually literally maybe probably something not no all what when where how why " +
    "which who whom one ones up out about than"
  ).split(" "),
);

export function isStopword(token: string): boolean {
  return STOPWORDS.has(token);
}

/** Lowercase, strip accents, turn every non-alphanumeric run (except intra-word ' . - /) into a space. */
export function fold(text: string): string {
  return text
    .normalize("NFKD")
    .replace(/[̀-ͯ]/g, "")
    .toLowerCase()
    .replace(/[’‘]/g, "'")
    .replace(/[^a-z0-9'.\-/+#\s]/g, " ")
    .replace(/(^|\s)['.\-/]+|['.\-/]+(?=\s|$)/g, " ")
    .replace(/\s+/g, " ")
    .trim();
}

/** Light suffix stripping. Conservative: only touches tokens long enough that the stem stays meaningful. */
export function stem(token: string): string {
  let t = token.replace(/'s$/, "");
  if (t.length > 5 && t.endsWith("ies")) return `${t.slice(0, -3)}y`;
  if (t.length > 5 && t.endsWith("ing")) t = t.slice(0, -3);
  else if (t.length > 4 && t.endsWith("ed")) t = t.slice(0, -2);
  else if (t.length > 4 && /(ss|us|is)$/.test(t)) return t;
  else if (t.length > 4 && /(ches|shes|sses|xes)$/.test(t)) t = t.slice(0, -2);
  else if (t.length > 3 && t.endsWith("s")) t = t.slice(0, -1);
  // "shadowing" → "shadow", "baking" → "bak" → keep consistent with "bake" → "bak"
  if (t.length > 3 && t.endsWith("e")) t = t.slice(0, -1);
  // doubled final consonant from -ing/-ed: "dropped" → "dropp" → "drop"
  if (t.length > 3 && /([bdgklmnprt])\1$/.test(t)) t = t.slice(0, -1);
  return t;
}

export function tokens(text: string): string[] {
  const folded = fold(text);
  return folded.length === 0 ? [] : folded.split(" ");
}

export function stems(text: string): string[] {
  return tokens(text).map(stem);
}

/** Stemmed tokens with stopwords removed: the words that carry meaning. */
export function contentStems(text: string): string[] {
  return tokens(text)
    .filter((t) => !isStopword(t) && t.length > 1)
    .map(stem);
}

/** True when every stem of `phrase` appears contiguously in `haystack` (both stemmed token lists). */
export function containsSequence(haystack: readonly string[], phrase: readonly string[]): boolean {
  if (phrase.length === 0 || phrase.length > haystack.length) return false;
  outer: for (let i = 0; i <= haystack.length - phrase.length; i++) {
    for (let j = 0; j < phrase.length; j++) {
      if (haystack[i + j] !== phrase[j]) continue outer;
    }
    return true;
  }
  return false;
}

/** Share of `part`'s content stems that occur anywhere in `whole`. 1 when `part` has no content words. */
export function coverage(part: string, whole: ReadonlySet<string>): number {
  const words = contentStems(part);
  if (words.length === 0) return 1;
  let hit = 0;
  for (const w of words) if (whole.has(w)) hit++;
  return hit / words.length;
}

/** FNV-1a 32-bit, hex. Stable ids for questions and fixtures. */
export function hash(text: string): string {
  let h = 0x811c9dc5;
  for (let i = 0; i < text.length; i++) {
    h ^= text.charCodeAt(i);
    h = Math.imul(h, 0x01000193);
  }
  return (h >>> 0).toString(16).padStart(8, "0");
}

/** Numbers as written in text ("55", "2.5", "1,000", "60fps" → "60"; not the "3" of "3D"). Used to catch invented metrics. */
export function numbersIn(text: string): string[] {
  return [...text.matchAll(/(?<![\w.])(\d+(?:[.,]\d+)*)(?![dD]\b)/g)].map((m) =>
    (m[1] ?? "").replace(/,/g, ""),
  );
}

const NUMBER_WORDS: Record<string, string> = {
  zero: "0",
  one: "1",
  two: "2",
  three: "3",
  four: "4",
  five: "5",
  six: "6",
  seven: "7",
  eight: "8",
  nine: "9",
  ten: "10",
  eleven: "11",
  twelve: "12",
  fifteen: "15",
  twenty: "20",
  thirty: "30",
  forty: "40",
  fifty: "50",
  sixty: "60",
  hundred: "100",
  thousand: "1000",
};

/** Spoken number words replaced by digits ("at three" → "at 3"), so a polished "3" still matches. */
export function withDigits(text: string): string {
  return text.replace(/[a-z]+/gi, (w) => NUMBER_WORDS[w.toLowerCase()] ?? w);
}

/** Numbers spoken as words in an utterance, so "sixty fps" grounds a rendered "60". */
export function spokenNumbers(text: string): string[] {
  const out: string[] = [];
  for (const t of tokens(text)) {
    const n = NUMBER_WORDS[t];
    if (n !== undefined) out.push(n);
  }
  return out;
}

export function truncate(text: string, max: number): string {
  if (text.length <= max) return text;
  const cut = text.slice(0, max);
  const lastSpace = cut.lastIndexOf(" ");
  return `${(lastSpace > max * 0.6 ? cut.slice(0, lastSpace) : cut).trimEnd()}…`;
}
