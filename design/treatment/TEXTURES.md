# Textures (v4.1)

Sotto's paintings can carry a texture: an ordered dither to the image's own colours, a halftone, or the image redrawn
in glyphs. This file is the spec for the Metal port (`apps/mac/Shaders/Textures.metal`, `TextureSpec` in SottoKit),
which already holds the three functions; it fixes the numbers, assigns a texture to each slot and defines the motion.

The reference implementation is `design/treatment/textures.js` (the mockups and the motion prototype draw with it);
`treat.py` is the offline one and builds `palettes.json`. All three use the same arithmetic.

## 1. Rules

- **Image slots only.** A texture is drawn inside a photo slot (DIRECTION-v4 §6, SPEC §4.6), clipped to the slot's
  radius, under its hairline. Never on chrome: not the sidebar, cards, buttons, the overlay pill or card, text or
  icons.
- **One texture per slot at rest.** Motion moves between a slot's texture and the painting (or, for agent headers,
  the glyphs). It never stacks two textures at rest.
- **The painting is never lost.** The dither keeps each image's colours (§2.3); the painting itself is one hover away
  on set-up covers and shows raw once a step is done, and onboarding is raw.
- **Theme.** Dither colours come from the image, so they don't change with the theme. Halftone and glyphs draw on
  the slot's surface (`bgRaised` in both modes) so they sit on the card they're in; the glyph ramp reverses on light
  paper.
- **Still is free.** A slot with no motion, or with Reduce Motion on, renders once and has no clock.

## 2. Algorithms

All lengths are in points. Multiply by the backing scale for pixels. The cell grid is anchored at the slot's top-left
corner (after the `object-fit: cover` crop and focal point), so cells don't swim when the window resizes.

### 2.1 Bayer threshold

The 8 × 8 Bayer matrix, row-major; cell (x, y) has threshold `t = (B[y mod 8][x mod 8] + 0.5) / 64`, in (0, 1).

```
 0 32  8 40  2 34 10 42
48 16 56 24 50 18 58 26
12 44  4 36 14 46  6 38
60 28 52 20 62 30 54 22
 3 35 11 43  1 33  9 41
51 19 59 27 49 17 57 25
15 47  7 39 13 45  5 37
63 31 55 23 61 29 53 21
```

### 2.2 Cell colour

The mean of the cell's pixels (a box filter), unpremultiplied, in sRGB 0…1. The shader's four-sample average
(`cellColour`, samples at ¼ and ¾ of the cell) is close enough at these cell sizes; keep it.

### 2.3 Dither

```
push   = (fract(t + drift) − 0.5) × spread        // the same on r, g and b
colour = cellColour + push
out    = the palette colour nearest `colour` (squared distance in sRGB)
```

- **Palette:** the image's own 24 colours, from `palettes.json` (`palette`, hex, dark to light). treat.py builds them:
  a k-means in OKLab on a 160 px wide copy, seeded with the mean of the brightest 1 %, 2 % and 3 % bands (the sun),
  the most chromatic 3 % split into hue sextants (up to five seeds: poppies, sky, sea), and the darkest pixel; the
  other centres by k-means++; 24 Lloyd iterations, the seeds moving only half way each time so they keep their
  extremity. This replaces the 12-colour median cut, which flattened the sun and turned blues brown
  (`palette_compare.jpg`, columns: the painting, the old 12-colour cut at spread 48, then 16, 24 and 32 colours). Run
  `python3 -I design/treatment/treat.py palettes design/images design/treatment/palettes.json` whenever the
  images change; a user's own image (the Images folder override) runs the same k-means in Swift once, on load,
  and caches it by file hash.
- **Spread:** `20 / 255 = 0.0784` (was 48 / 255). With 24 colours the neighbours sit closer, so a light push is
  enough to blend two of them; more reads as a screen over the painting.
