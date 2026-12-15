# Sotto brand

The source of truth for how Sotto looks, moves and speaks. Tokens live in `design/tokens.json`;
`bun design/build.ts` turns them into CSS for the site and Swift for the app. If this file and the
tokens disagree, the tokens win and this file gets fixed.

---

## Essence

**Your intent, in a specialist's precision.**

_Sotto voce_ is a musical direction: play it under your breath. You say it loosely, half to yourself;
Sotto turns it into the exact instruction a specialist would give. The brand lives in that gap between
the loose thing you said and the precise thing that gets sent.

## Positioning

**Say it loosely. Send it precisely.**

Alternatives we weighed, in order:

1. _Talk like you. Prompt like an expert._ Clear, but "expert" flatters and the rhythm is a slogan's.
2. _The prompt you meant to write._ Good on a download button page; too small for the hero.
3. _Your intent, in a specialist's words._ True, but it explains instead of showing. It became the essence line.

---

## Direction: Point

We explored three directions as full boards (`design/explorations/`, regenerate with
`node design/explorations/boards.cjs`):

| Board                       | Idea                                                                                                                                             | Verdict                                                                                                                                                                   |
| --------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **A · Point** (`point.png`) | Graphite neutrals, one yellow that only marks what Sotto added. A decrescendo hairpin that resolves to a point. Host Grotesk + Spline Sans Mono. | **Chosen.**                                                                                                                                                               |
| B · Tally (`tally.png`)     | Recording studio: tally lamp red, VU ladders, mono-led type.                                                                                     | Red says "recording", which is right for listening and wrong for the result, the moment that matters. Warm blacks and all-mono drift into the retro-terminal look we ban. |
| C · Score (`score.png`)     | Music score: staff lines, italic directions, ultramarine on white.                                                                               | The metaphor needs explaining; builders do not read scores. Ultramarine is every AI product's blue and reads as a link.                                                   |

Why Point wins against the brief:

- **Colour with a job.** Yellow appears only where Sotto added something: a term it chose, the point in the
  mark. That rule is the product (added terms are highlighted and explained) turned into identity. It is
  ownable because it is functional, not because yellow is rare.
- **Sits next to the tools.** Claude is terracotta, Gemini is a blue-violet gradient, Cursor and Codex are
  monochrome, the cosy dictation apps are pastel. Graphite and one hard yellow sits beside all of them
  without borrowing from any, and looks at home in a dark terminal and on macOS 26 glass.
- **Precise, not cold.** Host Grotesk has warmth in its curves; Spline Sans Mono is a mono people can read
  for a whole prompt. Nothing about it says "AI".

---

## Voice

Sotto talks like a good collaborator who happens to be a specialist: brief, concrete, never showing off.
It is quieter than you. It never claims to understand you; it shows that it did.

Rules:

1. **Short, concrete, sentence case.** Name the thing, say what happens. One idea per line.
2. **Say what it does, not how it feels.** "Reads your repo and the last thing Claude did", not "context-aware intelligence".
3. **The user's words are sacred.** In product and marketing, the user's phrasing appears verbatim and
   unedited. We never mock how people talk.
4. **Jargon only when it settles something**, the same law as the compiler. When we use a term we can explain it in one line.
5. **No hype vocabulary.** Banned: seamless(ly), unlock, supercharge, elevate, effortless, magic, revolutionary,
   "AI-powered", game-changer, 10x. No exclamation marks. No emoji.
6. **Errors say what happened and what to do next**, in that order, without apology theatre.
7. **Numbers are real or absent.** No invented stats, users or testimonials.

| Instead of                               | Write                                                                              |
| ---------------------------------------- | ---------------------------------------------------------------------------------- |
| Unlock the full power of AI prompting!   | Say what you want. Sotto writes it the way a specialist would.                     |
| Oops! Something went wrong.              | Couldn't reach OpenRouter. Check your key in Settings, or switch to a local model. |
| Seamlessly integrates with your workflow | Works in Claude Code, Codex, Cursor and Gemini CLI. Hold Fn and talk.              |
| Our advanced AI understands your intent  | It read your repo, saw you're on three.js, and kept "glow green".                  |
| Supercharge your vibe coding             | Build outside your field without learning its vocabulary first.                    |
| Are you sure you want to cancel?         | Discard this prompt?                                                               |
| Processing...                            | Reading the repo                                                                   |

