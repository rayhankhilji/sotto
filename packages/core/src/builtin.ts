import threeD from "../../../lexicons/3d.json" with { type: "json" };
import audio from "../../../lexicons/audio.json" with { type: "json" };
import backend from "../../../lexicons/backend.json" with { type: "json" };
import dataviz from "../../../lexicons/dataviz.json" with { type: "json" };
import graphics from "../../../lexicons/graphics.json" with { type: "json" };
import mobile from "../../../lexicons/mobile.json" with { type: "json" };
import motion from "../../../lexicons/motion.json" with { type: "json" };
import web from "../../../lexicons/web.json" with { type: "json" };
import { type Lexicon, validateLexicon } from "./lexicon.ts";

/**
 * The lexicons that ship with Sotto, imported statically so a compiled binary carries them.
 * Validated once, on first use.
 */
const RAW: Record<string, unknown> = { graphics, web, audio, "3d": threeD, motion, dataviz, backend, mobile };

let cached: Lexicon[] | undefined;

export function builtinLexicons(): Lexicon[] {
  cached ??= Object.entries(RAW).map(([name, value]) => validateLexicon(value, `lexicons/${name}.json`));
  return cached;
}
