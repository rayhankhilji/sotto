import { expect, test } from "bun:test";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";

const dir = import.meta.dir;
const tokens = JSON.parse(readFileSync(join(dir, "../explorations/v3/tokens-v3.json"), "utf8")) as {
  aura: {
    width: { $value: { value: number } };
    height: { $value: { value: number } };
    maxBytes: { $value: number };
  };
};
const jpgs = readdirSync(dir).filter((f) => f.endsWith(".jpg"));

/** Width and height from a baseline or progressive JPEG's start-of-frame marker. */
function size(buf: Buffer): { w: number; h: number } {
  let i = 2;
  while (i < buf.length) {
    const marker = buf[i + 1] as number;
    const len = buf.readUInt16BE(i + 2);
    if (marker >= 0xc0 && marker <= 0xc2) return { h: buf.readUInt16BE(i + 5), w: buf.readUInt16BE(i + 7) };
    i += 2 + len;
  }
  throw new Error("no SOF marker");
}

test("eight original auras ship", () => {
  expect(jpgs.sort()).toEqual(
    [
      "alpine-meadow",
      "aurora",
      "autumn",
      "dusk-desert",
      "forest-fog",
      "neon-city-haze",
      "salt-flats",
      "sea-at-night",
    ].map((n) => `${n}.jpg`),
  );
});

test("each is a tiny JPEG at the token size, under the byte budget", () => {
  const { width, height, maxBytes } = tokens.aura;
  for (const f of jpgs) {
    const buf = readFileSync(join(dir, f));
    expect(buf[0] === 0xff && buf[1] === 0xd8).toBe(true);
    expect({ f, ...size(buf) }).toEqual({ f, w: width.$value.value, h: height.$value.value });
    expect(buf.length).toBeLessThanOrEqual(maxBytes.$value);
  }
});