Product microcopy patterns:

- Buttons are verbs: _Insert_, _Insert and send_, _Edit_, _Try again_, _Open Settings_.
- Status is present tense, no ellipsis theatre: _Listening_, _Reading the repo_, _Choosing terms_, _Writing for Claude_.
- Confirmation states the result: _Inserted into Claude Code_.

---

## Logo

Files in `design/logo/` (rebuild with `python3 design/logo/source/make_logo.py`; needs `fonttools`):

| File                                         | Use                                                                               |
| -------------------------------------------- | --------------------------------------------------------------------------------- |
| `mark-on-dark.svg`, `mark-on-light.svg`      | The mark, paper or graphite strokes with the yellow point. Default.               |
| `mark-mono-white.svg`, `mark-mono-black.svg` | One colour, for single-ink contexts (menu bar template, emboss, fax-grade print). |
| `wordmark-*.svg`                             | The word alone, outlined.                                                         |
| `lockup-*.svg`                               | Mark + wordmark, horizontal. The only lockup.                                     |

**Concept.** In a score, a hairpin that closes to the right is a _decrescendo_: get quieter. It is also the
shape of a shell prompt. Two strokes, the loose and the exact, close to a single apex, and just past the
apex sits the point: the one precise thing that gets sent. The point is yellow because it is what Sotto adds.

**Construction** (64-unit grid, see `make_logo.py`):

- Strokes: from (8, 19) and (8, 45) to (45.5, 30.6) and (45.5, 33.4). Width 5.5, round caps. The strokes
  overlap at the apex so it reads as one closed point, not a chevron.
- Point: circle at (55, 32), r 4.75. Its clearance from the apex equals one stroke width.
- Wordmark: "sotto", Host Grotesk 580, tracking -12/1000, outlined. The two t's share one crossbar: the only
  modification, and the detail to protect. x-height is scaled to match the hairpin's open end.
- Lockup: 14 units between mark and wordmark; the wordmark's x-height is centred on the mark's axis.

**Clear space:** the point's diameter (9.5 units) on every side. **Minimum size:** mark 16 px; lockup 88 px wide.
At 16 px on light backgrounds the yellow point falls below 3:1, so the favicon uses the graphite tile.

**Don't:** recolour the strokes yellow; put the point in any colour but signal or the stroke colour (mono);
rotate or mirror the mark (it would read as crescendo, or "less than"); add a glow, gradient or shadow outside
the app icon; set the wordmark in live type; separate the point from the hairpin.

## App icon

`design/icon/icon.svg` → `icon-1024.png` and `Sotto.iconset/` (all ten macOS sizes; run
`iconutil -c icns design/icon/Sotto.iconset` on a Mac). `layers/` holds flat background, hairpin and point
layers for Icon Composer, so macOS 26 can render its own Liquid Glass, tints and clear/dark variants.
Rebuild with `node design/icon/make-icon.cjs` (also writes the site favicons).

Construction: macOS grid (1024 canvas, 824 body, continuous corners). Graphite body lit from above; the
hairpin as a glass-white layer lifted by a soft shadow; the point as a lit yellow sphere with a faint halo
(16% at its centre: a light source, not a glow effect). Nothing extends past the body.

---

## Colour

Graphite neutrals plus one signal. Light and dark are equal citizens; the app follows the system.

**The yellow rule.** Signal yellow marks what Sotto added: the underline under added terms, the point in the
mark (which becomes the dot before "2 terms added" in the sheet). Not buttons, not links, not backgrounds, not decoration. If you are
reaching for yellow to make something stand out, use weight or position instead.

