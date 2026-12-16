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

Files in `design/logo/` (rebuild with `python3 design/logo/source/make_logo.py`; needs `fonttools`). PNG
renders in `design/logo/png/` come from `node design/icon/make-icon.cjs`.

| File                                         | Use                                                                |
| -------------------------------------------- | ------------------------------------------------------------------ |
| `mark-on-dark.svg`, `mark-on-light.svg`      | The mark: white or black line with the yellow point. Default.      |
| `mark-mono-white.svg`, `mark-mono-black.svg` | One colour, for single-ink contexts (emboss, print, the menu bar). |
| `wordmark-*.svg`                             | The word alone, outlined.                                          |
| `lockup-*.svg`                               | Mark + wordmark, horizontal. The only lockup.                      |

**Concept (v3.1, "Settle").** A voice line swings once, rings down like a spring and settles into one point:
loose words becoming the one precise thing that gets sent. It is also the overlay's own motion (one spring,
a subtle bounce, then rest). The point is yellow because it is what Sotto adds. Chosen over four other
marks (diminuendo bars, wave into cursor, the pill, converging arcs; see the v3.1 options sheet) because it
is the only one that carries the idea and cannot be read as a shell prompt, a podcast icon or a wireless
symbol at 16 px. It replaces the v3 hairpin, which read as `>` followed by a typo.

**Construction** (64-unit grid, see `make_logo.py`):

- Line: `M8 36 C12 12 20 12 24 36 C26.5 50 32 50 35 36 L40 36`, width 6, round caps and joins. The second
  swing is under half the first, so it reads as settling, not as a heartbeat.
- Point: circle at (54, 36), r 5.5, on the line's resting axis, one stroke width clear of the line's end.
- Ink box 5–59.5 by 15–49.5, centred on the grid.
- Small cut (16 and 32 px, the menu bar): line 7.25, point r 6.5, same geometry.
- Wordmark: "sotto", Host Grotesk 520, tracking -12/1000, outlined, lowercase. The two t's share one
  crossbar: the detail to protect. Its stems match the line's weight.
- Lockup: 14 units from the point to the "s"; the wordmark's x-height is centred on the point's axis.

**Clear space:** the point's diameter (11 units) on every side. **Minimum size:** mark 16 px; lockup 88 px wide.
At 16 px on light grounds the yellow point falls below 3:1, so use the mono mark there.

**Don't:** recolour the line yellow; put the point in any colour but signal or the line colour (mono); rotate
or mirror the mark; add a glow, gradient or shadow outside the app icon; set the wordmark in live type;
separate the point from the line; add a third swing.

## App icon

`design/icon/icon.svg` → `icon-1024.png` and `Sotto.iconset/` (all ten macOS sizes, 16 and 32 px from the
small cut; run `iconutil -c icns design/icon/Sotto.iconset` on a Mac). `Sotto.icon/` is the Icon Composer
document for macOS 26: a solid black fill and one group with two layers (wave, point), so the system renders
its own Liquid Glass, tints and clear/dark variants. `layers/` holds the same art as flat SVGs. Rebuild with
`node design/icon/make-icon.cjs` (`--site` also rewrites the site favicons; the site is frozen, so not now).

Construction: macOS grid (1024 canvas, 824 body, continuous corners). Black body with a 16% white hairline
rim, the mark at 8.5x (9.5x at small sizes) with its ink box centred. No gradient, no halo: on macOS 26 the
system lights the layers.

**Menu bar:** `design/icon/menubar/SottoTemplate.svg` and PNGs at 16 and 18 pt tall (1x, 2x), black with
alpha, the small cut cropped to its ink box. The file name ends in `Template`, so AppKit tints it.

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

**The overlay is always black** (`overlay.*`, one mode, DIRECTION-v3): `surface` #000 with a white 14% hairline,
`raised` #1C1C1E (transcript box, pager, agent pill, rows), `raisedHover` #2C2C2E (keycaps), text white /
#A1A1A6 / #6E6E73, what you said white 75%, a white primary capsule with black text, `accent` #F8D849 (lock,
added-term underline, insert check), `danger` #FF453A. The listening rim is a conic gradient (pink #F58BD9,
lavender #A88CFF, cyan #79D2F2, cream #F4E8B8); it appears nowhere else. Prompt text is plain white; terms Sotto
added keep white text with a 1.5 pt yellow underline. Every text role is ≥ 4.5:1 on `surface` and `raised`
(tested). (`instrument.*` is the v2 graphite set, kept while the mac app still reads it.)

