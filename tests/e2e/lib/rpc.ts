import type { DaemonMethod, DaemonNotifications, Params, Result } from "@sotto/contracts";

/**
 * Drives `sotto daemon` exactly as the Mac app does: newline-delimited JSON-RPC 2.0 over stdio
 * (packages/contracts/src/rpc.ts). Collects notifications and stderr for assertions and failure reports.
 */

export class RpcError extends Error {
  constructor(
    readonly code: number,
    message: string,
    readonly data: unknown,
  ) {
    super(message);
  }
}

export interface Notification<N extends keyof DaemonNotifications = keyof DaemonNotifications> {
  method: N;
  params: DaemonNotifications[N];
}

/** Any one notification, typed by method so checking `method` narrows `params`. */
export type AnyNotification = {
  [N in keyof DaemonNotifications]: Notification<N>;
}[keyof DaemonNotifications];

interface Pending {
  resolve: (value: unknown) => void;
  reject: (error: Error) => void;
  method: string;
}

export class DaemonClient {
  readonly notifications: AnyNotification[] = [];
  /** Lines on stdout that weren't JSON-RPC. The protocol channel must stay clean, so tests assert this is empty. */
  readonly strayStdout: string[] = [];
  /** Responses whose id we never sent, e.g. the error reply to a malformed line (id null). */
  readonly unsolicited: Record<string, unknown>[] = [];
  stderr = "";
  private nextId = 1;
  private readonly pending = new Map<number, Pending>();
  private readonly proc: Bun.Subprocess<"pipe", "pipe", "pipe">;
  readonly exited: Promise<number>;

  constructor(command: string[], options: { cwd: string; env: Record<string, string> }) {
    this.proc = Bun.spawn(command, {
      cwd: options.cwd,
      env: options.env,
      stdin: "pipe",
      stdout: "pipe",
      stderr: "pipe",
    });
    this.exited = this.proc.exited;
    void this.readStdout();
    void this.readStderr();
    void this.exited.then((code) => {
      for (const p of this.pending.values()) {
        p.reject(
          new Error(`daemon exited with ${code} during ${p.method}. stderr:\n${this.stderr.slice(-2000)}`),
        );
      }
      this.pending.clear();
    });
  }

  request<M extends DaemonMethod>(method: M, params: Params<M>, timeoutMs = 15_000): Promise<Result<M>> {
    const id = this.nextId++;
    const line = `${JSON.stringify({ jsonrpc: "2.0", id, method, params })}\n`;
    return new Promise<Result<M>>((resolve, reject) => {
      const timer = setTimeout(() => {
        this.pending.delete(id);
        reject(new Error(`${method} timed out after ${timeoutMs} ms. stderr:\n${this.stderr.slice(-2000)}`));
      }, timeoutMs);
      this.pending.set(id, {
        method,
        resolve: (v) => {
          clearTimeout(timer);
          resolve(v as Result<M>);
        },
        reject: (e) => {
          clearTimeout(timer);
          reject(e);
        },
      });
      this.proc.stdin.write(line);
      this.proc.stdin.flush();
    });
  }

  /** Sends raw bytes, for protocol-robustness checks. */
  sendRaw(text: string): void {
    this.proc.stdin.write(text);
    this.proc.stdin.flush();
  }

  /** Ends stdin (the app quitting) and waits for the daemon to exit; kills it after 3 s. */
  async close(): Promise<number> {
    this.proc.stdin.end();
    const timer = setTimeout(() => this.proc.kill(), 3_000);
    const code = await this.exited;
    clearTimeout(timer);
    return code;
  }

  private handle(line: string): void {
    let message: Record<string, unknown>;
    try {
      message = JSON.parse(line) as Record<string, unknown>;
    } catch {
      this.strayStdout.push(line);
      return;
    }
    if (message.jsonrpc !== "2.0") {
      this.strayStdout.push(line);
      return;
    }
    if (typeof message.method === "string" && message.id === undefined) {
      this.notifications.push({ method: message.method, params: message.params } as AnyNotification);
      return;
    }
    const pending = typeof message.id === "number" ? this.pending.get(message.id) : undefined;
    if (!pending) {
      this.unsolicited.push(message);
      return;
    }
    this.pending.delete(message.id as number);
    const error = message.error as { code?: number; message?: string; data?: unknown } | undefined;
    if (error) pending.reject(new RpcError(error.code ?? 0, error.message ?? "unknown error", error.data));
    else pending.resolve(message.result);
  }

  private async readStdout(): Promise<void> {
    const decoder = new TextDecoder();
    let buffer = "";
    for await (const chunk of this.proc.stdout) {
      buffer += decoder.decode(chunk, { stream: true });
      let newline = buffer.indexOf("\n");
      while (newline !== -1) {
        const line = buffer.slice(0, newline).trim();
        buffer = buffer.slice(newline + 1);
        if (line) this.handle(line);
        newline = buffer.indexOf("\n");
      }
    }
  }

  private async readStderr(): Promise<void> {
    const decoder = new TextDecoder();
    for await (const chunk of this.proc.stderr) this.stderr += decoder.decode(chunk, { stream: true });
  }
}