| Role                    | Light                 | Dark                  | Use                                                          |
| ----------------------- | --------------------- | --------------------- | ------------------------------------------------------------ |
| `bg`                    | `#F7F7F6`             | `#0F1013`             | Window, page                                                 |
| `surface`               | `#FFFFFF`             | `#18191D`             | Cards, the prompt card, inputs                               |
| `surfaceRaised`         | `#FFFFFF`             | `#212328`             | Popovers, menus (light separates by shadow)                  |
| `surfaceSunken`         | `#EFEFED`             | `#0A0B0D`             | Wells: code, keycaps, segmented tracks                       |
| `line`                  | `#E6E6E3`             | `#2A2C31`             | Hairlines, card borders                                      |
| `lineStrong`            | `#D4D4D1`             | `#36383D`             | Input borders, dividers that must read                       |
| `text`                  | `#0F1013`             | `#EDEDEA`             | Primary text                                                 |
| `textSecondary`         | `#5C5E63`             | `#999B9F`             | Supporting text                                              |
| `textTertiary`          | `#67696E`             | `#8A8C91`             | Hints, key labels                                            |
| `textSpoken`            | `#67696E`             | `#8A8C91`             | Live transcript while listening                              |
| `primary` / `onPrimary` | `#0F1013` / `#FFFFFF` | `#EDEDEA` / `#0F1013` | Primary button                                               |
| `signal`                | `#FFD43D`             | `#FFD43D`             | The point; term highlighter fill                             |
| `signalTint`            | `#FFE58A` @ 80%       | `#FFD43D` @ 14%       | Term highlight background                                    |
| `signalText`            | `#0F1013`             | `#FFD43D`             | Term text on its tint                                        |
| `signalStrong`          | `#7A5F00`             | `#FFD43D`             | Signal as text or thin stroke on light                       |
| `success`               | `#16774A`             | `#4CD68F`             | Inserted                                                     |
| `danger`                | `#BE3328`             | `#FF7366`             | Errors                                                       |
| `focus`                 | `#0F1013`             | `#FFD43D`             | 2 pt ring, 2 pt offset                                       |
| `overlayFallback`       | white @ 88%           | `#18191D` @ 90%       | Overlay fill without Liquid Glass / with Reduce Transparency |

**Contrast** (WCAG 2.x, checked in `design/build.test.ts` on every `bun run check`; numbers are on bg / surface):

| Pair                     | Light       | Dark        |
| ------------------------ | ----------- | ----------- |
| text                     | 17.7 / 19.0 | 16.2 / 15.0 |
| textSecondary            | 6.1 / 6.5   | 6.8 / 6.3   |
| textTertiary, textSpoken | 5.1 / 5.5   | 5.7 / 5.2   |
| success                  | 5.2 / 5.6   | 10.3 / 9.5  |
| danger                   | 5.3 / 5.7   | 7.2 / 6.6   |
| signalText on signalTint | 15.9        | 8.8         |
| onPrimary on primary     | 19.0        | 16.2        |
| focus ring on bg         | 17.7        | 13.4        |

Every text role passes 4.5:1 on all four surfaces in both modes; the test fails the build if a token change breaks that.

**The instrument is always graphite** (`instrument.*`, one mode): `surface` graphite-950 @ 97%, `ink` white
92%, `inkSecondary` 55%, `inkTertiary` 45% (the lowest alpha that keeps 4.5:1 with the surface over a white
desktop; tested), `inkHairline` 8%, `signal`, `danger`. A prompt in the instrument is set in three tones, which
is the product made visible: **your words** (runs of 3+ words that also occur in what you said) white 100%,
what Sotto wrote around them white 62%, terms Sotto added white 100% with the 2 pt yellow underline. Nothing
else in a prompt is coloured.

---

## Typography

| Face                                            | Role                                                         | Licence                                              |
| ----------------------------------------------- | ------------------------------------------------------------ | ---------------------------------------------------- |
| **Host Grotesk** (variable 300–800, italic)     | Site, wordmark, marketing, onboarding headlines on the site  | SIL OFL 1.1, `design/fonts/host-grotesk/OFL.txt`     |
| **Spline Sans Mono** (variable 300–700, italic) | Compiled prompts, terms, key hints, code; bundled in the app | SIL OFL 1.1, `design/fonts/spline-sans-mono/OFL.txt` |
| SF Pro (system)                                 | All app chrome                                               | Apple system font, not redistributed                 |

