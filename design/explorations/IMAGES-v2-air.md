# Sotto image series v2: "Air"

This replaces the v1 "Long exposure" photos (`design/explorations/IMAGES-v1-long-exposure.md`), which the user
rejected ("just dont work at all"). The new reference is aside.com.

## 1. What aside.com does (reverse-engineered)

I captured aside.com and its 14 pages and pulled every image (106 files). Their art style has six ingredients. A
photo of a real place has none of them, which is why v1 didn't work.

1. **Painted, not photographed.** Their skies are airbrushed illustrations: soft volumetric clouds, no ground, no
   real place, no camera. The image is a mood, not a scene.
2. **Print texture over everything.** Fine stochastic stipple grain, risograph-style dither, and gradients that break
   into tiny dots at their edges. It reads as printed paper, not a render.
3. **Halftone dot grids.** A regular grid of small dots fades in from one corner or edge, like a screen-print or a
   dot-matrix. It is a graphic overlay on top of the painting.
4. **One narrow palette across the whole site.** Their palette is cerulean and sky blue, cloud white, and pastel
   peach, blush and lavender. Every image uses only these colours, so the site feels designed rather than collected.
5. **High-key and airy.** Bright, low contrast, lots of empty sky, with one dense area of colour per frame. Light,
   never moody.
6. **Graphic accents.** A single thin light streak, like a contrail or a scratch of light, crosses some images. It
   gives motion and a focal line.

Elsewhere on the site:

- **3D plush or glossy objects:** fuzzy felt mascots and glossy extruded app icons in perspective.
- **Black-and-white halftone portraits.**
- **Pale isometric wireframe line art** for technical topics such as security.

**Type:** Timeless Sans Grotesk (a proprietary face from timeless.co).

