# Motion (v6, 2026-12-17)

One motion system for the whole app: the window, onboarding, the overlay and the image textures. It gathers what
SPEC §2–3 and TEXTURES.md defined and adds what was missing: step transitions, the permission-granted moment, page
changes, hover and press. Every value here is a token (`design/tokens.json` → `Tokens.Springs.*`,
`Tokens.Duration.*`, `Tokens.Easing.*`). Motion study: `design/app/motion/onboarding-study.mp4` (13.8 s). The pill and the card: §7, from `design/app/motion/WILLOW-STUDY.md` §1–§6.

## 1. Principles

1. **Motion explains a change of state.** Something moves only because it changed place, appeared, left or was
   confirmed. Nothing animates for decoration, and nothing loops except evidence that is live (a meter, a
   waiting switch, the painting's slow drift).
2. **One body per thing.** A thing that changes shape stays one container (the pill becomes the card; a row grows;
   a chip becomes a check). Never fade one view out and another in where a morph is possible.
3. **Direction means something.** Forward moves content from the right, back from the left; deeper (a sheet, a
   card) scales up from 0.96; leaving goes down and out with blur.
4. **Springs for space, curves for colour.** Position, size and scale use springs, so they retarget when
   interrupted. Opacity, blur and colour use the short curves. Text never overshoots (critically damped springs
   for anything carrying text).
5. **Fast in the window, slower in the first run.** The window comes to rest within 500 ms
   (`Duration.settle`). Onboarding can take 700 ms for its painting, never longer for anything you wait on.
6. **Transforms and opacity only.** Animate offset, scale, opacity, blur and clip. Don't animate frames that
   reflow text; fix the text's frame and animate the container's clip (SPEC §1).

## 2. Springs

SwiftUI: `.spring(duration: d, bounce: b)`; `response = d`, `dampingFraction = 1 − b` for code that needs them.

| Token            | Response | Damping | Use                                                                                                  |
| ---------------- | -------- | ------- | ---------------------------------------------------------------------------------------------------- |
| `Springs.morph`  | 0.42     | 0.88    | One container changing shape: pill ↔ card, rows expanding, a card's height, the how-to collapsing    |
| `Springs.appear` | 0.32     | 0.82    | Small things arriving with a blur-in: the pill, chips, popovers, the first frame of a card's content |
| `Springs.settle` | 0.32     | 1.00    | Things that carry text or must not wobble: label swaps, capsule widths, progress fills               |
| `Springs.step`   | 0.50     | 1.00    | Onboarding step content sliding in                                                                   |
| `Springs.page`   | 0.40     | 0.92    | Window page content rising into place                                                                |
| `Springs.grant`  | 0.36     | 0.72    | The permission-granted check and the icon tile's one small give                                      |
| `Springs.pop`    | 0.30     | 0.68    | The set-up check on Home                                                                             |
| `Springs.press`  | 0.20     | 1.00    | Press to 0.97 and release                                                                            |
| `Springs.liquid` | 0.38     | 0.80    | Sidebar selection (the highlight stretches to the target, then its tail catches up)                  |
| `Springs.swing`  | 0.30     | 0.42    | The mark swinging once past rest (not used by the corner pill)                                       |
| `Springs.unfold` | 0.32     | 0.86    | The corner pill stretching out of its icon, started at `Overlay.unfoldVelocity` 3 (§7)               |
| `Springs.snap`   | 0.22     | 1.00    | Release: listening → processing; the card's radius; the pill retracting on cancel (§7)               |
| `Springs.corner` | 0.38     | 0.74    | The resting icon flying to a corner after a drag, from the drag's velocity (§7)                      |
| `Springs.meter`  | 0.12     | 1.00    | Each level meter bar                                                                                 |

## 3. Durations and curves

| Token                  | Value   | Use                                                              |
| ---------------------- | ------- | ---------------------------------------------------------------- |
| `Duration.instant`     | 80 ms   | Hover in, press feedback colour, chip toggle                     |
| `Duration.fast`        | 120 ms  | Tooltips, popover fade, hover out (160 with `exit`)              |
| `Duration.base`        | 160 ms  | Colour and opacity state changes (chip tint, disabled → enabled) |
| `Duration.slow`        | 220 ms  | Page content fade, compiled card reveal                          |
| `Duration.exit`        | 160 ms  | Everything leaving: ease-in, opacity 0, scale 0.96, blur 6       |
| `Duration.blurStagger` | 24 ms   | Between items blurring in (top to bottom)                        |
| `Duration.stagger`     | 18 ms   | Between prompt lines in the settle                               |
| `Duration.cardStagger` | 32 ms   | Rows or cards entering one after another                         |
| `Duration.checkDraw`   | 420 ms  | A check drawing itself                                           |
| `Duration.crossfade`   | 700 ms  | Onboarding painting, Bayer crossfade                             |
| `Duration.waitingLoop` | 2400 ms | The Accessibility diagram's switch loop                          |
| `Duration.drift`       | 24 s    | One leg of the painting drift                                    |
| `Duration.settle`      | 500 ms  | Upper bound for anything in the window to come to rest           |

Curves: `Easing.standard` (0.2, 0, 0, 1) for in-place changes, `Easing.enter` (0.16, 1, 0.3, 1) for arrivals,
`Easing.exit` (0.4, 0, 1, 1) for leaving, `Easing.out` (0.22, 1, 0.36, 1) for words and fills, and cubic ease-out
`1 − (1 − x)³` for texture dissolves.

## 4. Primitives

- **Blur-in** (SPEC §2): from opacity 0, blur 10, scale 0.97 (`Overlay.blurIn`) to rest with `Springs.appear`, or
  with `Springs.step` when it also slides. **Blur-out**: `Duration.exit`, `Easing.exit`, to opacity 0, blur 6,
  scale 0.96.
- **Slide-in**: blur-in plus an x offset of ±24 pt (onboarding) or a y offset of +12 pt (pages) to 0.
- **Stagger**: items in reading order, `Duration.blurStagger` apart, at most 6 items (then the rest go together).
- **Check draw**: the check path's `trim(to:)` 0 → 1 over `Duration.checkDraw` with `Easing.out`, inside a disc
  that scales 0.6 → 1 with `Springs.grant` (or `pop` on Home).

## 5. Onboarding

### 5.1 Step transitions (direction-aware)

Forward (Continue, Return):

1. The outgoing column (progress label, title, lede, stage) leaves together: x 0 → −16, blur-out, 160 ms.
2. 60 ms after it starts, the incoming items slide in from x +24 with `Springs.step`, blur 10 → 0 and opacity
   0 → 1 over 220 ms, staggered 24 ms: progress label, title, lede, stage. The stage's own children (rows, chips)
   follow 32 ms apart.
3. The progress fill moves to the new share with `Springs.settle` at the same time as the title.
4. **The footer doesn't move.** Buttons stay put; only their labels change, crossfading over 160 ms, and the
   primary's width animates with `Springs.settle`. A button that appears (Back on step 2) blurs in; one that
   leaves blurs out.

Back (Back, ⌘[, Escape) mirrors x: leave to +16, arrive from −24. A transition started mid-transition retargets
(the springs carry their velocity); never queue.

### 5.2 The painting

- **Crossfade**: the next painting replaces the current one in Bayer order on a 3 pt grid over
  `Duration.crossfade` (700 ms, cubic ease-out): a cell shows the new painting once its threshold is under the
  progress (TEXTURES.md §2.1, §2.6). It starts with the column's exit, so the painting leads the text by 60 ms.
  In Metal: `sottoDither`'s dissolve with the old painting as the layer and the new one as an `.image` argument
  (or two stacked images with a Bayer mask).
- **Drift**: the painting is drawn 4 % oversized and moves continuously: scale 1.04 → 1.00 and x −4 → +4 pt over
  `Duration.drift` (24 s), ease-in-out, alternating. It never stops while the step is shown; it resets only on a
  crossfade. The focal point stays inside the visible crop at both ends.
- **First appear** (step 1 only): the painting develops from a 3 pt dither into the raw painting over 900 ms after
  150 ms (TEXTURES.md §3), while the column blurs in.

### 5.3 Permission granted

The moment a permission turns on (the poll sees it, or the system dialog returns Allow):

1. **Chip morph** (0 ms): the chip's capsule width animates from "Waiting" or "Needs you" to "Allowed" with
   `Springs.settle`; its background crossfades from `bgControl` to `successTint` over `Duration.base`; the label
   swaps with a blur (out 80 ms, in 160 ms).
2. **Check** (40 ms): the waiting dots collapse to the chip's icon slot (scale 0, 120 ms), and the check draws in
   (§4) with `Springs.grant`.
3. **Icon tile** (40 ms): the card's 40 pt tile scales 1 → 1.04 → 1 with `Springs.grant`, once.
4. **Row settle** (120 ms): content below that no longer applies (the how-to, the Denied line) collapses with
   `Springs.morph`; the card's height follows; the stage keeps its 248 pt by letting the card's bottom space
   grow, so the footer never moves.
5. **Primary** (160 ms): the label crossfades to "Continue".
6. A haptic `.levelChange` on Force Touch trackpads, and the VoiceOver announcement "Microphone allowed".

No glow, no confetti, no colour flash beyond the chip tint. The whole moment rests within 500 ms.

### 5.4 Waiting

- Waiting chip: three 4 pt dots, opacity 0.3 → 1 → 0.3 in a wave, 1.2 s a cycle, 0.2 s apart.
- Accessibility diagram: the Sotto row's switch turns on every `Duration.waitingLoop` (2.4 s): the pointer-free
  knob slides with `Springs.settle`, the track tints to `accent` over 160 ms, holds 1.2 s, and resets with a
  160 ms fade. It stops (and stays on) when the real grant arrives.
- Stale arrives with a blur-in of its block (the how-to blurs out first); Reset returns to Waiting the same way.

### 5.5 Meter, model, try it, done

- **Meter**: bars follow the level with `Springs.meter` at display rate (`TimelineView(.animation)`), interpolating
  the 30 Hz samples. At rest they're 2 pt dots.
- **Model rows**: the selected row expands with `Springs.morph` (its content blurs in 60 ms later); scanning
  shows the waiting dots; "Found" arrives as a chip morph (§5.3 steps 1–2, no haptic).
- **Try it**: the overlay is the real one (§7). The practice field's text dims with `Duration.base` while
  listening. Inserted: the prompt types into the field line by line (`Duration.stagger`), the success line
  blurs in.
- **Done**: summary rows stagger in 32 ms apart; each Allowed check draws in sequence, 80 ms apart.

## 6. The window

- **Page changes** (sidebar, ⌘1–⌘5): the selection moves with `Springs.liquid`. The old page fades out over
  120 ms (no movement); the new page's content rises from y +12 with `Springs.page` and blur-in, its sections
  staggered `Duration.cardStagger`. Scroll position resets to top. Under 400 ms to rest.
- **Hover**: background to `bgHover` in `Duration.instant` (80 ms), back in 160 ms with `Easing.exit`. Photo
  slots: the texture dissolves (TEXTURES.md §3). No hover lift, no shadow growth.
- **Press**: scale 0.97 with `Springs.press`, background to `bgSelected` in 80 ms; release returns with the same
  spring. Primary buttons take an 8 % black overlay instead of a new colour.
- **Toggles**: the knob slides with `Springs.settle`; the track tints in 160 ms.
- **Sheets** (Settings): scrim fades in 160 ms; the sheet scales 0.96 → 1 with `Springs.appear` and blur-in. Out:
  `Duration.exit`.
- **Popovers and menus**: blur-in with `Springs.appear` from 4 pt toward the anchor.
- **Rows** added or removed: insert with height from 0 (`Springs.morph`) and blur-in; removal blurs out first,
  then the gap closes with `Springs.morph`.
- **History**: rows expand in place with `Springs.morph`; first show staggers 30 ms (SPEC §4.7).
- **Numbers**: values change in place without counting; a changed digit swaps with a vertical 4 pt blur
  (`contentTransition(.numericText())`).

## 7. The pill and the card

Exactly Willow's motion, from the frame-by-frame study (`motion/WILLOW-STUDY.md` §1–§6), in Sotto's own code and
tokens (`OverlayMotion` in SottoKit). This section overrides principles 2 and 4 for the overlay: it uses timing
curves, not springs, and the card collapses and re-blooms instead of morphing. The study's §7–§8 and the corner pill
are superseded. The corner icon is an opt-in Settings switch and is not part of this flow.

**Place.** Bottom centre of the active screen's `visibleFrame`, 16 pt above the Dock (`OverlayMotion.bottomGap`).
Every shape grows and shrinks symmetrically about its bottom centre, which stays fixed.

**Shape and fill.** The pill is a rounded rect, height 34.5, radius 12, held constant while it stretches. The card is
364 wide and at least 331 tall, and its radius goes 12 → 22.4. The fill is a vertical glass gradient, near-black at
the top to translucent grey at the bottom (`Ink.glass`), with no stroke and no glow.

| Moment             | What moves                                                                         | Curve (x1, y1, x2, y2) | Time            |
| ------------------ | ---------------------------------------------------------------------------------- | ---------------------- | --------------- |
| Press              | A 34.5 square stretches to 363 wide                                                | 0, 0, 0.3, 1           | 800 ms          |
| Press              | It fades in                                                                        | 0, 0, 0, 1             | 500 ms          |
| Listening, +200 ms | 15 bars (1.72 wide, 3.45 pitch, 2–13 tall, following the mic) slide in 20 pt, fade | 0, 0, 0, 1             | 300 ms          |
| Listening, +200 ms | Live words wipe in left to right; their right end fades at the edge                | 0, 0, 0.3, 1           | 600 ms          |
| Release            | The pill contracts to 96 wide; the words fade                                      | 0, 0, 0, 1             | 300 ms          |
| Release            | The bars flatten to 2 pt                                                           | linear                 | 162 ms          |
| Release            | A spinner fades in and turns 3 times a second                                      | linear                 | 300 ms          |
| First preview      | The pill shrinks to a point at its bottom centre                                   | 0, 0, 0, 1             | 220 ms          |
| First preview      | It fades                                                                           | linear                 | 300 ms          |
| +330 ms            | The card starts at 96 × 34.5, r 12, and fades in                                   | linear                 | 300 ms          |
| +330 ms            | It grows to 364 × h                                                                | 0.5, 0, 0, 1           | 800 ms          |
| +330 ms            | Its radius reaches 22.4                                                            | 0, 0, 0, 1             | 300 ms          |
| Card +300 ms       | The content fades in and scales 0.98 → 1                                           | 0, 0, 0.3, 1           | 500 ms          |
| Confirm press      | 1 → 0.95 at 80 % opacity, then → 1.05 at full                                      | 0, 0, 0.3, 1           | 150 ms + 300 ms |
| Dismiss            | The content fades and scales to 0.98                                               | 0, 0, 0, 1             | 300 ms          |
| Dismiss +140 ms    | The card shrinks toward a 34.5 square at its bottom centre, radius held at 22.4    | 0.5, 0, 0, 1           | 800 ms          |
| Dismiss +290 ms    | It fades out, gone by 590 ms                                                       | linear                 | 300 ms          |

**When the card comes.** The processing pill and its spinner stay until the engine's first `compile.partial`
preview (about 1.4 s p50 after release), not until the result (about 3.1 s). On that preview the collapse, the
110 ms gap and the bloom run, and the card shows the prompt so far. Confirm is dimmed with a spinner in place of its
↵ chip, and the tools and Ask follow up wait. When the result arrives its text replaces the preview in the same
views, with no swap and no layout jump: the card's height follows on the grow curve. If the result is a question,
the card shows the question instead. A model that doesn't stream sends no preview, so the card blooms on the
result.

**The card.** Pager (1 / 1), the transcript, the prompt, then two rows. The first holds four small icons: copy, good,
bad, retry. The second holds Ask follow up on the left (hold fn with ⌘, or hold the button, and say what to change),
and Confirm ↵ on the right, the one white primary. Close (esc) sits top right. Plain dictation inserts directly,
with no card, and the pill collapses (220 ms) and fades (300 ms). There are no staged holds anywhere.

**Snapshots.** `pill-start`, `listening`, `compiling`, `card-preview`, `ready`, `card-dismiss-mid` (360 ms into the
dismiss).

### 7.1 The prompt coach

While the user types into an AI agent's input (an agent app, an editor's chat, an agent's web page; never a
terminal, code or a password field), a pause of 1.2 s on at least 8 words asks the engine for a sharper prompt
(`prompt.suggest`). The coach lives in the corner the corner icon uses (`AppSettings.cornerIcon.corner`, bottom left
by default, whether or not the icon is shown), 16 pt from both edges, and beside the icon (52 pt along the side
edge) when the icon is in that corner. It stays clear of the voice overlay's column at the bottom centre: on a
narrow screen the panel gets narrower (down to 300), and from a top corner shorter. The same glass, the same
rounded rect, radius 12 held throughout, timing curves only (`CoachMotion` in SottoKit).

| Moment               | What moves                                                                                                       | Curve (x1, y1, x2, y2) | Time         |
| -------------------- | ---------------------------------------------------------------------------------------------------------------- | ---------------------- | ------------ |
| Request out 300 ms   | A 34.5 square in the corner stretches to a 56 × 34.5 pill                                                        | 0, 0, 0.3, 1           | 800 ms       |
| Request out 300 ms   | It fades in                                                                                                      | 0, 0, 0, 1             | 500 ms       |
| Pill +200 ms         | The spinner fades in                                                                                             | linear                 | 300 ms       |
| Suggestion           | The pill liquifies: width and height grow from the pinned corner toward the screen's middle to 380 × h (148–440) | 0, 0, 0.3, 1           | 800 ms       |
| Suggestion +300 ms   | The content (37.5 % in) fades in and scales 0.98 → 1                                                             | 0, 0, 0.3, 1           | 500 ms       |
| Streaming            | The panel's height follows the prompt as it arrives                                                              | 0, 0, 0.3, 1           | 800 ms       |
| Typing again         | The content fades                                                                                                | 0, 0, 0.3, 1           | 300 ms       |
| Typing again +140 ms | The panel narrows back into the pill                                                                             | 0.5, 0, 0, 1           | 800 ms       |
| Typing again +560 ms | The pill shrinks to a point at its corner and fades, gone by about 860 ms                                        | 0, 0, 0, 1 / linear    | 220 / 300 ms |
| Esc, swap done       | The content fades; +140 ms the panel shrinks toward a 34.5 square; +290 ms it fades, gone by 590 ms              | as the card's dismiss  |              |
| Nothing worth saying | The pill (if up) shrinks to a point and fades                                                                    | 0, 0, 0, 1 / linear    | 220 / 300 ms |

The content is laid out at the panel's final size and place from the start; the growing glass reveals it, so
nothing inside moves or re-wraps. A quick answer (under 300 ms, or one remembered for the same text) skips the pill
and liquifies from a pill-sized start. The panel never takes focus: "Change your prompt?", a one-line gist, the
prompt with upgraded terms underlined (hover: "you wrote ‘…’ · why"), and Compare, Dismiss esc and Swap in ⇥, the
one white primary, dimmed with a spinner while the prompt is still streaming. After Tab the chip becomes a check
("Swapped in"), held 900 ms, then the panel shrinks away. Reduce Motion: every move becomes a short crossfade.

**Snapshots.** `coach-<corner>-thinking`, `-mid-expand` (240 ms into the liquify), `-streaming`, `-ready-upgrades`,
`-swapped` for each corner, and `overlay-ready-upgrades` for the voice card's upgrade marks.

## 8. Textures

TEXTURES.md §4: hover dissolves 240–420 ms, load dissolves 900 ms, drift only while listening, cubic ease-out.

## 9. Reduce Motion

| Moment             | With Reduce Motion                                                                  |
| ------------------ | ----------------------------------------------------------------------------------- |
| Step transition    | Crossfade 160 ms, no slide, no blur                                                 |
| Painting crossfade | Opacity crossfade 300 ms; no Bayer order; no drift (the painting sits still)        |
| Permission granted | Chip and label crossfade 160 ms; the check appears drawn; no scale; haptic kept     |
| Waiting            | Static dots at 60 %; the diagram's switch shown on, still                           |
| Page change        | Crossfade 120 ms                                                                    |
| Hover, press       | Colour only; no scale                                                               |
| Pill and card      | Every overlay curve becomes a 120 ms ease-in-out (`Duration.fast`); no spinner turn |
| Corner drag        | The icon jumps to the corner; no fly                                                |
| Meter              | Kept (it is information), with `Springs.meter`                                      |
| Textures           | TEXTURES.md §4 (still states, 150 ms crossfades)                                    |

Read `accessibilityReduceMotion` from the environment; never animate when it's on, even inside `withAnimation`.

## 10. Implementation notes

- Wrap state changes in `withAnimation(Tokens.Springs.step)` etc., never `.animation(_:)` on containers (it
  animates unrelated changes).
- Stagger with explicit delays (`.delay(Double(i) * Tokens.Duration.blurStagger)`), capped at 6 items.
- Direction: keep the step index's previous value; `let edge: Edge = newIndex > oldIndex ? .trailing : .leading`,
  then an asymmetric transition of offset + `BlurIn`.
- Painting drift: `TimelineView(.animation)` only while onboarding is visible and Reduce Motion is off; compute
  `phase = (t mod 48) / 24`, ease-in-out each leg.
- Everything interruptible: springs retarget; never block input during a transition.

## 11. Motion study

`design/app/motion/onboarding-study.mp4` (13.8 s, 30 fps, 2×, 3.8 MB), dark: Welcome (the painting develops from
the dither, the column blurs in) → Microphone (ask → asking → allowed: chip morph, the tile's give, the live meter)
→ Accessibility (waiting: the dots wave and the diagram's switch loops → granted) → Model (scanning → found) → Try
it (ready → listening: the pill and its waveform → the card growing from the pill → inserted) → Done (rows stagger
in). Each step change is the direction-aware slide with the painting's Bayer crossfade and drift. It is rendered
from the onboarding mockup scenes by `NODE_PATH=$(npm root -g) node design/app/v4/onboarding-motion.cjs`, with the
springs evaluated in closed form from `tokens.json`. The pill-to-card growth in the study is a scale from the pill's
corner; the app runs the collapse and re-bloom of §7.