No display face: Host Grotesk at 600 with tight tracking carries the hero on its own.

**Why the app uses SF Pro for chrome.** On macOS 26 every control, menu and sheet is SF; a second UI face
in buttons and lists would make Sotto feel ported. Our identity in the app is the prompt itself, set in
Spline Sans Mono, and the yellow highlights. The mac app bundles the two Spline Sans Mono TTFs and nothing else.

Scale (px on the web, pt on the Mac; `type.*` tokens):

| Token         | Face | Size / line | Weight | Tracking | Use                                          |
| ------------- | ---- | ----------- | ------ | -------- | -------------------------------------------- |
| `hero`        | UI   | 84 / 0.98   | 600    | -2.6     | Site hero only (scales down to 44 on phones) |
| `display`     | UI   | 48 / 1.02   | 600    | -1.3     | Site section heads                           |
| `heading`     | UI   | 28 / 1.14   | 600    | -0.5     | Sub-heads                                    |
| `lead`        | UI   | 21 / 1.45   | 400    | -0.2     | Intro paragraphs                             |
| `title`       | UI   | 17 / 1.3    | 600    | -0.15    | Card titles                                  |
| `bodyLarge`   | UI   | 17 / 1.5    | 400    | -0.1     | Site body                                    |
| `body`        | UI   | 13 / 1.54   | 400    | 0        | Dense UI text                                |
| `label`       | UI   | 12 / 1.34   | 500    | 0        | Labels                                       |
| `caption`     | UI   | 11 / 1.36   | 500    | 0.1      | Captions                                     |
| `prompt`      | Mono | 13 / 1.62   | 400    | -0.1     | The compiled prompt                          |
| `promptSmall` | Mono | 11.5 / 1.5  | 400    | 0        | History previews, fidelity line              |
| `keycap`      | Mono | 11 / 1.27   | 500    | 0        | Key hints                                    |

Rules: sentence case everywhere, including buttons and headings. No all-caps labels with wide tracking. Use
real typographic quotes and the true minus, multiplication and arrow glyphs. Numbers in tables use tabular figures.

---

## Space, radius, elevation

- **Space:** 4 pt grid: 2, 4, 6, 8, 12, 16, 20, 24, 32, 40, 56, 80, 120 (`space.*`, named by value).
- **Radius:** xs 4 (term highlight, keycap), sm 7 (chip), md 10 (button, input, row), lg 14 (card),
  xl 22 (window cards), pill 18 (the instrument pill), sheet 20 (the instrument sheet), full. Nest concentrically: inner radius = outer radius - padding.
- **Elevation:** `shadow.card` (barely there; borders do the work), `shadow.popover`, `shadow.overlay` (the
  floating panel when not on glass). Dark mode leans on surface tone and a 1 px line, not shadow.
- **Borders over boxes.** Hairlines separate; cards are used for things you act on (the prompt, a history entry), not to frame text.

---

## Motion

Springs, interruptible, nothing pops. Every movement can be retargeted by the next input mid-flight without a
jump, and everything is at rest within **450 ms** (`duration.settle`). There is no fixed upper duration any
more: springs settle by physics, and the settle bound replaces the old 220 ms rule. Animate transform and
opacity, plus the instrument's own shape (its frame and corner radius inside a fixed panel; never a window
frame).

| Spring   | response / damping | Use                                                   |
| -------- | ------------------ | ----------------------------------------------------- |
| `pop`    | 0.30 / 0.68        | Arm (pill appears), the point flash, the error shake  |
| `snappy` | 0.26 / 0.80        | Live-words capsule, release convergence, sheet lines  |
| `morph`  | 0.42 / 0.84        | Pill to sheet and back, the pill widening for a label |

SwiftUI: `SottoTokens.Spring.pop` (an `Animation`, `.spring(response:dampingFraction:)`); raw values in
`SottoTokens.Spring.Params`. Web: `--spring-pop` is a sampled `linear()` curve of the same spring, used with
`--spring-pop-duration`; without `linear()` support it falls back to `cubic-bezier(0.34, 1.56, 0.64, 1)`.