- **Cell:** 2 pt for covers, headers and the plan strip (4 px on a 2× display), 3 pt for onboarding.
- **Shader change:** `TextureSpec.maxPalette` 16 → 24 (the loop is 24 iterations per pixel; at most 32 if a future
  image needs it). Pass the palette with `.floatArray` (r, g, b per colour); the shader already reads `count` floats.

### 2.4 Halftone

```
l     = clamp((0.299 r + 0.587 g + 0.114 b − low) / (high − low), 0, 1)   // invert: l = 1 − l
dark  = 1 − l
step  = dark < 0.35 → ring;  < 0.55 → dot 0.55;  < 0.72 → dot 0.8;  else dot 1.0
```

Full radius 0.34 cell; the ring's width is 0.045 cell, at least 1 px; edges antialiased over 1 px (the shader's
`smoothstep`). Ink `accent`, paper `bgRaised`. `low` and `high` are the image's 2nd and 98th luminance percentiles
(`palettes.json`). Cell 9 pt.

### 2.5 Glyphs (ASCII)

- Cells 0.6 cell wide, 1 cell tall; the glyph's font size equals the cell height. Font: **JetBrains Mono Medium**
  (OFL; bundle it for the atlas only, the UI never uses it). Atlas: the 11 glyphs ` .·:-=+*%#@` (darkest first) in
  a row, white on clear, each tile one cell at the backing scale; draw each glyph with its top at 6 % of the cell.
- `v = l^1.4` (stretched as halftone); on light paper `v = 1 − l^1.4`. Glyph index `min(10, floor(v × 11))`; index 0
  (space) draws nothing.
- Colour: the cell's colour with saturation lifted 1.8× about its grey (`grey + (c − grey) × 1.8`, clamped), then
  multiplied by `0.55 + 0.75 v` on dark paper or `0.75` on light paper.
- Paper `bgRaised`, so in dark mode it's the card's own dark and in light mode the card's white.
- Cell 7 pt for the empty state, 6 pt for agent-header hover.

### 2.6 Dissolve

A cell whose **undrifted** threshold `t` is under `dissolve` shows what is underneath instead of the texture: the
painting, or for agent headers the dithered painting (§3). `dissolve` 0 is all texture, 1 none. Because Bayer order is
a uniform spread, the image resolves evenly everywhere, a few cells at a time, never as a wipe.

`dissolve = ease(clamp((elapsed − delay) / duration, 0, 1))` with **ease = cubic ease-out, `1 − (1 − x)³`**
(TextureSpec.dissolve is linear today: apply the curve to its result). Going back (hover ends), run the same curve
from the current value toward 0, with the "out" duration.

### 2.7 Drift

`drift = fract(time / period)`, added to every threshold before `fract` (§2.3). Each cell crosses its colour boundary
at its own moment, so the grain breathes without moving across the image. Used only while listening (§3).

## 3. Slots

