/**
 * Build standalone `sotto` binaries with `bun build --compile` (the Bun runtime is embedded; no install needed).
 *
 *   bun apps/cli/scripts/build.ts                                   all targets
 *   bun apps/cli/scripts/build.ts darwin-arm64                      one target
 *   bun apps/cli/scripts/build.ts --target bun-darwin-arm64 --outfile <path>   one target, explicit path (CI)
 *
 * Output: apps/cli/dist/sotto-<target> plus apps/cli/dist/SHA256SUMS (or just <path> with --outfile).
 * The Mac app bundles sotto-darwin-arm64 / sotto-darwin-x64 and runs `sotto daemon`.
 * Same source + same Bun version → same bytes: no timestamps or machine paths are embedded beyond what Bun itself adds.
 */
import { mkdir } from "node:fs/promises";
import { dirname, join, resolve } from "node:path";

const TARGETS = ["darwin-arm64", "darwin-x64", "linux-x64"] as const;
type Target = (typeof TARGETS)[number];

const root = join(import.meta.dir, "..");
const dist = join(root, "dist");
const entry = join(root, "src", "main.ts");

const args = process.argv.slice(2);
const flag = (name: string) => {
  const i = args.indexOf(name);
  if (i === -1) return undefined;
  const value = args[i + 1];
  args.splice(i, 2);
  if (!value) fail(`${name} needs a value.`);
  return value;
};
const outfileFlag = flag("--outfile");
const targetFlag = flag("--target")?.replace(/^bun-/, "");
const requested = targetFlag ? [targetFlag, ...args] : args;
const unknown = requested.filter((t) => !TARGETS.includes(t as Target));
if (unknown.length > 0) fail(`Unknown target ${unknown.join(", ")}. Choose from: ${TARGETS.join(", ")}.`);
const targets = (requested.length > 0 ? requested : TARGETS) as Target[];
if (outfileFlag && targets.length !== 1) fail("--outfile needs exactly one --target.");

function fail(message: string): never {
  console.error(message);
  process.exit(1);
}

await mkdir(outfileFlag ? dirname(resolve(outfileFlag)) : dist, { recursive: true });
const sums: string[] = [];
for (const target of targets) {
  const outfile = outfileFlag ? resolve(outfileFlag) : join(dist, `sotto-${target}`);
  const proc = Bun.spawn(
    [
      "bun",
      "build",
      entry,
      "--compile",
      `--target=bun-${target}`,
      `--outfile=${outfile}`,
      // Full minify plus precompiled bytecode: the daemon answers its first request in about half the
      // time (apps/cli/scripts/bench-daemon.ts), for about 3 MB more binary.
      "--minify",
      "--bytecode",
    ],
    { cwd: root, stdout: "inherit", stderr: "inherit" },
  );
  if ((await proc.exited) !== 0) fail(`Building sotto-${target} failed (see above).`);
  const bytes = await Bun.file(outfile).bytes();
  const sha = new Bun.CryptoHasher("sha256").update(bytes).digest("hex");
  sums.push(`${sha}  sotto-${target}`);
  console.log(`sotto-${target}  ${(bytes.length / 1024 / 1024).toFixed(1)} MB  ${sha.slice(0, 12)}`);
}
if (!outfileFlag) await Bun.write(join(dist, "SHA256SUMS"), `${sums.join("\n")}\n`);
