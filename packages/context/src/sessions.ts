import { readdir, stat } from "node:fs/promises";
import { dirname, join, relative, resolve, sep } from "node:path";
import type { AgentKind, SessionContext, SessionTurn } from "@sotto/contracts";
import { BUDGET, clip, oneLine, redact } from "./text.ts";

/** A session older than this is not what the user is reacting to. */
export const SESSION_MAX_AGE_MS = 6 * 60 * 60 * 1000;
/** Only the end of a transcript matters; transcripts grow to many megabytes. */
const TAIL_BYTES = 768 * 1024;

export interface SessionOptions {
  root: string;
  home: string;
  /** Which agent the user is talking to, when the app knows. Restricts the search to it. */
  agent?: AgentKind | undefined;
  env?: Record<string, string | undefined>;
  now?: number;
}

interface Found {
  agent: "claude-code" | "codex";
  path: string;
  mtimeMs: number;
}

/** The latest Claude Code or Codex session for this repo, as recent turns. Undefined when there is none. */
export async function readSession(options: SessionOptions): Promise<SessionContext | undefined> {
  const now = options.now ?? Date.now();
  const env = options.env ?? process.env;
  const wantClaude =
    options.agent === undefined || options.agent === "claude-code" || options.agent === "other";
  const wantCodex = options.agent === undefined || options.agent === "codex" || options.agent === "other";
  const [claude, codex] = await Promise.all([
    wantClaude ? findClaudeSession(options.root, claudeHome(options.home, env)) : undefined,
    wantCodex ? findCodexSession(options.root, codexHome(options.home, env)) : undefined,
  ]);
  const latest = [claude, codex]
    .filter((f): f is Found => f !== undefined && now - f.mtimeMs < SESSION_MAX_AGE_MS)
    .sort((a, b) => b.mtimeMs - a.mtimeMs)[0];
  if (!latest) return undefined;
  const lines = await tailLines(latest.path);
  const turns =
    latest.agent === "claude-code" ? claudeTurns(lines, options.root) : codexTurns(lines, options.root);
  if (turns.length === 0) return undefined;
  return { agent: latest.agent, recentTurns: fitTurns(turns) };
}

function claudeHome(home: string, env: Record<string, string | undefined>): string {
  return env.CLAUDE_CONFIG_DIR ?? join(home, ".claude");
}

function codexHome(home: string, env: Record<string, string | undefined>): string {
  return env.CODEX_HOME ?? join(home, ".codex");
}

// ── Claude Code ──────────────────────────────────────────────────────────────
// Transcripts live in ~/.claude/projects/<launch dir with every non-alphanumeric char as "-">/<session>.jsonl.
// Each line is one event; we use type "user" / "assistant" with message.content as a string or blocks
// (text, thinking, tool_use, tool_result). Lines carry the cwd at that moment, which can drift from the
// launch dir, so a transcript under an ancestor dir counts only if its recent cwd is inside this repo.
// Format checked against real transcripts on this machine and https://code.claude.com/docs/en/how-claude-code-works.

export function encodeClaudeProject(path: string): string {
  return path.replace(/[^a-zA-Z0-9]/g, "-");
}

async function findClaudeSession(root: string, claudeDir: string): Promise<Found | undefined> {
  const projects = join(claudeDir, "projects");
  const candidates: { dir: string; exact: boolean }[] = [];
  for (let dir = root; ; dir = dirname(dir)) {
    candidates.push({ dir: join(projects, encodeClaudeProject(dir)), exact: dir === root });
    if (dir === dirname(dir)) break;
  }
  // Sessions launched inside the repo (e.g. in a package dir) count too. The encoding is lossy ("app/two"
  // and the sibling repo "app-two" share a name), so these must prove their cwd like ancestor dirs do.
  const prefix = encodeClaudeProject(root + sep);
  for (const name of await readdir(projects).catch(() => [] as string[])) {
    if (name.startsWith(prefix)) candidates.push({ dir: join(projects, name), exact: false });
  }
  let best: Found | undefined;
  for (const { dir, exact } of candidates) {
    for (const file of await newestJsonl(dir, 3)) {
      if (best && file.mtimeMs <= best.mtimeMs) continue;
      if (!exact && !(await claudeTailInside(file.path, root))) continue;
      best = { agent: "claude-code", ...file };
    }
  }
  return best;
}

async function claudeTailInside(path: string, root: string): Promise<boolean> {
  const lines = await tailLines(path, 64 * 1024);
  for (let i = lines.length - 1; i >= 0; i--) {
    const cwd = field(lines[i], "cwd");
    if (typeof cwd === "string") return isInside(cwd, root);
  }
  return false;
}

