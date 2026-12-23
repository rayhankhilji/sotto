/** Run a short read-only command. Returns stdout, or undefined if it failed, was missing, or ran past the timeout. */
export async function run(cmd: string[], cwd: string, timeoutMs: number): Promise<string | undefined> {
  try {
    const proc = Bun.spawn(cmd, {
      cwd,
      stdout: "pipe",
      stderr: "ignore",
      stdin: "ignore",
      timeout: Math.max(1, Math.round(timeoutMs)),
      // Never take git's index lock: the user's own git commands must not wait on us.
      env: { ...process.env, GIT_OPTIONAL_LOCKS: "0", GIT_TERMINAL_PROMPT: "0", GH_PROMPT_DISABLED: "1" },
    });
    const [out, code] = await Promise.all([new Response(proc.stdout).text(), proc.exited]);
    return code === 0 ? out : undefined;
  } catch {
    // Command not installed (e.g. no `gh`) or cwd vanished.
    return undefined;
  }
}

/** Resolve to the promise's value, or `fallback` once the deadline passes. Never rejects. */
export function before<T>(promise: Promise<T>, deadline: number, fallback: T): Promise<T> {
  const remaining = deadline - performance.now();
  if (remaining <= 0) return Promise.resolve(fallback);
  return new Promise((resolve) => {
    const timer = setTimeout(() => resolve(fallback), remaining);
    promise.then(
      (value) => {
        clearTimeout(timer);
        resolve(value);
      },
      () => {
        clearTimeout(timer);
        resolve(fallback);
      },
    );
  });
}
