# Direction v2: the Point instrument

Owner: orchestrator. This replaces the look of v1 everywhere it disagrees: overlay, window, onboarding, menu bar,
site. Numbers here are binding unless a mockup proves one wrong; then fix the number here in the same commit.

The user's verdict on v1: "looks like shit". It was clean and anonymous: a big dark card of text over the
terminal, a stock sidebar window. v2 has to be unmistakably ours in one glance, move like Wispr Flow and Willow
(springy, interruptible, nothing pops), and stay ultra lean.

## What we took from the references (willowvoice.com, wisprflow.ai, captured 2026-12-15)

- **The product is a pill, not a window.** Both put a ~100×30 black pill at bottom centre with live voice bars.
  It appears in one spring, stays out of the way, and text lands straight in the field. Extra state shows as
  tiny chips that spring out of the pill ("Filler identified", "Cleaning up…"), never as a panel.
- **Motion is springs.** Wispr's dominant curve is `cubic-bezier(0.34, 1.56, 0.64, 1)` (overshoot) on
  `opacity, transform` at 200–320 ms, plus `cubic-bezier(0.4,0,0.2,1)` for exits. Willow is gentler (`ease-out`
  200 ms, filter+opacity blur-ins). Everything animates transform/opacity only.
- **One idea per screen.** Their sites spend a whole viewport on one sentence and one moving demo. Editorial
  type contrast (Wispr: EB Garamond italic against Figtree) gives them character.
- **Where we beat them:** they clean up your words. We turn them into something an agent can execute, using what
  we can see (repo, stack, terminal). The UI has to _show that work_: loose in, precise out.

## The idea

The mark is a decrescendo hairpin ending in a yellow point. v2 makes the mark the interface.

- **Listening:** your voice is drawn _as the hairpin_. Bars stream from the wide end and shrink as they travel
  into the point. Loose sound narrowing to a point: the brand line, live.
- **Compiling:** the bars converge into the point; the point breathes while a mono label says what Sotto is
  reading ("pool-hall · 4 terms").
- **Ready:** the pill grows into the prompt sheet: one continuous object (same surface, same corners family),
  never a second window. Your words in white, what Sotto added underlined in yellow with a marker sweep.
- **Insert:** the sheet folds back into the pill, the point flashes, the pill drops away.

Yellow still means only "Sotto added this", and that rule is the point of the brand: on every surface, yellow
is the diff between what you said and what was sent.

## Surfaces

### The instrument (overlay), always graphite

