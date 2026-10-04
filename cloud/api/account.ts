// Plan + usage for the app's Settings / Home.
import { fail, identify, json, usage } from "../lib/core.ts";

export async function GET(req: Request) {
  try {
    const caller = await identify(req);
    const u = await usage(caller);
    return json({
      plan: caller.plan,
      words_used: u.wordsUsed,
      words_limit: u.wordsLimit,
      resets_at: u.resetsAt.toISOString(),
      license_key: caller.license?.key ?? null,
      status: caller.license?.status ?? null,
    });
  } catch (err) {
    return fail(err);
  }
}
