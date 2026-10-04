// Activates an existing Pro license on another Mac (up to 3).
import { bindDevice, fail, HttpError, identify, json, rateLimit, store, type License } from "../../lib/core.ts";

export async function POST(req: Request) {
  try {
    const caller = await identify(req);
    await rateLimit(`act:${caller.device}`, 10);
    const { license_key } = (await req.json().catch(() => ({}))) as { license_key?: string };
    const key = (license_key ?? "").trim().toUpperCase();
    const license = await store().get<License>(`lic:${key}`);
    if (!license) throw new HttpError(404, "That license key doesn't exist.");
    await bindDevice(license, caller.device);
    return json({ ok: true, status: license.status });
  } catch (err) {
    return fail(err);
  }
}