| Slot (SPEC §4.6)         | At rest                                | Motion                                                                                                                                                                                | Stills, motion        |
| ------------------------ | -------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------- |
| Set-up cover (96–128)    | dither, 2 pt                           | hover: dissolve to painting 320 ms, out 240 ms; step done: dissolve to painting 600 ms, then raw for good                                                                             | `hover-setup-*`       |
| Agent header (72)        | dither, 2 pt                           | hover: glyphs (6 pt) dissolve in over the dither 420 ms, out 300 ms                                                                                                                   | `hover-agent-ascii-*` |
| Plan strip (56)          | dither, 2 pt                           | none                                                                                                                                                                                  | mockups               |
| Empty History (360 wide) | glyphs, 7 pt                           | on first show: glyphs appear from bare paper in Bayer order, 900 ms                                                                                                                   | `empty-ascii-load-*`  |
| Empty Lexicon (360 wide) | halftone, 9 pt, `accent` on `bgRaised` | none                                                                                                                                                                                  | (treat.py `dots`)     |
| Onboarding (left half)   | raw painting                           | on each step's appear: from a 3 pt dither to the painting, 900 ms after 150 ms                                                                                                        | `dissolve-load-*`     |
| Onboarding, mic test     | raw painting                           | while the test hears you: 3 pt dither, drift period 4 s, spread `0.03 + 0.10 × level` (level 0…1, the meter's own smoothed RMS); in 400 ms, settles back to raw 600 ms after you stop | `drift-listening-*`   |

Files: `design/treatment/stills/<scene>-<n>.png` and `design/treatment/motion/<scene>.mp4` (30 fps, H.264), recorded
from `proto/textures.html` by `NODE_PATH=$(npm root -g) node design/treatment/proto/record.cjs`. The mockups
(`design/app/png/v4/`) show the rest states: `home-*` (covers, card 01 done so raw), `agents-*` (Codex hovered:
glyphs), the plan strip everywhere, `home-empty-*` (glyphs), `onboarding-*` (raw).

**The pill and overlay stay untextured.** Listening is a live moment, but the pill is chrome and carries the
waveform; a texture there would compete with the one thing it must show. The listening texture lives on the mic
test's painting instead, the one image on screen while Sotto listens to a first phrase.

### Agent-header hover in SwiftUI

Two layer effects in order: the dither, then the glyphs with `dissolve = 1 − hover`. The second effect's layer is the
first's output, so cells still under the threshold show the dither and the rest show glyphs:

```swift
image
  .layerEffect(ShaderLibrary.sottoDither(.float(2), .float(20.0 / 255), .floatArray(palette), .float(0), .float(0)),
               maxSampleOffset: .zero)
  .layerEffect(ShaderLibrary.sottoGlyphs(.float(6), .float(low), .float(high), .color(paper), .image(atlas),
                                         .float(11), .float(1 - hover)),
               maxSampleOffset: .zero)
```

(The glyph colour then averages dithered cells, which is within a step of the painting's own colour; that's
intended.) At `hover == 0` skip the second effect entirely.

## 4. Motion, reduced motion and cost

- **Durations:** 240–900 ms; nothing loops except drift, which runs only while the mic test listens.
- **Curve:** cubic ease-out for every dissolve (§2.6). Drift is linear in time.
- **Triggers:** hover = pointer inside the slot's card (not just the image), with a 60 ms intent delay before a
  hover dissolve starts so sweeping the pointer across the grid doesn't flicker covers.
- **Reduce Motion:** no dissolves and no drift. Each change becomes a 150 ms opacity cross-fade between the two still
  states (texture ↔ painting, dither ↔ glyphs). The mic test keeps the raw painting; its meter shows the level.
  Done covers show raw. The empty state shows its glyphs at once.
- **Clocks:** a `TimelineView(.animation)` only while a dissolve runs or the mic test listens, and only while the
  window is visible (TextureSpec.animates / settled already do this). At rest the effect is static, so SwiftUI draws
  it once per layout.
- **Increase Contrast / Reduce Transparency:** no change; textures don't touch text or chrome.

## 5. Mapping to TextureSpec

| TEXTURES.md                    | TextureSpec / shader                                   | Change                                                           |
| ------------------------------ | ------------------------------------------------------ | ---------------------------------------------------------------- |
| cell (pt)                      | `cell`                                                 | presets: dither 2 (3 onboarding), halftone 9, glyphs 7 (6 hover) |
| spread 20/255                  | `spread`                                               | default 48/255 → 20/255                                          |
| per-image palette, 24          | `palette`, `maxPalette`                                | load from palettes.json; 16 → 24                                 |
| low / high per image           | `low`, `high`                                          | load from palettes.json                                          |
| ink `accent`, paper `bgRaised` | `ink`, `paper`                                         | from tokens, per theme                                           |
| dissolve with ease-out         | `Motion.dissolve(duration:delay:)`, `dissolve(after:)` | apply `1 − (1 − x)³`; add a reverse                              |
| drift 4 s, spread from level   | `Motion.drift(period:)`                                | spread becomes live (mic level)                                  |
| slot table (§3)                | `assigned`                                             | fill it                                                          |
