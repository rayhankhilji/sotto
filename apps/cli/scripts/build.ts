/**
 * Build standalone `sotto` binaries with `bun build --compile` (the Bun runtime is embedded; no install needed).
 *
 *   bun apps/cli/scripts/build.ts                       all targets
 *   bun apps/cli/scripts/build.ts darwin-arm64          one target
 *
 * Output: apps/cli/dist/sotto-<target> plus apps/cli/dist/SHA256SUMS.
 * The Mac app bundles sotto-darwin-arm64 / sotto-darwin-x64 and runs `sotto daemon`.
 * Same source + same Bun version → same bytes: no timestamps or machine paths are embedded beyond what Bun itself adds.
 */
import { mkdir } from "node:fs/promises";
import { join } from "node:path";

const TARGETS = ["darwin-arm64", "darwin-x64", "linux-x64"] as const;
type Target = (typeof TARGETS)[number];

const root = join(import.meta.dir, "..");
const dist = join(root, "dist");
const entry = join(root, "src", "main.ts");

const requested = process.argv.slice(2);
const unknown = requested.filter((t) => !TARGETS.includes(t as Target));
if (unknown.length > 0) {
  console.error(`Unknown target ${unknown.join(", ")}. Choose from: ${TARGETS.join(", ")}.`);
  process.exit(1);
}
const targets = (requested.length > 0 ? requested : TARGETS) as Target[];

await mkdir(dist, { recursive: true });
const sums: string[] = [];
for (const target of targets) {
  const outfile = join(dist, `sotto-${target}`);
  const proc = Bun.spawn(
    [
      "bun",
      "build",
      entry,
      "--compile",
      `--target=bun-${target}`,
      `--outfile=${outfile}`,
      "--minify-syntax",
      "--minify-whitespace",
    ],
    { cwd: root, stdout: "inherit", stderr: "inherit" },
  );
  if ((await proc.exited) !== 0) {
    console.error(`Building sotto-${target} failed (see above).`);
    process.exit(1);
  }
  const bytes = await Bun.file(outfile).bytes();
  const sha = new Bun.CryptoHasher("sha256").update(bytes).digest("hex");
  sums.push(`${sha}  sotto-${target}`);
  console.log(`sotto-${target}  ${(bytes.length / 1024 / 1024).toFixed(1)} MB  ${sha.slice(0, 12)}`);
}
await Bun.write(join(dist, "SHA256SUMS"), `${sums.join("\n")}\n`);