- Display at 44–64 px, weight 470–500, tracked −2 to −4%.
- Ink is a navy-black (#08182C), not pure black.

### Sotto's version: the same craft, our own idea

Sotto turns loose speech into one precise prompt. Speech travels through **air**. So our series is **loose, soft
clouds (the ramble) crossed by one clean, precise line of light (the prompt)**.

- The line is in every image.
- It is always thin, always straight or gently curved, and it always resolves to a point.
- That line is the brand idea drawn in every frame. aside only uses it occasionally.

To stay clearly our own:

- No mascots.
- No 3D app icons. We use real installed app icons, not AI renders of other companies' logos.
- No portraits.
- No copying of any aside asset.

## 2. Palette

### Image palette (every image uses only these)

| name     | hex       | role                                  |
| -------- | --------- | ------------------------------------- |
| Cerulean | `#2F8CF0` | the dense colour mass, the brand blue |
| Sky      | `#9AD6FF` | mid sky                               |
| Cloud    | `#F7FAFF` | highlights, empty sky                 |
| Peach    | `#FFD8C2` | warm cloud light                      |
| Blush    | `#F5B9CB` | warm shadow in clouds                 |
| Lavender | `#C8C2F4` | cool shadow in clouds                 |
| Cream    | `#FFF1DA` | sun-side haze                         |
| Mint     | `#BDEFE0` | only for the Codex card               |

### Brand UI colours

These colours are taken from the images. They update DIRECTION-v4 §1–2: the structure and measures stay; the accent
and ink change.

| token                                                | light     | dark      |
| ---------------------------------------------------- | --------- | --------- |
| ink (text)                                           | `#0B1A2B` | `#F5F5F5` |
| ink secondary                                        | `#5A6472` | `#9E9E9E` |
| page                                                 | `#FFFFFF` | `#0F0F0F` |
| panel                                                | `#F4F5F7` | `#141414` |
| line                                                 | `#E3E6EA` | `#2A2A2A` |
| accent (Cerulean 600, carries white text at ≥ 4.5:1) | `#1767E6` | `#3B82F6` |

The images stay the same in both modes. In dark mode they read as bright windows into the sky, which is the point.

## 3. Font

- **In the app:** SF Pro stays (it's native, and it's what the reference window uses).
- **Brand, wordmark, website and onboarding titles:** a grotesk display face with aside's tracking (−3% at 40+ pt).

| option                         | licence        | note                                                                  |
| ------------------------------ | -------------- | --------------------------------------------------------------------- |
| **Host Grotesk** (recommended) | OFL, free      | Warm, slightly squarish grotesk. Closest free match to Timeless Sans. |
| Söhne (Klim)                   | paid           | The premium choice. Very refined.                                     |
| Timeless Sans Grotesk          | paid, ask them | aside's own face. Only with a licence from timeless.co.               |

Design will render a specimen of all three next to aside's headline before anything ships.

## 4. How to generate

- **Use any image generator.** Midjourney v7 is best for this painterly, textured look; add `--ar <ratio> --style raw`.
  GPT Image and Flux also work. Set the ratio from the table, or in your tool's settings.
- **Size and format.** Use the largest size the tool offers and save as PNG.
- **Don't edit them.** Don't crop, blur or upscale; I fit each one to its slot.
- **Naming.** Use the exact file names below and put them in one Drive folder, as before.
- **Variants.** Send up to 3 per prompt (`-a`, `-b`, `-c`) if you can't choose.
- **Reject any image that has:**
  - a photo look or a real landscape
  - land or a horizon with ground
  - text, logos or a watermark
  - more than one light streak
  - colours outside the palette, or a muddy, grey or dark mood

### Shared style block (already included at the end of every sky prompt below)

> Dreamy airbrushed sky illustration with soft volumetric clouds, painted, not photographed. Fine stochastic stipple
> grain and subtle risograph-style dithering over the whole image; gradients break into tiny dots at their edges; a
> faint regular grid of small halftone dots fades in from one corner. Bright, airy, high-key light, low contrast,
> lots of empty sky. Strict pastel palette of cerulean blue, pale sky blue, cloud white, soft peach, blush pink and
> lavender. One single thin, precise line of white light crosses the clouds and resolves to a point. Editorial tech-
> brand aesthetic with print texture. No photorealism, no ground, no land, no horizon, no people, no animals, no
> buildings, no text, no logos, no watermark, no border, no lens flare, no vignette.

## 5. The prompts

### Hero (1), 21:9

Use: the website hero band and the onboarding welcome background.

**hero-air**: A wide panorama of soft cerulean and white cumulus clouds drifting from the left, with warm peach
light on their undersides; the right third is open pale sky. The single line of light enters low on the left and
rises gently to a point in the upper right. Dreamy airbrushed sky illustration with soft volumetric clouds, painted,
not photographed. Fine stochastic stipple grain and subtle risograph-style dithering over the whole image; gradients
break into tiny dots at their edges; a faint regular grid of small halftone dots fades in from one corner. Bright,
airy, high-key light, low contrast, lots of empty sky. Strict pastel palette of cerulean blue, pale sky blue, cloud
white, soft peach, blush pink and lavender. One single thin, precise line of white light crosses the clouds and
resolves to a point. Editorial tech-brand aesthetic with print texture. No photorealism, no ground, no land, no
horizon, no people, no animals, no buildings, no text, no logos, no watermark, no border, no lens flare, no vignette.

### Onboarding (5), 3:4 portrait

**onboard-1-welcome**: A tall column of pale sky with one large soft cloud mass at the bottom, glowing peach and
cream at its top edge like first light; the line of light rises vertically from the cloud to a point near the top.
Dreamy airbrushed sky illustration with soft volumetric clouds, painted, not photographed. Fine stochastic stipple
grain and subtle risograph-style dithering over the whole image; gradients break into tiny dots at their edges; a
faint regular grid of small halftone dots fades in from one corner. Bright, airy, high-key light, low contrast, lots
of empty sky. Strict pastel palette of cerulean blue, pale sky blue, cloud white, soft peach, blush pink and lavender.
One single thin, precise line of white light crosses the clouds and resolves to a point. Editorial tech-brand
aesthetic with print texture. No photorealism, no ground, no land, no horizon, no people, no animals, no buildings, no
text, no logos, no watermark, no border, no lens flare, no vignette.

**onboard-2-microphone**: Concentric soft ripples spreading through a thin layer of cloud, as if a voice had
disturbed the air from the centre, in sky blue and cloud white with lavender in the troughs; the line of light passes
through the centre of the ripples. Dreamy airbrushed sky illustration with soft volumetric clouds, painted, not
photographed. Fine stochastic stipple grain and subtle risograph-style dithering over the whole image; gradients
break into tiny dots at their edges; a faint regular grid of small halftone dots fades in from one corner. Bright,
airy, high-key light, low contrast, lots of empty sky. Strict pastel palette of cerulean blue, pale sky blue, cloud
white, soft peach, blush pink and lavender. One single thin, precise line of white light crosses the clouds and
resolves to a point. Editorial tech-brand aesthetic with print texture. No photorealism, no ground, no land, no
horizon, no people, no animals, no buildings, no text, no logos, no watermark, no border, no lens flare, no vignette.

**onboard-3-accessibility**: One dense, rich cerulean cloud in the middle of a pale sky, its edges dissolving into
stipple dots, with blush pink catching its upper edge; the line of light arcs around it and lands on a point to its
right. Dreamy airbrushed sky illustration with soft volumetric clouds, painted, not photographed. Fine stochastic
stipple grain and subtle risograph-style dithering over the whole image; gradients break into tiny dots at their
edges; a faint regular grid of small halftone dots fades in from one corner. Bright, airy, high-key light, low
contrast, lots of empty sky. Strict pastel palette of cerulean blue, pale sky blue, cloud white, soft peach, blush
pink and lavender. One single thin, precise line of white light crosses the clouds and resolves to a point. Editorial
tech-brand aesthetic with print texture. No photorealism, no ground, no land, no horizon, no people, no animals, no
buildings, no text, no logos, no watermark, no border, no lens flare, no vignette.

**onboard-4-dictation**: Long, loose strands of wispy cirrus cloud streaming diagonally upward in lavender and sky
blue, gradually combing themselves into parallel lines near the top, where the line of light runs straight. Dreamy
airbrushed sky illustration with soft volumetric clouds, painted, not photographed. Fine stochastic stipple grain and
subtle risograph-style dithering over the whole image; gradients break into tiny dots at their edges; a faint regular
grid of small halftone dots fades in from one corner. Bright, airy, high-key light, low contrast, lots of empty sky.
Strict pastel palette of cerulean blue, pale sky blue, cloud white, soft peach, blush pink and lavender. One single
thin, precise line of white light crosses the clouds and resolves to a point. Editorial tech-brand aesthetic with
print texture. No photorealism, no ground, no land, no horizon, no people, no animals, no buildings, no text, no
logos, no watermark, no border, no lens flare, no vignette.

**onboard-5-ready**: A clear pale sky above a soft bank of peach and cream clouds at the bottom edge; the line of
light rises from the clouds and ends in a small bright point high in open sky, nothing else around it. Dreamy
airbrushed sky illustration with soft volumetric clouds, painted, not photographed. Fine stochastic stipple grain and
subtle risograph-style dithering over the whole image; gradients break into tiny dots at their edges; a faint regular
grid of small halftone dots fades in from one corner. Bright, airy, high-key light, low contrast, lots of empty sky.
Strict pastel palette of cerulean blue, pale sky blue, cloud white, soft peach, blush pink and lavender. One single
thin, precise line of white light crosses the clouds and resolves to a point. Editorial tech-brand aesthetic with
print texture. No photorealism, no ground, no land, no horizon, no people, no animals, no buildings, no text, no
logos, no watermark, no border, no lens flare, no vignette.

### Set-up cards (4), 16:9

**setup-1-first-prompt**: A puff of soft white cloud on the left like a breath, drifting into open sky blue, with the
line of light leaving it and running right to a point. Dreamy airbrushed sky illustration with soft volumetric
clouds, painted, not photographed. Fine stochastic stipple grain and subtle risograph-style dithering over the whole
image; gradients break into tiny dots at their edges; a faint regular grid of small halftone dots fades in from one
corner. Bright, airy, high-key light, low contrast, lots of empty sky. Strict pastel palette of cerulean blue, pale
sky blue, cloud white, soft peach, blush pink and lavender. One single thin, precise line of white light crosses the
clouds and resolves to a point. Editorial tech-brand aesthetic with print texture. No photorealism, no ground, no
land, no horizon, no people, no animals, no buildings, no text, no logos, no watermark, no border, no lens flare, no
vignette.

**setup-2-model**: Three soft cloud masses of different sizes floating in a row, in lavender, cerulean and peach,
with the line of light connecting them like a thread. Dreamy airbrushed sky illustration with soft volumetric clouds,
painted, not photographed. Fine stochastic stipple grain and subtle risograph-style dithering over the whole image;
gradients break into tiny dots at their edges; a faint regular grid of small halftone dots fades in from one corner.
Bright, airy, high-key light, low contrast, lots of empty sky. Strict pastel palette of cerulean blue, pale sky blue,
cloud white, soft peach, blush pink and lavender. One single thin, precise line of white light crosses the clouds and
resolves to a point. Editorial tech-brand aesthetic with print texture. No photorealism, no ground, no land, no
horizon, no people, no animals, no buildings, no text, no logos, no watermark, no border, no lens flare, no vignette.

**setup-3-github**: A deep cerulean cloud bank filling the lower half with crisp white tops, a pale sky above, and the
line of light branching once into two short lines, like a fork, before ending in two points. Dreamy airbrushed sky
illustration with soft volumetric clouds, painted, not photographed. Fine stochastic stipple grain and subtle
risograph-style dithering over the whole image; gradients break into tiny dots at their edges; a faint regular grid of
small halftone dots fades in from one corner. Bright, airy, high-key light, low contrast, lots of empty sky. Strict
pastel palette of cerulean blue, pale sky blue, cloud white, soft peach, blush pink and lavender. One single thin,
precise line of white light crosses the clouds and resolves to a point. Editorial tech-brand aesthetic with print
texture. No photorealism, no ground, no land, no horizon, no people, no animals, no buildings, no text, no logos, no
watermark, no border, no lens flare, no vignette.

**setup-4-default-agent**: A warm sky of peach and blush clouds with one rounded cloud slightly brighter than the
rest, as if chosen; the line of light lands precisely on it. Dreamy airbrushed sky illustration with soft volumetric
clouds, painted, not photographed. Fine stochastic stipple grain and subtle risograph-style dithering over the whole
image; gradients break into tiny dots at their edges; a faint regular grid of small halftone dots fades in from one
corner. Bright, airy, high-key light, low contrast, lots of empty sky. Strict pastel palette of cerulean blue, pale
sky blue, cloud white, soft peach, blush pink and lavender. One single thin, precise line of white light crosses the
clouds and resolves to a point. Editorial tech-brand aesthetic with print texture. No photorealism, no ground, no
land, no horizon, no people, no animals, no buildings, no text, no logos, no watermark, no border, no lens flare, no
vignette.

### Agent cards (5), 21:9

Each agent card is colour-matched to its agent, within the palette.

**agent-claude-code**: A long band of warm peach and soft coral clouds across a cream sky, with the line of light
running through it. Dreamy airbrushed sky illustration with soft volumetric clouds, painted, not photographed. Fine
stochastic stipple grain and subtle risograph-style dithering over the whole image; gradients break into tiny dots at
their edges; a faint regular grid of small halftone dots fades in from one corner. Bright, airy, high-key light, low
contrast, lots of empty sky. Strict pastel palette of soft coral, peach, cream, cloud white and a little blush. One
single thin, precise line of white light crosses the clouds and resolves to a point. Editorial tech-brand aesthetic
with print texture. No photorealism, no ground, no land, no horizon, no people, no animals, no buildings, no text, no
logos, no watermark, no border, no lens flare, no vignette.

**agent-codex**: A long band of pale mint and aqua clouds across a white sky with sky blue shadows, with the line of
light running through it. Dreamy airbrushed sky illustration with soft volumetric clouds, painted, not photographed.
Fine stochastic stipple grain and subtle risograph-style dithering over the whole image; gradients break into tiny
dots at their edges; a faint regular grid of small halftone dots fades in from one corner. Bright, airy, high-key
light, low contrast, lots of empty sky. Strict pastel palette of pale mint, aqua, pale sky blue and cloud white. One
single thin, precise line of white light crosses the clouds and resolves to a point. Editorial tech-brand aesthetic
with print texture. No photorealism, no ground, no land, no horizon, no people, no animals, no buildings, no text, no
logos, no watermark, no border, no lens flare, no vignette.

**agent-cursor**: A long band of silvery cloud-white and cool lavender-grey clouds across a pale sky, almost
monochrome, with the line of light running through it. Dreamy airbrushed sky illustration with soft volumetric
clouds, painted, not photographed. Fine stochastic stipple grain and subtle risograph-style dithering over the whole
image; gradients break into tiny dots at their edges; a faint regular grid of small halftone dots fades in from one
corner. Bright, airy, high-key light, low contrast, lots of empty sky. Strict pastel palette of silver-white, pale
lavender-grey and the palest sky blue. One single thin, precise line of white light crosses the clouds and resolves
to a point. Editorial tech-brand aesthetic with print texture. No photorealism, no ground, no land, no horizon, no
people, no animals, no buildings, no text, no logos, no watermark, no border, no lens flare, no vignette.

**agent-gemini**: A long band of blue-violet and lavender clouds across a sky-blue sky, with the line of light running
through it. Dreamy airbrushed sky illustration with soft volumetric clouds, painted, not photographed. Fine
stochastic stipple grain and subtle risograph-style dithering over the whole image; gradients break into tiny dots at
their edges; a faint regular grid of small halftone dots fades in from one corner. Bright, airy, high-key light, low
contrast, lots of empty sky. Strict pastel palette of soft blue-violet, lavender, pale sky blue and cloud white. One
single thin, precise line of white light crosses the clouds and resolves to a point. Editorial tech-brand aesthetic
with print texture. No photorealism, no ground, no land, no horizon, no people, no animals, no buildings, no text, no
logos, no watermark, no border, no lens flare, no vignette.

**agent-other**: A long band of soft cerulean and white clouds across a pale sky, the house look, with the line of
light running through it. Dreamy airbrushed sky illustration with soft volumetric clouds, painted, not photographed.
Fine stochastic stipple grain and subtle risograph-style dithering over the whole image; gradients break into tiny
dots at their edges; a faint regular grid of small halftone dots fades in from one corner. Bright, airy, high-key
light, low contrast, lots of empty sky. Strict pastel palette of cerulean blue, pale sky blue, cloud white, soft
peach, blush pink and lavender. One single thin, precise line of white light crosses the clouds and resolves to a
point. Editorial tech-brand aesthetic with print texture. No photorealism, no ground, no land, no horizon, no people,
no animals, no buildings, no text, no logos, no watermark, no border, no lens flare, no vignette.

### Plan card (1), 21:9

**plan**: A thin strip of dense cerulean cloud along the bottom with blush light on top and open pale sky above, with
the line of light running flat along the cloud tops like a progress bar. Dreamy airbrushed sky illustration with soft
volumetric clouds, painted, not photographed. Fine stochastic stipple grain and subtle risograph-style dithering over
the whole image; gradients break into tiny dots at their edges; a faint regular grid of small halftone dots fades in
from one corner. Bright, airy, high-key light, low contrast, lots of empty sky. Strict pastel palette of cerulean
blue, pale sky blue, cloud white, soft peach, blush pink and lavender. One single thin, precise line of white light
crosses the clouds and resolves to a point. Editorial tech-brand aesthetic with print texture. No photorealism, no
ground, no land, no horizon, no people, no animals, no buildings, no text, no logos, no watermark, no border, no lens
flare, no vignette.

### Empty states (2), 16:9

**empty-history**: An almost empty pale sky with only a few tiny wisps of white cloud and the halftone dot grid more
visible than usual; the line of light is short and waiting at the centre, ending in a point. Dreamy airbrushed sky
illustration with soft volumetric clouds, painted, not photographed. Fine stochastic stipple grain and subtle
risograph-style dithering over the whole image; gradients break into tiny dots at their edges; a faint regular grid of
small halftone dots fades in from one corner. Bright, airy, high-key light, low contrast, lots of empty sky. Strict
pastel palette of cerulean blue, pale sky blue, cloud white, soft peach, blush pink and lavender. One single thin,
precise line of white light crosses the clouds and resolves to a point. Editorial tech-brand aesthetic with print
texture. No photorealism, no ground, no land, no horizon, no people, no animals, no buildings, no text, no logos, no
watermark, no border, no lens flare, no vignette.

**empty-lexicon**: A pale lavender sky scattered with many small, separate puffs of cloud, like words not yet
arranged, with the line of light passing beside them. Dreamy airbrushed sky illustration with soft volumetric clouds,
painted, not photographed. Fine stochastic stipple grain and subtle risograph-style dithering over the whole image;
gradients break into tiny dots at their edges; a faint regular grid of small halftone dots fades in from one corner.
Bright, airy, high-key light, low contrast, lots of empty sky. Strict pastel palette of cerulean blue, pale sky blue,
cloud white, soft peach, blush pink and lavender. One single thin, precise line of white light crosses the clouds and
resolves to a point. Editorial tech-brand aesthetic with print texture. No photorealism, no ground, no land, no
horizon, no people, no animals, no buildings, no text, no logos, no watermark, no border, no lens flare, no vignette.

### Technical illustrations (3), 4:3, a different style

These are for Settings → Context & privacy and the two permission steps. aside uses pale isometric line art for
technical topics. These use their own style block, which is already included in each prompt.

**illo-privacy**: Isometric technical line illustration: a stack of three thin translucent square planes floating
above one another, the top one holding a small rounded-square chip; short dotted connectors between the planes, one
of them stopping at a closed boundary line. Thin 1 px light grey lines on a very light grey background, one small
accent element in cerulean blue, a soft faint shadow beneath, a faint halftone dot texture in the shadow, generous
empty margins, minimal and precise. No text, no logos, no people, no photorealism, no gradients except the shadow.

**illo-microphone**: Isometric technical line illustration: a small rounded capsule standing upright on a thin square
plate, with three concentric dotted rings spreading out flat on the plate around it. Thin 1 px light grey lines on a
very light grey background, one small accent element in cerulean blue, a soft faint shadow beneath, a faint halftone
dot texture in the shadow, generous empty margins, minimal and precise. No text, no logos, no people, no
photorealism, no gradients except the shadow.

**illo-accessibility**: Isometric technical line illustration: two floating window outlines side by side, one slightly
behind the other, with a short dotted path carrying a tiny cerulean square from the first window into a text cursor
in the second. Thin 1 px light grey lines on a very light grey background, one small accent element in cerulean blue,
a soft faint shadow beneath, a faint halftone dot texture in the shadow, generous empty margins, minimal and precise.
No text, no logos, no people, no photorealism, no gradients except the shadow.

## 6. Where they go (the app slots stay the same)

| files     | count | ratio | slot                                          |
| --------- | ----- | ----- | --------------------------------------------- |
| hero-air  | 1     | 21:9  | onboarding welcome background, website hero   |
| onboard-* | 5     | 3:4   | left half of each onboarding step             |
| setup-*   | 4     | 16:9  | set-up card covers                            |
| agent-*   | 5     | 21:9  | agent card header strips                      |
| plan      | 1     | 21:9  | plan card strip                               |
| empty-*   | 2     | 16:9  | empty History and Lexicon                     |
| illo-*    | 3     | 4:3   | privacy settings, mic and accessibility steps |

That's 21 images. The file names match v1 where the slot is the same, so the new images drop straight in.