The overlay is graphite in light and dark mode alike (like Wispr's always-black pill): it is an instrument, not
a document. Solid `graphite-950` at 97% opacity, 0.5 pt inner top highlight `white 8%`, 0.5 pt outer stroke
`black 40%`, shadow `0 12 32 black/35%`. No Liquid Glass on the overlay (long text needs a solid ground, and
it's cheaper). Reduce Transparency: 100% opacity.

Position: centred horizontally on the screen with the frontmost window, bottom edge 28 pt above that screen's
`visibleFrame.minY`. Grows upward; the bottom edge never moves.

**Pill** (listening, compiling, inserted, error): height 36, radius 18, min width 132. Contents, left to right,
with 14 pt side padding:

1. **Hairpin meter**, 74×20: 13 bars, 2 pt wide, 6 pt pitch (_revised from 4 pt: 13 bars at 4 pt are 50 pt
   wide, not 76; 6 pt fills the meter and reads as discrete strokes_), rounded caps, colour `white 92%`. Bar _i_
   (0 = wide end, left) has envelope `e(i) = 1 − 0.82·i/12` and height `20·e(i)·level(i)`, drawn only from
   1.6 pt. `level` is a ring buffer of smoothed RMS samples at 30 Hz: newest sample enters at bar 0 and shifts
   right each tick, interpolated between ticks, so sound visibly flows into the point. Silence = the two arms of
   the hairpin drawn in 2 pt dots (`white 30%`): the mark, dotted.
2. **The point**: 6 pt circle `signal`, 6 pt right of the last bar, vertically centred.
3. **Label** (optional; the pill widens with `Spring.morph` to fit): 10 pt after the point, Spline Sans Mono
   11, `white 55%`. Listening: repo name, appears 300 ms after arm ("pool-hall"; agent name if no repo; omitted
   if nothing is known). Compiling: stage text. Inserted: "Inserted · 2 terms". Error: the error, `white 92%`.

**Live words** sit _above_ the pill, not in it: one line on its own graphite capsule (same surface), max width
560, centred on the pill, 8 pt gap, height 26, radius 13, padding 0 12, hugging the text; system 13/18. Shows the last ~70 characters; older text is clipped on the left under a 32 pt
fade mask so speech reads as flowing in. The volatile (unconfirmed) tail is `white 55%`, confirmed words
`white 85%`. New words: opacity 0→1 and y +3→0 over 120 ms, ease-out. Before the first word: no capsule.

**States and motion** (springs are SwiftUI `response`/`dampingFraction`; web equivalents in tokens):

| Moment         | What moves                                                                                                                                                    | Spring                 |
| -------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------- |
| Arm (key down) | pill y +14→0, scale 0.72→1, opacity 0→1                                                                                                                       | `pop` 0.30 / 0.68      |
| First word     | capsule scale 0.9→1, opacity 0→1, y +6→0                                                                                                                      | `snappy` 0.26 / 0.80   |
| Release        | bars converge: each bar's x → point x, height → 0, stagger 10 ms from bar 0; capsule shrinks into the pill (scale 0.92, y +10, opacity 0)                     | `snappy`               |
| Compiling      | point scale 1↔1.35, 0.9 s period, ease-in-out; stage label rolls up (y −8 out / +8 in, 160 ms) per stage                                                      | —                      |
| Ready          | pill morphs into sheet: width, height, radius 18→20, as one shape (`matchedGeometryEffect` or one animated frame)                                             | `morph` 0.42 / 0.84    |
| Sheet content  | fades in from 90 ms after morph start; lines y +4→0, 14 ms stagger, max 12 lines staggered                                                                    | `snappy`               |
| Term underline | 2 pt `signal` underline sweeps left→right, 180 ms each, 40 ms between terms, after lines land                                                                 | ease-out               |
| Insert         | text is pasted _first_; then sheet folds to pill (`morph`), point flashes scale 1→1.8→1 with a 10 pt `signal 35%` glow, pill y 0→+12, opacity →0 after 160 ms | `pop` then exit 140 ms |
| Cancel (esc)   | pill scale →0.9, opacity →0, 140 ms, `cubic-bezier(0.4,0,1,1)`                                                                                                | —                      |
| Error          | after the pill has its width: x-shake ±4 pt, 2 decaying cycles in 360 ms (keyframes; a `pop` spring gives barely one); label shows the fix                    | —                      |

Rules: visual response to any input within one frame; nothing blocks input on an animation (a new key press
retargets mid-flight); settle ≤ 450 ms. Reduce Motion: every movement becomes a 120 ms cross-fade, the meter
shows a static hairpin whose opacity follows level, the underline appears without sweeping.

**Sheet** (ready, edit, gloss): width 600, height hugs content, max `min(460, 50% of the visible screen
height)` so the terminal stays readable above it on small screens (_revised: a flat 460 covers most of a 13"
display's terminal_); radius 20; padding 0 (rows own theirs).

- **Top row**, height 40, padding 0 16: left, agent switcher as text tabs (`Claude  Codex  Cursor  Gemini`,
  system 12 medium; active `white 92%`, others `white 45%`, hover 65%; ⇥ cycles; switching re-renders with zero
  model calls and cross-fades the body 120 ms). Right: context in mono 11 `white 45%`: "pool-hall · three.js".
- **Body**, padding 4 18 0 18: the prompt in Spline Sans Mono 12.5/19 in three tones (_revised from a flat
  `white 88%`, which read as a generic dark card_): **your words** (runs of 3+ words also in what you said)
  `white 100%`; what Sotto wrote around them `white 62%`; terms Sotto added `white 100%` + the 2 pt yellow
  underline (offset 3). You can see at a glance what was kept and what was added. Section labels ("Done when")
  `white 50%`. Max body height `min(360, sheet max − 96)`; beyond it the body scrolls and the bottom 32 pt fades
  to the surface, with a mono 11 `white 45%` "9 more lines ↓" pinned bottom-right inside the fade. **Never show
  a clipped line without the fade.**
- **Footer**, height 40, padding 0 16, hairline `white 8%` above: left "● 2 terms added · your words kept"
  (dot `signal`, text mono 11 `white 50%`). Right, at most three hints: a solid keycap `↵ Insert` (white 92%
  fill, graphite text, radius 6, height 22, system 12 medium), then `⌘↵ send`, `esc` as plain mono 11
  `white 45%`. The footer dot _is_ the pill's point: it travels there during the morph and flashes on insert. Holding ⌥ swaps the primary to `⌥↵ Insert what I said` (inserts the cleaned transcript, no
  compile). `E` edit stays as a shortcut and in the tooltip, not in the footer.

**Question** (one ambiguity): the pill morphs into a 480-wide sheet: question in Host Grotesk 17/22 medium
`white 95%` (the one editorial moment in the app), a mono 11 `white 45%` line on why it matters, options as
rows of height 36 with a mono numeral `1` `2` `3`; speak the answer or press the number. Footer: `1–3`, `esc`.

**Gloss** (opt-in teaching): focusing a term (← → or hover 400 ms; _revised from Tab, which ⇥ already uses for
agents_) springs a 280-wide graphite popover from the term: term in mono 12 `white`, one-line definition system
12 `white 75%`, "why here" mono 11 `white 45%`, and `You said "…"` (the words the term replaced) when known.

### The window: lean, editorial, one column

One window, 720×560 min, no sidebar. Toolbar: hairpin mark + a centred segmented control `History · Lexicon ·
Settings` (models move into Settings). Respects light/dark; paper `#F7F6F2`-family in light, graphite in dark
(tokens). The instrument sheet is embedded as-is when showing a prompt, so the app has one prompt look.

- **History**: top line in mono 11 `textTertiary`, computed from stored entries: "3 prompts · 133 words said →
  319 sent · 3 terms added" (_revised: real compiles expand a loose ask into a fuller spec (here 2.4×); they
  don't compress it, and the figure must be real_). Then a feed: each entry is what you said (Host Grotesk 15/21,
  `textSpoken`, 2 lines max) over the first line of what was sent (mono 12, additions yellow-underlined), with
  agent glyph + time right-aligned. Click expands in place (`morph`) into the embedded instrument sheet with
  retarget tabs, `Copy`, `Insert again`. Search field filters as you type.
  Empty state: the hairpin meter animating on a sample utterance + "Hold fn and say what you want."
- **Lexicon**: search, field filter chips, rows of term + one-line definition; selecting expands in place.
- **Settings**: one scrolling page, grouped: Talk key · Model (local detected first, keys, Sotto Cloud) ·
  Agents (default target, "Review before inserting" on by default) · Context (read GitHub, repos) · Privacy.

### Menu bar

Template image of the hairpin mark (no point when idle; while listening the point appears and pulses; while
compiling it breathes). Menu: last 3 prompts, Open Sotto, Pause, Quit. Nothing else.

### Onboarding: 4 steps, one small window

1. The idea, shown: the instrument animating a real example (loose → sheet), headline "Say it loosely. Send it
   precisely." 2. Permissions (mic, speech, accessibility) as one checklist that ticks live. 3. Talk key (press
   it to confirm; the pill appears in the window when you do). 4. Model (local found first). Then "Try one" is a
   real compile shown in the window.

