import { mkdir, mkdtemp, rm, utimes, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";

/** A throwaway directory tree; every fixture here is synthetic (no real transcripts or names). */
export async function tempDir(prefix: string): Promise<{ path: string; cleanup: () => Promise<void> }> {
  const path = await mkdtemp(join(tmpdir(), `sotto-${prefix}-`));
  return { path, cleanup: () => rm(path, { recursive: true, force: true }) };
}

export async function write(path: string, content: string, mtime?: Date): Promise<void> {
  await mkdir(dirname(path), { recursive: true });
  await writeFile(path, content);
  if (mtime) await utimes(path, mtime, mtime);
}

export function git(cwd: string, ...args: string[]): void {
  const result = Bun.spawnSync(["git", ...args], {
    cwd,
    env: {
      ...process.env,
      GIT_AUTHOR_NAME: "Test",
      GIT_AUTHOR_EMAIL: "test@example.com",
      GIT_COMMITTER_NAME: "Test",
      GIT_COMMITTER_EMAIL: "test@example.com",
    },
  });
  if (result.exitCode !== 0) throw new Error(`git ${args.join(" ")} failed: ${result.stderr.toString()}`);
}

export const jsonl = (lines: unknown[]) => `${lines.map((l) => JSON.stringify(l)).join("\n")}\n`;

/** Lines shaped like a Claude Code transcript: human turns, harness noise, thinking, tool calls. */
export function claudeTranscript(cwd: string): unknown[] {
  const base = { isSidechain: false, cwd, sessionId: "s1", version: "2.4.0" };
  return [
    { type: "queue-operation", operation: "enqueue" },
    {
      ...base,
      type: "user",
      origin: { kind: "human" },
      message: { role: "user", content: "add a sunlit room scene" },
    },
    {
      ...base,
      type: "assistant",
      message: {
        role: "assistant",
        content: [
          { type: "thinking", thinking: "private reasoning that must never leave" },
          { type: "text", text: "I'll add a room with a directional light." },
          {
            type: "tool_use",
            id: "t1",
            name: "Edit",
            input: { file_path: `${cwd}/src/scene.ts`, old_string: "a" },
          },
          {
            type: "tool_use",
            id: "t2",
            name: "Bash",
            input: { command: "bun run dev", description: "Start dev server" },
          },
        ],
      },
    },
    {
      ...base,
      type: "user",
      message: { role: "user", content: [{ type: "tool_result", tool_use_id: "t1", content: "ok" }] },
    },
    {
      ...base,
      type: "user",
      isMeta: true,
      message: { role: "user", content: "<system-reminder>internal</system-reminder>" },
    },
    {
      ...base,
      type: "user",
      origin: { kind: "task-notification" },
      message: { role: "user", content: "done" },
    },
    {
      ...base,
      isSidechain: true,
      type: "assistant",
      message: { role: "assistant", content: [{ type: "text", text: "subagent chatter" }] },
    },
    {
      ...base,
      type: "assistant",
      message: {
        role: "assistant",
        content: [{ type: "text", text: "The room renders. The far wall uses ambient light only." }],
      },
    },
    {
      ...base,
      type: "user",
      origin: { kind: "human" },
      message: {
        role: "user",
        content: "no, the light is still flat. export KEY=sk-live-abcdefghijklmnopqrstuv",
      },
    },
    { type: "last-prompt", lastPrompt: "no, the light is still flat" },
  ];
}

/** Lines shaped like a Codex rollout. */
export function codexRollout(cwd: string): unknown[] {
  const ts = "2026-12-15T10:00:00.000Z";
  return [
    {
      timestamp: ts,
      type: "session_meta",
      payload: {
        id: "t1",
        session_id: "t1",
        timestamp: ts,
        cwd,
        originator: "codex_cli",
        cli_version: "1.0.0",
      },
    },
    { timestamp: ts, type: "turn_context", payload: { cwd, model: "gpt-6.2-sol" } },
    {
      timestamp: ts,
      type: "response_item",
      payload: {
        type: "message",
        role: "developer",
        content: [{ type: "input_text", text: "system stuff" }],
      },
    },
    {
      timestamp: ts,
      type: "response_item",
      payload: {
        type: "message",
        role: "user",
        content: [{ type: "input_text", text: "<environment_context>cwd</environment_context>" }],
      },
    },
    {
      timestamp: ts,
      type: "response_item",
      payload: {
        type: "message",
        role: "user",
        content: [{ type: "input_text", text: "# AGENTS.md instructions for repo\n..." }],
      },
    },
    {
      timestamp: ts,
      type: "response_item",
      payload: {
        type: "message",
        role: "user",
        content: [{ type: "input_text", text: "make the synth pad warmer" }],
      },
    },
    {
      timestamp: ts,
      type: "response_item",
      payload: { type: "reasoning", summary: [], encrypted_content: "x" },
    },
    {
      timestamp: ts,
      type: "response_item",
      payload: {
        type: "function_call",
        name: "shell",
        arguments: JSON.stringify({ command: ["bash", "-lc", "npm test"] }),
        call_id: "c1",
      },
    },
    {
      timestamp: ts,
      type: "response_item",
      payload: { type: "function_call_output", call_id: "c1", output: "ok" },
    },
    {
      timestamp: ts,
      type: "response_item",
      payload: {
        type: "custom_tool_call",
        name: "apply_patch",
        input: `*** Begin Patch\n*** Update File: ${cwd}/src/synth.ts\n@@\n*** End Patch`,
        call_id: "c2",
      },
    },
    {
      timestamp: ts,
      type: "event_msg",
      payload: { type: "agent_message", message: "duplicate of the response item" },
    },
    {
      timestamp: ts,
      type: "response_item",
      payload: {
        type: "message",
        role: "assistant",
        content: [{ type: "output_text", text: "Lowered the filter cutoff and added chorus." }],
      },
    },
  ];
}