export function claudeTurns(lines: unknown[], root: string): SessionTurn[] {
  const turns: SessionTurn[] = [];
  for (const line of lines) {
    const type = field(line, "type");
    if ((type !== "user" && type !== "assistant") || field(line, "isSidechain") === true) continue;
    if (field(line, "isMeta") === true) continue;
    const origin = field(line, "origin");
    if (type === "user" && origin !== undefined && field(origin, "kind") !== "human") continue;
    const content = field(field(line, "message"), "content");
    if (type === "user") {
      const text = typeof content === "string" ? content : blocksText(content, "text");
      if (isHumanText(text)) turns.push({ role: "user", text: redact(text) });
      continue;
    }
    for (const block of Array.isArray(content) ? content : []) {
      const blockType = field(block, "type");
      if (blockType === "text") {
        const text = String(field(block, "text") ?? "").trim();
        if (text) turns.push({ role: "assistant", text: redact(text) });
      } else if (blockType === "tool_use") {
        turns.push({ role: "tool", text: redact(claudeTool(block, root)) });
      }
    }
  }
  return turns;
}

function claudeTool(block: unknown, root: string): string {
  const name = String(field(block, "name") ?? "tool");
  const input = field(block, "input");
  const path = field(input, "file_path") ?? field(input, "path") ?? field(input, "notebook_path");
  const detail =
    field(input, "description") ??
    field(input, "command") ??
    (typeof path === "string" ? relativePath(root, path) : undefined) ??
    field(input, "pattern") ??
    field(input, "url") ??
    field(input, "query") ??
    field(input, "prompt");
  return oneLine(typeof detail === "string" ? `${name}: ${detail}` : name, BUDGET.toolLine);
}

/** Harness-injected user lines (reminders, command echoes, notifications) are not the person talking. */
function isHumanText(text: string): boolean {
  const t = text.trim();
  if (!t) return false;
  if (t.startsWith("<") || t.startsWith("[Request interrupted")) return false;
  if (t.startsWith("Caveat: The messages below were generated")) return false;
  return true;
}

// ── Codex ────────────────────────────────────────────────────────────────────
// Rollouts live in ~/.codex/sessions/YYYY/MM/DD/rollout-<ts>-<id>.jsonl (older ones may be .jsonl.zst).
// Each line is {timestamp, type, payload}; type "session_meta" carries cwd, "response_item" carries
// messages (role + input_text/output_text parts), function_call, local_shell_call and custom_tool_call.
// Format from codex-rs/history/src/rollout_payload.rs and codex-rs/protocol/src/models.rs (openai/codex).

async function findCodexSession(root: string, codexDir: string): Promise<Found | undefined> {
  const sessions = join(codexDir, "sessions");
  const files: { path: string; mtimeMs: number }[] = [];
  // Walk newest day dirs first; stop once we have a few dozen candidates.
  for (const year of await sortedDesc(sessions)) {
    for (const month of await sortedDesc(join(sessions, year))) {
      for (const day of await sortedDesc(join(sessions, year, month))) {
        files.push(...(await newestJsonl(join(sessions, year, month, day), 20, true)));
        if (files.length >= 30) break;
      }
      if (files.length >= 30) break;
    }
    if (files.length >= 30) break;
  }
  files.sort((a, b) => b.mtimeMs - a.mtimeMs);
  for (const file of files) {
    const first = (await headText(file.path)).split("\n", 1)[0] ?? "";
    const meta = parse(first);
    const cwd = field(field(meta, "payload"), "cwd");
    if (field(meta, "type") === "session_meta" && typeof cwd === "string" && isInside(cwd, root)) {
      return { agent: "codex", ...file };
    }
  }
  return undefined;
}

export function codexTurns(lines: unknown[], root: string): SessionTurn[] {
  const turns: SessionTurn[] = [];
  for (const line of lines) {
    if (field(line, "type") !== "response_item") continue;
    const item = field(line, "payload");
    const type = field(item, "type");
    if (type === "message") {
      const role = field(item, "role");
      const text = blocksText(field(item, "content"), role === "user" ? "input_text" : "output_text");
      if (role === "user" && isHumanText(text) && !text.startsWith("# AGENTS.md instructions")) {
        turns.push({ role: "user", text: redact(text) });
      } else if (role === "assistant" && text.trim()) {
        turns.push({ role: "assistant", text: redact(text.trim()) });
      }
    } else if (type === "function_call" || type === "custom_tool_call" || type === "local_shell_call") {
      turns.push({ role: "tool", text: redact(codexTool(item, root)) });
    }
  }
  return turns;
}

function codexTool(item: unknown, root: string): string {
  const type = field(item, "type");
  if (type === "local_shell_call") {
    const command = field(field(item, "action"), "command");
    return oneLine(`shell: ${Array.isArray(command) ? shellJoin(command) : ""}`, BUDGET.toolLine);
  }
  const name = String(field(item, "name") ?? "tool");
  const raw = field(item, type === "custom_tool_call" ? "input" : "arguments");
  if (typeof raw !== "string") return name;
  if (name === "apply_patch" || raw.includes("*** Begin Patch")) {
    const files = [...raw.matchAll(/^\*\*\* (?:Update|Add|Delete) File: (.+)$/gm)].map((m) =>
      relativePath(root, (m[1] ?? "").trim()),
    );
    return oneLine(`apply_patch: ${files.join(", ") || "patch"}`, BUDGET.toolLine);
  }
  const args = parse(raw);
  const command = field(args, "command") ?? field(args, "cmd");
  if (Array.isArray(command)) return oneLine(`${name}: ${shellJoin(command)}`, BUDGET.toolLine);
  if (typeof command === "string") return oneLine(`${name}: ${command}`, BUDGET.toolLine);
  return oneLine(`${name}: ${raw}`, BUDGET.toolLine);
}

