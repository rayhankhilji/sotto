// Bug reports from the app's Settings → Data & Privacy → Report a bug. Stored for 90 days.
import { clientIP, fail, HttpError, identify, json, rateLimit, store } from "../../lib/core.ts";

export async function POST(req: Request) {
  try {
    const caller = await identify(req);
    await rateLimit(`fb-ip:${clientIP(req)}`, 10);
    await rateLimit(`fb-dev:${caller.device}`, 3);
    const body = (await req.json()) as Record<string, unknown>;
    const message = String(body.message ?? "").trim();
    const diagnostics = body.diagnostics == null ? null : String(body.diagnostics);
    if (!message) throw new HttpError(400, "Tell us what happened.");
    if (message.length > 8000 || (diagnostics?.length ?? 0) > 8000) throw new HttpError(413, "Report too long.");
    const id = `${Date.now()}-${Math.random().toString(36).slice(2, 8)}`;
    await store().set(`feedback:${id}`, {
      id,
      at: new Date().toISOString(),
      device: caller.device,
      plan: caller.plan,
      version: req.headers.get("x-sotto-version"),
      message,
      diagnostics,
    }, { ex: 60 * 60 * 24 * 90 });
    return json({ id });
  } catch (err) {
    return fail(err);
  }
}
