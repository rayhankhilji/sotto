# Sotto images v3: short prompts + our own pass

The v1 photos and v2 "Air" skies didn't land. Their texture had to come from the generator, through long prompts, so
every image came out generic. The fix comes from the user's references: Polished Snow, Anthrogen, Baseten, Pollen and
Context.dev.

**Status (2026-12-16):** the user generated all 21 from the prompts below. The 17 slot images ship as painted, untreated
(`design/images/`): the paintings carry the look on their own, and the dither flattened their colour. hero-air and the
three illos have no slot yet and stay with the user.

**Generate a simple, strong base image. Then run it through our own treatment pass.**

The pass gives the series its look, and gives every image the same look. Prompts stay short: subject, medium, light.
That's it.

## The pass (`design/treatment/treat.py`)

| treatment          | what it does                                                                               | reads like              |
| ------------------ | ------------------------------------------------------------------------------------------ | ----------------------- |
| **pixel painting** | ordered Bayer dither on a coarse pixel grid, 10–12 colours from the image (or our palette) | Polished Snow           |
| **dot matrix**     | grid of circles: full dots in the dark areas, rings in the light; one ink on one paper     | Context.dev             |
| ascii              | the image redrawn in monospace characters, tinted                                          | terminal art, for later |

- Cells are sized per slot, so every image shares the same pixel size on screen. On screen a cell is 1.5–3 pt.
- The output is a palette PNG: 2–15 KB per slot image, under 0.5 MB for the whole set.
- Comparison sheet: `design/treatment/options.jpg`. It shows the pass applied to the user's v1 photos and Air skies.
- **Finding:** high-contrast bases with one clear subject dither beautifully; pastel, low-contrast skies turn to mush.
  So the v1 photos already work with the pass. New images are optional.

## How to prompt (if we want new bases)

**Rules**

- 8–15 words.
- One subject, one medium, one light.
- Ask for contrast and a clear silhouette.
- Never ask for grain, dither, halftone or noise; the pass adds those. Ask for a clean image.

**Words that work**

| slot                         | words                                                                                                        |
| ---------------------------- | ------------------------------------------------------------------------------------------------------------ |
| medium                       | `impressionist oil painting`, `plein air`, `visible brushstrokes`, `gouache`, `classical landscape painting` |
| light                        | `golden hour`, `low sun`, `blue hour`, `strong shadows`, `high contrast`                                     |
| composition                  | `single subject`, `clear silhouette`, `wide`, `centred`, `lots of sky`                                       |
| avoid                        | `photo`, `photorealistic`, `HDR`, `text`, `people`                                                           |
| only if not running our pass | `ordered dither`, `pixel art`, `1-bit`, `ASCII art`, `halftone dots`, `risograph`                            |

**Template:** `impressionist oil painting, [subject], [light], high contrast, clear silhouette`

## Prompts (21, same file names and slots as before)

| file                    | ratio | prompt                                                                                                 |
| ----------------------- | ----- | ------------------------------------------------------------------------------------------------------ |
| hero-air                | 21:9  | impressionist oil painting, cypress trees on a coastal cliff above the sea, golden hour, high contrast |
| onboard-1-welcome       | 3:4   | impressionist oil painting, a lone olive tree on a hill, low sun, clear silhouette                     |
| onboard-2-microphone    | 3:4   | impressionist oil painting, a lighthouse on rocks, blue hour, strong shadows                           |
| onboard-3-accessibility | 3:4   | impressionist oil painting, a white chapel with a blue dome on a cliff, bright noon, high contrast     |
| onboard-4-dictation     | 3:4   | impressionist oil painting, a narrow stone stairway down to the sea, golden hour                       |
| onboard-5-ready         | 3:4   | impressionist oil painting, a sailboat on a calm bay, low sun, clear silhouette                        |
| setup-1-first-prompt    | 16:9  | impressionist oil painting, an open window onto the sea, morning light, high contrast                  |
| setup-2-model           | 16:9  | impressionist oil painting, three cypress trees in a wheat field, golden hour                          |
| setup-3-github          | 16:9  | impressionist oil painting, a stone bridge over a river, strong shadows                                |
| setup-4-default-agent   | 16:9  | impressionist oil painting, a single red poppy field under a big sky, low sun                          |
| agent-claude-code       | 21:9  | impressionist oil painting, terracotta hills and farmhouse at sunset, warm, high contrast              |
| agent-codex             | 21:9  | impressionist oil painting, mint green sea along white cliffs, bright light                            |
| agent-cursor            | 21:9  | impressionist oil painting, snowy mountain range, silver light, strong shadows                         |
| agent-gemini            | 21:9  | impressionist oil painting, lavender field with a blue-violet sky, golden hour                         |
| agent-other             | 21:9  | impressionist oil painting, rolling green hills with a winding road, clear light                       |
| plan                    | 21:9  | impressionist oil painting, a calm sea horizon at dusk, one band of red light                          |
| empty-history           | 16:9  | impressionist oil painting, an empty beach at dawn, soft light, lots of sky                            |
| empty-lexicon           | 16:9  | impressionist oil painting, an empty library reading table by a window, soft light                     |
| illo-privacy            | 4:3   | isometric line drawing, a closed padlock on a stack of thin plates, light grey on white                |
| illo-microphone         | 4:3   | isometric line drawing, a small microphone capsule with rings around it, light grey on white           |
| illo-accessibility      | 4:3   | isometric line drawing, two windows with a dotted path between them, light grey on white               |

The three illustrations skip the pixel-painting pass. They can take the dot-matrix pass, or stay as line art.

## Earlier briefs

- `design/explorations/IMAGES-v1-long-exposure.md`: v1, the photos, which are now the best bases for the pass.
- `design/explorations/IMAGES-v2-air.md`: v2, the Air skies.