/** ["bash", "-lc", "npm test"] → "npm test"; anything else joined with spaces. */
function shellJoin(command: unknown[]): string {
  const parts = command.map(String);
  if (parts.length === 3 && /(^|\/)(ba|z)?sh$/.test(parts[0] ?? "") && /^-l?c$/.test(parts[1] ?? "")) {
    return parts[2] ?? "";
  }
  return parts.join(" ");
}

// ── Shared ───────────────────────────────────────────────────────────────────

/** Keep the most recent turns within the per-turn and total budgets, oldest first. */
export function fitTurns(turns: SessionTurn[]): SessionTurn[] {
  const merged = mergeToolRuns(turns);
  const out: SessionTurn[] = [];
  let total = 0;
  for (let i = merged.length - 1; i >= 0 && out.length < BUDGET.sessionTurns; i--) {
    const turn = merged[i];
    if (!turn) continue;
    const text = clip(turn.text, turn.role === "tool" ? BUDGET.toolLine * 2 : BUDGET.turnText);
    if (total + text.length > BUDGET.sessionTotal) break;
    total += text.length;
    out.unshift({ role: turn.role, text });
  }
  return out;
}

/** Runs of tool calls collapse into one line, so a busy agent doesn't push the conversation out of budget. */
function mergeToolRuns(turns: SessionTurn[]): SessionTurn[] {
  const out: SessionTurn[] = [];
  for (const turn of turns) {
    const last = out[out.length - 1];
    if (turn.role === "tool" && last?.role === "tool") last.text = `${last.text} · ${turn.text}`;
    else out.push({ ...turn });
  }
  return out;
}

async function newestJsonl(
  dir: string,
  limit: number,
  allowZst = false,
): Promise<{ path: string; mtimeMs: number }[]> {
  const names = await readdir(dir).catch(() => [] as string[]);
  const files = names.filter((n) => n.endsWith(".jsonl") || (allowZst && n.endsWith(".jsonl.zst")));
  const stats = await Promise.all(
    files.map(async (name) => {
      const path = join(dir, name);
      const info = await stat(path).catch(() => undefined);
      return info?.isFile() ? { path, mtimeMs: info.mtimeMs } : undefined;
    }),
  );
  return stats
    .filter((s): s is { path: string; mtimeMs: number } => s !== undefined)
    .sort((a, b) => b.mtimeMs - a.mtimeMs)
    .slice(0, limit);
}

async function sortedDesc(dir: string): Promise<string[]> {
  return (await readdir(dir).catch(() => [] as string[]))
    .filter((n) => /^\d+$/.test(n))
    .sort()
    .reverse();
}

async function readAll(path: string): Promise<Uint8Array> {
  const bytes = new Uint8Array(await Bun.file(path).arrayBuffer());
  return path.endsWith(".zst") ? Bun.zstdDecompressSync(bytes) : bytes;
}

async function headText(path: string): Promise<string> {
  if (path.endsWith(".zst")) return new TextDecoder().decode((await readAll(path)).slice(0, 64 * 1024));
  return await Bun.file(path)
    .slice(0, 64 * 1024)
    .text();
}

/** Parsed JSON lines from the end of a transcript; the first partial line is dropped. */
async function tailLines(path: string, bytes = TAIL_BYTES): Promise<unknown[]> {
  let text: string;
  let partial = false;
  if (path.endsWith(".zst")) {
    const all = await readAll(path);
    partial = all.length > bytes;
    text = new TextDecoder().decode(all.slice(Math.max(0, all.length - bytes)));
  } else {
    const file = Bun.file(path);
    partial = file.size > bytes;
    text = await file.slice(Math.max(0, file.size - bytes)).text();
  }
  const lines = text.split("\n");
  if (partial) lines.shift();
  return lines.map(parse).filter((v) => v !== undefined);
}

function parse(line: string): unknown {
  if (!line.trim()) return undefined;
  try {
    return JSON.parse(line) as unknown;
  } catch {
    return undefined;
  }
}

function blocksText(content: unknown, type: string): string {
  if (typeof content === "string") return content;
  if (!Array.isArray(content)) return "";
  return content
    .filter((b) => field(b, "type") === type)
    .map((b) => String(field(b, "text") ?? ""))
    .join("\n")
    .trim();
}

function isInside(path: string, root: string): boolean {
  const rel = relative(resolve(root), resolve(path));
  return rel === "" || (!rel.startsWith("..") && !rel.startsWith(sep));
}

function relativePath(root: string, path: string): string {
  return isInside(path, root) ? relative(root, resolve(root, path)) || "." : path;
}

function field(value: unknown, key: string): unknown {
  return value && typeof value === "object" && !Array.isArray(value)
    ? (value as Record<string, unknown>)[key]
    : undefined;
}
