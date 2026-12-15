import { createApp } from "./app.ts";
import { cleanup } from "./cleanup.ts";
import type { Env } from "./env.ts";

const app = createApp();

export default {
  fetch: app.fetch,
  async scheduled(_controller: unknown, env: Env): Promise<void> {
    await cleanup(env.DB, new Date());
  },
};
