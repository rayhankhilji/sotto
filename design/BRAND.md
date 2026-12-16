# Sotto brand (v4 "Measured")

How Sotto looks and speaks. The binding spec is `DIRECTION-v4.md`, and the image series is `IMAGES.md` (v2,
"Air"). Tokens live in `tokens.json`: `bun design/build.ts` turns them into CSS for the mockups and Swift for the
app. If this file and the tokens disagree, the tokens win and this file gets fixed. The v3 brand ("Point":
graphite, yellow, the Settle mark) is in `explorations/v3/BRAND-v3.md`.

**Essence.** Your intent, in a specialist's precision. _Sotto voce_ is a musical direction: play it under your
breath. You say it loosely; Sotto turns it into the exact prompt a specialist would give.

**Line.** Say it loosely. Send it precisely.

## The mark: the ghost

![logo sheet](logo/sheet.png)

**The ghost** is Breath's comma with two eyes cut through the disc. The user asked for it: "make the comma a ghost
by adding 2 holes as eyes". The plain comma could read as punctuation, and its lockup as ", sotto". The eyes turn
the disc into a head and the tail into the ghost's trailing wisp: friendly, a little playful, and still one solid
silhouette. No mouth, no outline. `logo/sheet.png` sets the ghost beside the plain comma at every size, in the menu
bar, as the app icon and in the lockup. The comma underneath is unchanged:

A comma, built from three circles: a disc and two arcs that leave it on tangents and close to a point. In written
music the comma is the **breath mark**, the pause a player takes, so it sits with "sotto voce". In the product it
is the moment you stop rambling and Sotto writes, and it's the punctuation Sotto adds when it turns speech into
sentences. Six directions were drawn and compared on one sheet (`logo/sheet.png`):

| direction  | idea                                    | verdict                                                                                                                  |
| ---------- | --------------------------------------- | ------------------------------------------------------------------------------------------------------------------------ |
| **Breath** | comma, music's breath mark              | **Chosen**, then given eyes (the ghost). One silhouette, 7 nodes, a single dark shape at 16 px.                          |
| Fermata    | the musical hold over a point           | Runner-up: "hold the key". At 16 px it's a small dome, half as tall as it is wide, and the point inside reads as an eye. |
| Monogram   | an s from two rings sharing a spine     | Well built, but a letter: every other s logo is one too.                                                                 |
| Aside      | speech bubble with a text caret cut out | Reads as a "D" once the caret is parallel to the flat side.                                                              |
| Sotto voce | a bracket turned toward a point         | A moon and a star at small sizes.                                                                                        |
| Prompt     | chevron and cursor                      | Accurate for agents, but it's the generic terminal icon.                                                                 |

**Construction** (`logo/source/geometry.py`, skia-pathops booleans, no strokes): disc D r 6.2 at (12, 8.6) on a
24 grid is the module. The outer edge is circle A, on D's horizontal axis, tangent to D at its rightmost point and
passing through the tip T (8, 22). The inner edge is circle B through T, touching D from outside, so the inside of
the tail runs out of the disc concave, then turns convex into the hook.

**Eyes** (`geometry.ghost`): two upright ovals cut out with a boolean difference, so they are true counters. In
units of D's radius: width 0.26, height 1.7 × the width, gap 1.1 × the width. The pair sits 0.16 r above D's centre
and 0.12 r toward the hook, so the ghost looks the way its wisp curls. 17 nodes in all.

**Optical corrections.**

- A small cut for 16 and 32 px and the menu bar. B moves out, so the tail holds a pixel before it tapers. The tail
  ends a unit shorter, at (8.3, 21), so it doesn't crowd the eyes. The eyes are capsules snapped to the 16 pt
  template's pixels: 2 px wide, 3 px tall, 1 px apart.
- The small app icon (16 and 32 px) draws the mark at 62% of the body height, not 50%, so the eyes stay open.
- The lockup is balanced as an icon beside a word (v4.1): the mark's ink top sits on the t's top, its tail ends
  0.25 x-height under the baseline, and its ink is 0.3 x-height from the s. Small lockups (the sidebar, under about
  24 pt tall) use the small cut on the same disc, so the eyes stay open.