---

## Typography

| Face                                            | Role                                                         | Licence                                              |
| ----------------------------------------------- | ------------------------------------------------------------ | ---------------------------------------------------- |
| **Host Grotesk** (variable 300–800, italic)     | Site, wordmark, marketing, onboarding headlines on the site  | SIL OFL 1.1, `design/fonts/host-grotesk/OFL.txt`     |
| **Spline Sans Mono** (variable 300–700, italic) | Compiled prompts, terms, key hints, code; bundled in the app | SIL OFL 1.1, `design/fonts/spline-sans-mono/OFL.txt` |
| **Syne** (variable 400–800, subset)             | App display: headlines, stat numbers, card titles            | SIL OFL 1.1, `design/fonts/syne/OFL.txt`             |
| SF Pro (system)                                 | All app chrome                                               | Apple system font, not redistributed                 |

**Why Syne (v3.2, DIRECTION-v3 §13).** The app needed one characterful display face for the few things that
should read first. Syne (Bonjour Monde, OFL, no reserved name) has a voice without a gimmick: wide, open bowls
and flat, sheared terminals that echo the Settle mark's swing into its point, and at 600 its counters stay open
as glowing white on true black. It isn't one of the over-used product faces (Inter, Geist, Space Grotesk,
Bricolage, Instrument Serif, Fraunces). Funnel Display, Familjen Grotesk and Schibsted Grotesk were the
runners-up: each was quieter, and read as one more neutral grotesk next to SF. Stat numbers turn on `lnum tnum`,
because Syne's default figures are old-style. One variable file, subset to Latin-1 plus typographic
punctuation, arrows and the minus: 31 KB WOFF2, 63 KB TTF. Specimen: `design/fonts/syne/specimen.png`.
Headline: Syne 30/600, -0.3 tracking (`type.headline`); stats: Syne 34/600 (`type.stat`; the mockups set
them at 40). In dark mode display text glows (`glow.display`); body text never does.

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
  xl 22 (window cards), pill 20 (the overlay pill), card 24 (the overlay card), box 14 (the transcript box),
  row 12 (question rows), keycap 6, full; `sheet` 20 is v2. Nest concentrically: inner radius = outer radius - padding.
- **Elevation:** `shadow.card` (barely there; borders do the work), `shadow.popover`, `shadow.overlay` (the
  floating panel when not on glass). Dark mode leans on surface tone and a 1 px line, not shadow.
- **Borders over boxes.** Hairlines separate; cards are used for things you act on (the prompt, a history entry), not to frame text.

---

## Motion

