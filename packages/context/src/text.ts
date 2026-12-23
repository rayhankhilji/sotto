/** Character budgets per field. The whole pack stays small enough to send with every compile. */
export const BUDGET = {
  readme: 1500,
  instructionFile: 2000,
  instructionsTotal: 6000,
  treeEntries: 40,
  commits: 8,
  commitSubject: 120,
  dirty: 30,
  sessionTurns: 12,
  turnText: 600,
  toolLine: 160,
  sessionTotal: 5000,
  selection: 2000,
  issues: 5,
  issueTitle: 140,
} as const;

/** Trim to `max` characters on a word boundary where possible, marking the cut. */
export function clip(text: string, max: number): string {
  const clean = text.trim();
  if (clean.length <= max) return clean;
  const cut = clean.slice(0, max - 1);
  const space = cut.lastIndexOf(" ");
  return `${space > max * 0.7 ? cut.slice(0, space) : cut}…`;
}

/** Collapse whitespace to single spaces: for one-line fields. */
export function oneLine(text: string, max: number): string {
  return clip(text.replace(/\s+/g, " "), max);
}

/**
 * Remove things that look like credentials before any text leaves the machine.
 * Sessions and remotes can carry tokens pasted into commands; the compile model never needs them.
 */
const SECRET_PATTERNS: RegExp[] = [
  /\b(?:sk|pk|rk)-(?:[a-z]+-)?[A-Za-z0-9_-]{16,}/g, // OpenAI / Anthropic / OpenRouter style keys
  /\bgh[pousr]_[A-Za-z0-9]{20,}/g, // GitHub tokens
  /\bgithub_pat_[A-Za-z0-9_]{20,}/g,
  /\bxox[abprs]-[A-Za-z0-9-]{10,}/g, // Slack
  /\bAKIA[0-9A-Z]{16}\b/g, // AWS access key id
  /\bAIza[0-9A-Za-z_-]{30,}/g, // Google API keys
  /\bgsk_[A-Za-z0-9]{20,}/g, // Groq
  /\b(?:sk|rk)_(?:live|test)_[A-Za-z0-9]{16,}/g, // Stripe secret and restricted keys
  /\bwhsec_[A-Za-z0-9]{16,}/g, // Stripe webhook secrets
  /\bnpm_[A-Za-z0-9]{30,}/g, // npm
  /\bhf_[A-Za-z0-9]{30,}/g, // Hugging Face
  /\bglpat-[A-Za-z0-9_-]{20,}/g, // GitLab
  /\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}/g, // JWTs
  /-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----/g,
];

export function redact(text: string): string {
  let out = text;
  for (const pattern of SECRET_PATTERNS) out = out.replace(pattern, "[redacted]");
  out = out.replace(/\b(Bearer|Basic)\s+[A-Za-z0-9._~+/=-]{12,}/g, "$1 [redacted]");
  // "API_KEY=…", "token: …", "**Password:** `…`" (markdown emphasis and backticks included).
  out = out.replace(
    /\b([A-Za-z_]*(?:api[_-]?key|token|secret|password|passwd)[A-Za-z_]*)([*_]*\s*[=:]\s*[*_]*\s*)([`"']?)[^\s`"']{6,}\3/gi,
    "$1$2[redacted]",
  );
  return out;
}

/** "https://user:token@github.com/a/b.git" → "https://github.com/a/b.git"; never ship credentials. */
export function cleanRemote(url: string): string {
  return url.trim().replace(/^(https?:\/\/)[^@/]+@/, "$1");
}