| Token / easing | Value                         | Use                                                  |
| -------------- | ----------------------------- | ---------------------------------------------------- |
| `ease.out`     | (0.22, 1, 0.36, 1)            | Words arriving, the term underline sweep, labels     |
| `ease.exit`    | (0.4, 0, 1, 1), 140 ms `exit` | Cancel, the final drop-away                          |
| `instant`      | 80 ms                         | Hover, press                                         |
| `fast`         | 120 ms                        | Retarget cross-fade, a new word, reduce-motion fades |
| `stagger`      | 18 ms (sheet lines use 14)    | Between lines                                        |

`standard`, `enter` and `highlight` remain for window chrome.

### The signature: loose in, precise out

The overlay is the mark, live (full spec in `design/app/SPEC.md`, prototype in `design/app/prototype/`):

1. **Arm.** The graphite pill springs up from the bottom of the screen (`pop`). Its meter is the hairpin: in
   silence the mark drawn in dots; as you speak, 13 bars whose heights follow your voice travel from the wide
   end into the yellow point.
2. **Release.** The bars converge into the point (`snappy`, 10 ms stagger); the live-words capsule is swallowed.
3. **Compiling.** The point breathes; a mono label rolls through what Sotto is reading.
4. **Ready.** The pill grows into the sheet as one shape (`morph`) and the point travels to the footer, where
   it becomes the dot before "2 terms added". Lines land with a 14 ms stagger, then each
   added term gets its 2 pt yellow underline swept left to right (180 ms, `ease.out`, 40 ms apart). This is
   the one moment yellow animates.
5. **Insert.** The text is pasted first; then the sheet folds back into the pill, the point flashes, the pill
   drops away. The point is one object from the first frame to the last.

Retarget (Claude → Codex): the body cross-fades in 120 ms while the sheet height follows on `morph`; underlines
appear without a second sweep. Reduce Motion: every movement becomes a 120 ms cross-fade, the meter is a static
hairpin whose opacity follows level, underlines are present from the start.

---

## Iconography

- **App:** SF Symbols only, at the weight of the adjacent text (regular in lists, medium in toolbars). They
  are native, scale with the system and match Liquid Glass.
- **Site:** a small custom set drawn on a 20 px grid, 1.5 px strokes, round caps and joins (the mark's caps),
  no fills, no duotone. Draw only what a section needs.
- **Menu bar:** `mark-mono-black.svg` as a template image (the system tints it), with no point when idle.
  While listening the point appears and its size follows your voice; while compiling it breathes like the
  pill's point (static under Reduce Motion).
- Never emoji as icons, never illustrations of robots, sparkles, brains or magic wands.

## Imagery

- **Product truth only.** The hero image is the product doing the thing: a real ramble and its real compiled
  prompt. Screens are real renders of the app or exact mockups from `design/app/`.
- **Terminals look like terminals:** the user's real theme colours, real commands, no neon, no fake hacker green.
  We never draw another company's logo or UI chrome beyond a plain window frame.
- No stock photography, no AI-generated illustration, no abstract gradient blobs, no 3D glass shapes.
- Where an image would only decorate, leave the space empty. Graphite and type are enough.

---

## Do / don't

| Do                                                  | Don't                                                       |
| --------------------------------------------------- | ----------------------------------------------------------- |
| Use yellow only for what Sotto added                | Use yellow for buttons, links, backgrounds or emphasis      |
| Show the user's words verbatim, then the result     | Paraphrase the user to make the demo look better            |
| Let hairlines and space separate                    | Box everything; left-border accent cards                    |
| Set prompts in Spline Sans Mono, 12.5/19 in the app | Set prompts in the UI face, or tiny mono with tight leading |
| Keep headings short and sentence case               | "01 / 02 / 03" section labels, all-caps eyebrow text        |
| Use real outputs from the compiler                  | Invent outputs, stats or testimonials                       |
| Cut animation the moment the user acts              | Let an animation finish before accepting input              |
| Graphite and paper, light and dark                  | Cream backgrounds with a serif and an italic accent word    |
| Sit quietly beside the terminal                     | Neon-on-black, gradient washes, glassy purple blobs         |