- In the app icon the mark rides 1.5% above centre, because the weight is in the disc.

**Wordmark.** Lowercase "sotto" in Host Grotesk SemiBold (OFL), outlined and tuned: optical spacing, and the
double t pulled together until the crossbars meet, then joined into one bar. Inter Display SemiBold was the
other candidate; Host's squared rounds give the word more character at the same weight. Never set the wordmark
as live text; use the files.

**Files.** `logo/mark-*.svg` (accent, on-dark, on-light, mono-black, mono-white), `logo/lockup-*.svg`,
`logo/wordmark-*.svg`, `icon/icon-1024.png` and `icon/Sotto.iconset` (pre-macOS 26), `icon/Sotto.icon` (Icon
Composer), and `icon/menubar/SottoTemplate*.png` (template image: one ink, AppKit tints it). All of them come from
`python3 -I design/logo/source/make.py`, then `node design/icon/make-icon.cjs`. The app's
`Logo.generated.swift` comes from `apps/mac/scripts/make-logo.py`.

**Use.**

- Mono in product chrome: the sidebar lockup takes the text colour.
- Cerulean on light marketing surfaces.
- White on Cerulean for the app icon.
- Clear space is the disc's radius on every side.
- Don't outline it, rotate it, add a gradient or a glow, or put it in a speech bubble.

## Colour: Cerulean

| role            | light     | dark      |
| --------------- | --------- | --------- |
| accent          | `#1767E6` | `#2B72E5` |
| ink             | `#0B1A2B` | `#F5F5F5` |
| ink secondary   | `#5A6472` | `#9E9E9E` |
| window (bgBase) | `#F4F5F7` | `#0F0F0F` |
| panel (bgPanel) | `#FFFFFF` | `#141414` |
| line            | `#E3E6EA` | `#2A2A2A` |

Cerulean comes from the Air image series (`IMAGES.md` §2): it's the dense colour in every sky, so the window and
the pictures share one blue. It carries white text at 5.1:1 (light) and 4.53:1 (dark).

- **Dark-mode Cerulean** is Air's `#3B82F6` darkened 0.049 in OKLCH lightness, with the same hue and chroma.
  `#3B82F6` gives white text only 3.68:1.
- **Light mode** takes Air's navy-black ink and cool greys. **Dark mode** stays v4's neutral greys, which keep
  the reference's measured steps.
- **Distinct from the neighbours.** Willow's purple is `#4F3A97` (hue 254°, a different hue family) and
  Claude's terracotta is warm; Cerulean sits at 217°, brighter and greener than both.
- **Why not the v4 candidates.** The ultramarine `#3451E6` was provisional, and Air settles it. Deep green read
  as "success" or a terminal. Signal red read as an error and sat next to Claude's orange.

The accent is rare: the primary button, focus, selection, the lock and the added-term underline. Never as a
gradient, a glow or a tint over images.

## Type

- **App UI:** SF Pro Text below 20 pt and SF Pro Display from 20 pt, as in v4 §5.
- **Brand display** (the wordmark, the website, onboarding titles): Host Grotesk, tracked −3% at 40 pt and up.
  Specimen: `fonts/specimen.png`.
- **Code:** SF Mono. Spline Sans Mono stands in for it in the mockups.

## Voice

Sotto talks like a good collaborator who happens to be a specialist: brief, concrete, never showing off. It is
quieter than you. It never claims to understand you; it shows that it did.

1. **Short, concrete, sentence case.** Name the thing, say what happens. One idea per line.
2. **Say what it does, not how it feels.** "Reads your repo and the last thing Claude did", not "context-aware
   intelligence".
3. **The user's words are sacred.** Their phrasing appears verbatim. We never mock how people talk.
4. **Jargon only when it settles something.** When we use a term we can explain it in one line.
5. **No hype vocabulary.** Banned: seamless(ly), unlock, supercharge, elevate, effortless, magic, revolutionary,
   "AI-powered", game-changer, 10x. No exclamation marks. No emoji.
6. **Errors say what happened and what to do next**, in that order, without apology theatre.
7. **Numbers are real or absent.** No invented stats, users or testimonials.
