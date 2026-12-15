import { chmod, mkdir, writeFile } from "node:fs/promises";
import { join } from "node:path";
import { DEVICE_ID } from "@sotto/providers";

/**
 * A stable random id for this machine, used only to mint its Sotto Cloud trial key. Asking again with the
 * same id gets a fresh key on the same account, so the file is private to the user (0600).
 */
export async function deviceId(dir: string): Promise<string> {
  const path = join(dir, "device-id");
  const file = Bun.file(path);
  if (await file.exists()) {
    const existing = (await file.text()).trim();
    if (DEVICE_ID.test(existing)) return existing;
  }
  const id = crypto.randomUUID();
  await mkdir(dir, { recursive: true });
  await writeFile(path, `${id}\n`, { mode: 0o600 });
  await chmod(path, 0o600);
  return id;
}