### Site (sotto-app)

- **Hero:** headline "Say it loosely. Send it precisely." in Host Grotesk. Behind/under it, a giant hairpin:
  two SVG curves entering from the left edge and converging on a yellow point right of centre. A real rambling
  transcript runs along both arms (`textPath`, `startOffset` animated) and vanishes into the point; from the
  point the instrument sheet grows and the compiled prompt lands line by line, terms underline in yellow.
  Cycles through 3 real examples from `design/examples/examples.json`.
- **Sections, one idea each:** "It sees what you're building" (repo/stack/terminal chips fly into the pill) ·
  "One thought, every agent" (the same prompt re-rendered Claude XML → Codex Markdown → Cursor .mdc → Gemini,
  FLIP-animated, labelled "0 model calls") · "Your words stay yours" (verbatim phrases white, additions
  yellow, the fidelity check named) · local models / privacy · pricing · download.
- **Lean:** no framework, no GSAP, no Lottie/Rive. Vanilla JS ≤ 12 KB gzipped total, CSS scroll-driven
  animations where supported with an IntersectionObserver fallback, subset WOFF2 fonts, ≤ 300 KB total
  transfer for the first view, 60 fps on a 2020 MacBook Air, `prefers-reduced-motion` honoured, works with JS
  off (static final frame of each demo).

## Lean (binding)

- Mac app: native SwiftUI/AppKit only; no web views, no third-party packages. Idle: 0% CPU, no audio engine,
  no timers running (TimelineView/Canvas only while visible). Overlay panel created once and reused.
- Measure and publish in `docs/status/*.md`: app bundle size, daemon binary size, daemon cold start, idle RSS
  of app and daemon, key-up → first frame, key-up → prompt p50/p95 (named model).
- Every dependency has to earn its place; adding one needs a line in the decisions log.

## Tokens to add (design owns `tokens.json` + `build.ts`)

`spring.pop {response .30, damping .68}`, `spring.snappy {.26, .80}`, `spring.morph {.42, .84}`, with web
`linear()` approximations and the CSS fallback `cubic-bezier(0.34,1.56,0.64,1)` for `pop`; `ease.out
cubic-bezier(0.22,1,0.36,1)`; `ease.exit cubic-bezier(0.4,0,1,1)`. Colours `instrument.surface`,
`instrument.text` (+ the white alphas above as named roles: `ink`, `inkSecondary` 55%, `inkTertiary` 45% (_40%
fails 4.5:1 over a white desktop_),
`inkHairline` 8%). Generated Swift: `SottoTokens.Spring.pop|snappy|morph` (as `Animation`), `SottoTokens.
Instrument.*`. Drop the "nothing over 220 ms" rule (springs settle by physics; the 450 ms settle bound replaces it).