Smooth, not snappy (DIRECTION-v3 §6). One shape on one spring with a subtle bounce; velocity carries through
every retarget, so a reversal (esc mid-expand) turns around without a stop. Content is laid out once at its final
size and revealed by the shape's clip, never reflowed. Height changes keep the edge nearest the pill fixed.
Everything that appears **blurs in**, in at most five groups 24 ms apart over the morph's last 60%. Animate
transform and opacity (plus the overlay's own shape inside a fixed panel; never a window frame). Proven on the
web prototype with a frame trace: 0 dropped frames, 0 layout, 0 paint during morphs (SPEC §2.1).

| Spring   | duration / bounce | Use                                                                    |
| -------- | ----------------- | ---------------------------------------------------------------------- |
| `morph`  | 0.42 / 0.12       | The shape: pill to card and back, every card height change (< 1% over) |
| `appear` | 0.32 / 0.18       | The pill stretching up from a circle, every blur-in (1–3% over)        |
| `settle` | 0.32 / 0          | Label swaps, the hint, chips, the pill shrinking to its circle         |

SwiftUI: `SottoTokens.Spring.morph` is `.spring(duration: 0.42, bounce: 0.12)` (raw values in `Spring.Params`); `response` and
`dampingFraction` are derived. Web: `--spring-morph` is a sampled `linear()` curve of the same spring, used with
`--spring-morph-duration`, with a cubic-bezier fallback; the prototype integrates the spring itself.

| Token                  | Value                                 | Use                                    |
| ---------------------- | ------------------------------------- | -------------------------------------- |
| `overlay.blurIn`       | blur 10, opacity 0, scale 0.97 → rest | Everything that appears, on `appear`   |
| `overlay.blurOut`      | rest → blur 6, opacity 0, scale 0.96  | Everything that leaves, 160 ms ease-in |
| `duration.blurStagger` | 24 ms                                 | Between items in a list or card        |
| `ease.out`             | (0.22, 1, 0.36, 1)                    | The term underline drawing in          |
| `overlay.rimTurn`      | 5 s per turn (2× while compiling)     | The rim's rotation                     |
| `overlay.compileWave`  | 1.1 s loop, 90 ms between dots        | The compiling brightness wave          |

`standard`, `enter`, `highlight`, `instant` and `fast` remain for window chrome.

### The signature: loose in, precise out

The overlay (full spec in `design/app/SPEC.md`, prototype in `design/app/prototype/overlay.html`):

1. **Arm.** A black 40 pt circle appears beside the field you're typing into and stretches into a vertical
   pill (`appear`). The target app's icon, then 8 dots, blur in.
2. **Speak.** The dots stretch into short ovals with your voice, rippling outward from the middle, and a
   pastel conic rim turns around the pill, brightening as you speak. This is the only place the rim exists.
3. **Compiling.** A soft brightness wave runs down the dots; the rim turns twice as fast.
4. **Ready.** The pill grows into the card as one shape (`morph`); header, what you said, the prompt and the
   footer blur in 30 ms apart; then each added term gets its 1.5 pt yellow underline drawn left to right.
5. **Insert.** The text is pasted first; then the card folds back into the pill, a yellow check blurs in, and
   the pill shrinks to its circle and fades.

Retarget (Claude Code → Codex): the prompt blur-cross-fades while the card height follows on `morph`;
underlines appear without a second sweep. Reduce Motion: 150 ms cross-fades, no blur, no overshoot, a static
rim, underlines present from the start.

---

## Iconography

- **App (v3.2, DIRECTION-v3 §12):** Sotto's own set of 38 line icons, `design/icons/ui-icons.ts`: a 20 pt
  grid, 1.6 pt stroke, round caps and joins, 1.5 pt corners, on the Settle mark's curve (the dictation icon is
  the mark). They replace SF Symbols in the sidebar, set-up cards, settings, history actions and the overlay's
  buttons, generated to SwiftUI paths. Sheet: `design/icons/icon-sheet.png`.
- **Brand marks:** Simple Icons (CC0), pinned, only to identify an agent or an app, in the brand's colour or in
  the text colour. The installed app icon always wins in the Mac app. Brands Simple Icons lacks (OpenAI, VS
  Code, Slack, Terminal, Messages) get the app icon or the agent's tint; we never draw them.
- **Site:** a small custom set drawn on a 20 px grid, 1.5 px strokes, round caps and joins (the mark's caps),
  no fills, no duotone. Draw only what a section needs.
- **Menu bar:** `icon/menubar/SottoTemplate` as a template image (the system tints it). While listening the
  point's size follows your voice; while compiling it breathes (static under Reduce Motion).
- Never emoji as icons, never illustrations of robots, sparkles, brains or magic wands.

## Imagery

- **Product truth only.** The hero image is the product doing the thing: a real ramble and its real compiled
  prompt. Screens are real renders of the app or exact mockups from `design/app/`.
- **Terminals look like terminals:** the user's real theme colours, real commands, no neon, no fake hacker green.
  We never draw another company's logo or UI chrome beyond a plain window frame.
- No stock photography, no AI-generated illustration, no abstract gradient blobs, no 3D glass shapes.
- **Auras (v3.2, §11):** eight original landscapes drawn procedurally (`design/auras/make_auras.py`), shipped
  as 64 × 40 JPEGs and blurred hard at draw time under a black scrim, only behind feature cards: a set-up card,
  the plan card, an expanded history header, onboarding. Users can add their own. One accent bloom behind the
  top of Home and the settings sheet is the only other light.
- Where an image would only decorate, leave the space empty. Black and type are enough.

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
