# Willow's pill, frame by frame (private design note, 2026-12-17)

What Willow Voice's pill does, measured, and what that means for Sotto's corner pill. This is a reference note
only. Nothing from Willow goes into the product: no assets, no logo, no copy. The crops in
`willow-keyframes.png` are here to check the numbers against, nothing more.

## 0. Source and method

- **The app couldn't be installed.** Willow is a Mac app and this machine runs Linux, so there was no app to
  record. The closest honest source is the public demos on willowvoice.com. They are not videos: they are
  dotLottie files (Lottie JSON, 60 fps, 10 s loops), embedded in the Framer site. Five exist: Scribe Desktop,
  Text Desktop, Text Mobile, Text Tablet and Scribe Mobile. **Scribe Desktop** (364 × 331) is the only one that
  shows the pill. Text Desktop and Text Mobile show plain text landing in a reply.
- **Rate.** The keyframes are authored on a 60 fps grid (16.7 ms). Lottie is vector and analytic, though, so it
  can be rendered at any instant. I rendered all 1,000 frames at a true **10 ms** step (lottie-web 5.12.2, SVG
  renderer, `goToAndStop(frame, true)`), and read the keyframes and bezier handles straight from the JSON.
- **The two methods agree.** The pill's bounding box measured on the 10 ms frames matches its keyframed width to
  within 1 px at every frame (§2 table). So the timings below are exact for the demo, not estimates.
- **Caveats.**
  - The demo is a designed loop, not a capture of the app. Its pauses, such as the 360 ms processing hold, are
    staging.
  - Where the pill sits on a real screen can't be seen from the demo.
- **Times.** Times are milliseconds from the press, which is when the pill appears (demo 1.50 s). "R" is the
  release (demo 2.951 s).

## 1. Where it lives

- In the demo the pill sits **bottom centre**, with its bottom edge on the frame's bottom edge. It grows
  **symmetrically from its centre**: the left edge moves as much as the right.
- The result card fills the whole frame (364 × 331). It grows up out of the pill's footprint with the **bottom
  edge fixed**, so pill and card share one baseline.
- **Sizes:**
  - start: 34.5 × 34.5 square;
  - listening: 363 × 34.5;
  - processing: 96 × 34.5;
  - card: 364 × 331.
  - The pill's height never changes. The listening width equals the card's width.
- **Shape:**
  - It is a rounded rectangle, **not a capsule**: radius 12 on a 34.5 height (0.35 of h). The card's radius is
    22.4.
  - The pill's radius **never changes while it stretches**. Only the card animates its radius.
- **Fill:**
  - A vertical gradient, near-black at the top fading to a translucent grey at the bottom (a glass look). No
    stroke, no glow.
  - The card is the same black-to-grey gradient.

## 2. Expand (press → listening)

- **Width:** 34.5 → 363 in **800 ms**, `cubic-bezier(0, 0, 0.3, 1)`.
  - Half the distance by **190 ms**, 90% by **508 ms**, done at ~700 ms.
  - The curve starts at full speed: 55 pt in the first 50 ms, so it moves on the first frame.
- **Height and radius:** constant (34.5, r 12).
- **Opacity:** 0 → 1 over 500 ms, `cubic-bezier(0, 0, 0, 1)` (half-way at ~60 ms). The square is visible
  from the first 10 ms frame.
- **No overshoot, no goo.**
  - Every bezier keeps y inside [0, 1].
  - There is no path morph, metaball or blur merge: just a rounded rect whose width changes.
- **Where the liquid feel comes from:**
  1. The instant start and the long ease-out tail.
  2. The constant radius: the ends keep their shape while the middle stretches, like a drop pulled sideways.
  3. The glass gradient.
  4. Content arriving late and wiping in, instead of fading in with the shape.

| t (ms) | 0    | 50  | 100 | 150 | 200 | 250 | 300 | 400 | 500 | 600 | 700 | 800 |
| ------ | ---- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| width  | 34.5 | 90  | 134 | 172 | 205 | 234 | 259 | 299 | 328 | 348 | 359 | 363 |

(The measured bounding box agrees within 1 px at every step.)

## 3. Listening

- **Content waits 200 ms.** By then the shape is at 54% of its width.
  - The waveform slides in 20 pt from the leading side while fading in: 300 ms, `cubic-bezier(0, 0, 0, 1)`.
  - The live words wipe in left to right behind a soft gradient mask: 600 ms, `cubic-bezier(0, 0, 0.3, 1)`.
  - The words' right end fades out at the pill's edge, so there's no hard clip.
- **Waveform:** 15 bars, 1.72 wide on a 3.45 pitch, heights 2–13 (6–38% of the pill's height), centred
  vertically.
  - In the demo the levels are keyed every ~182 ms and interpolated linearly. That's canned motion; the real
    app presumably follows the mic.
- **Controls: none.** The pill holds only the waveform and what you are saying.

## 4. Release and processing

- **R + 0:** the pill contracts 363 → **96** in **300 ms**, `cubic-bezier(0, 0, 0, 1)`.
  - Half-way at **38 ms**, 90% at **157 ms**. This is the snappiest move in the demo: release reads as instant.
  - The words fade out over the same 300 ms.
  - The bars flatten to 2 pt within 162 ms.
  - A spinner fades in (300 ms, linear) and turns at **360° per 333 ms** (3 turns/s, linear).
- **Processing pill:** 96 × 34.5, 26% of the listening width, 2.8 times the start square. It holds flat bars and
  the spinner, and nothing else.
- **R + 660:** the processing pill shrinks to a point at its bottom centre (220 ms, `(0, 0, 0, 1)`) and fades
  (300 ms).
  - **For ~110 ms nothing is on screen** (R + 790 to R + 900).
  - Then the card starts from the pill's old footprint. The demo collapses and re-blooms; it does not morph one
    body.
- **Text landing (Text demos, plain insert):**
  - The placeholder box fades out in **120 ms**.
  - The inserted text is revealed as one block by a soft sweep: **800 ms**, `cubic-bezier(0.5, 0, 0, 1)`, with
    a tinted (pink to ink) leading edge.
  - At the loop's start the reply box enters with a blur of 33 → 0 over 800 ms while rising 20 pt.
  - The caret blinks 500 ms on, 500 ms off.

## 5. Card and collapse

- **Card in (R + 880):**
  - It starts as a 96 × 34.5, r 12 rect in the pill's footprint, opacity 0 → 1 over 300 ms (linear).
  - It grows to 364 × 331 in **800 ms**, `cubic-bezier(0.5, 0, 0, 1)` (half at 250 ms, 90% at 454 ms). The
    bottom edge stays fixed and x stays centred.
  - **Radius 12 → 22.4 in the first 300 ms**, then constant. The corner shape is settled long before the size.
- **Card content:**
  - Starts at card + 300 ms (37% of the growth) and fades in over 500 ms while scaling 0.98 → 1.
  - A faint diagonal sheen crosses the text over 1.2 s.
  - The result is fully readable at **R + 1,680 ms**, including the staged 360 ms processing hold.
- **Confirm press:**
  - Scale 1 → 0.95 in 150 ms, then 0.95 → 1.05 over 300 ms, opacity dipping to 80%.
  - A sheen crosses the button in 450 ms. This is the only overshoot in the whole demo.
- **Dismiss:**
  - The content fades and scales to 0.98 over 300 ms.
  - 140 ms later the card shrinks toward a 34.5 square at its bottom centre: 800 ms, `(0.5, 0, 0, 1)`, radius held
    at 22.4, so it ends as a circle.
  - It fades out from shrink + 150 ms over 300 ms. It is **gone 450 ms into an 800 ms shrink**, so nobody sees
    the slow tail.

## 6. States and options

hidden → square → listening (bars + live words) → processing (flat bars + spinner) → card or direct insert →
hidden.

- **No idle state:** the pill is invisible until you press.
- **The pill has zero controls.**
- **The card has:**
  - a pager (1/1);
  - the transcript;
  - the result;
  - **Confirm ↵** (the one white primary);
  - Ask follow up (fn ⌘);
  - four icon buttons (copy, good, bad, retry);
  - close.

  That makes one primary action, one secondary action and the rest small.

## 7. Findings → Sotto

> Superseded by the user's 2026-12-17 "exactly like Willow" call: the app follows the Willow column of §1–§6
> (`design/app/MOTION.md` §7).

| Willow                                                      | Sotto (tokens in `design/tokens.json`)                                                                          |
| ----------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------- |
| Bottom centre, grows from its centre                        | Pinned to a screen corner (bottom left by default), grows from the pinned corner toward the screen's centre     |
| Starts as a square the pill's height                        | Grows out of the resting corner icon: 24 square → 32 tall pill                                                  |
| Radius 12 on 34.5 (0.35 h), never changes while stretching  | `Overlay.pillRadius` 12 on `Layout.pillHeight` 32 in every pill state; only the card changes radius             |
| Expand 800 ms ease-out, moving on frame 1, no overshoot     | `Springs.unfold` 0.32 / 0.86 with `Overlay.unfoldVelocity` 3: half at 71 ms, 90% at 156, settled 225, 0.5% over |
| Content at +200 ms, mask wipe                               | App icon at +80 ms (`Duration.instant`), meter +104, words wipe in (300 ms, `Easing.out`)                       |
| Release: 300 ms to 96 wide, half at 38 ms                   | `Springs.snap` 0.22 / 1: to `Layout.pillProcessing` 64, half at 59 ms, 90% at 136                               |
| Spinner                                                     | No spinner: the eight bars at rest run the compile wave (SPEC §3.2)                                             |
| Collapse, 110 ms of nothing, card blooms from the footprint | **Not copied.** One body morphs pill → card (`Springs.morph`), the pinned corner fixed (MOTION §1, principle 2) |
| Card radius done in the first 300 of 800 ms                 | Radius 12 → 20 on `Springs.snap` beside the size's `Springs.morph`: done by ~230 ms, size by 324                |
| Content at 37% of the growth, 0.98 → 1                      | Already ours: content from 0.4·d, blur-in from 0.97 (SPEC §3.4)                                                 |
| Dismiss fades out mid-shrink, gone at 450 ms                | Fold into the corner icon (no fade while the icon stays); with the icon hidden, fade from +150 ms over 160      |
| Pill shows no controls; card one primary                    | Same: the pill has no controls; the card keeps Insert as its only primary                                       |

## 8. Sotto's corner pill (spec)

> Superseded by the user's 2026-12-17 "exactly like Willow" call: the app follows the Willow column of §1–§6
> (`design/app/MOTION.md` §7).

### 8.1 Corners

- **Corner point C:** the chosen corner of the screen's `visibleFrame`, inset `Overlay.cornerInset` (16) on both
  axes. The default is bottom left. The shape's corner nearest C is pinned to C in every state, and everything
  grows toward the screen's centre:
  - horizontally for the pill;
  - horizontally and vertically for the card.
- **ZStack alignment per corner:** `.bottomLeading`, `.bottomTrailing`, `.topLeading`, `.topTrailing`. The
  560 × 660 panel (SPEC §1) puts its matching corner 48 pt outside C, for the shadow, mirrored per corner.
- **Pill layout from the pinned end:** 12 pad, target app icon 20, 10, meter, then words. On right-hand corners
  the order mirrors. The words lane always reads left to right, with its 24 pt fade on the side away from the
  meter.
- **This replaces SPEC §1.1's AX anchoring.** The pill no longer travels to the text field. AX is still read at
  arm, but only to show the target app's icon.

### 8.2 States

| State                 | Size (w × h) | Radius | Content                                                                                                 |
| --------------------- | ------------ | ------ | ------------------------------------------------------------------------------------------------------- |
| Rest (idle)           | 24 × 24      | 9      | Breath mark 12 pt, white 55%; static (no timers); hidden if "Show in corner" is off                     |
| Hover (rest)          | 32 × 32      | 12     | Mark at 100%; open-hand cursor                                                                          |
| Listening             | 96 × 32      | 12     | App icon 20 · 8 vertical bars (`Meter.thickness` 2.5, `pitch` 5, `rest` 2.6, `maxPill` 16) · rim        |
| Listening, live words | 296 × 32     | 12     | + a 200 pt words lane, `Typography.overlayLabel`, `Overlay.textTranscript`, newest words at its far end |
| Locked                | +24 wide     | 12     | + lock (SPEC §3.2) after the meter                                                                      |
| Processing            | 64 × 32      | 12     | Bars at rest running the compile wave from the pinned end outward; rim 2×                               |
| Inserted              | 32 × 32      | 12     | Check (draw 420 ms), then fold to rest after 600 ms                                                     |
| Card                  | 440 × h      | 20     | SPEC §3.5                                                                                               |

### 8.3 Timeline (A = fn down, R = fn up)

| When               | What                                                                                                       | Motion                                                            |
| ------------------ | ---------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------- |
| A + 0              | Rest 24² → 96 × 32 (296 when live words arrive); radius 9 → 12; if hidden, opacity 0 → 1 in 80 ms          | `.interpolatingSpring(unfold, initialVelocity: 3)`; radius `snap` |
| A + 0–80           | The mark blurs out (no wake swing in the corner pill)                                                      | `Duration.instant`                                                |
| A + 80             | App icon blurs in                                                                                          | `Springs.appear`                                                  |
| A + 104            | Bars fan out from the pinned end, 24 ms apart (cap 6, then the rest together)                              | `Springs.settle`, then `Springs.meter` per bar                    |
| first partial      | Width → 296; words wipe in from their reading start (mask, 300 ms)                                         | `Springs.unfold` (no velocity); `Easing.out`                      |
| R + 0              | Words fade (120 ms); app icon blurs out (160 ms); width → 64; bars → rest                                  | `Springs.snap`; `Springs.meter`                                   |
| R + 120            | Compile wave starts; rim 2×                                                                                | SPEC §3.2                                                         |
| text ready, plain  | **Paste first**; then 64 → 32², check draws; after 600 ms fold to rest 24² (radius 12 → 9)                 | `snap`; `Duration.checkDraw`; `Springs.morph`                     |
| text ready, card   | One body 64 × 32 → 440 × h, pinned corner fixed; radius 12 → 20 alongside; content from 0.4·d (SPEC §3.4)  | `Springs.morph` (half 105, 90% 222, settled 324); radius `snap`   |
| insert / esc       | Content blurs out (160 ms); card folds to rest 24², radius 20 → 9; hidden icon: fade from +150 ms over 160 | `Duration.exit`; `Springs.morph`                                  |
| cancel (listening) | Content out; the pill retracts to rest                                                                     | `Springs.snap`                                                    |

From release to a 64 pt processing pill is half done in 59 ms and settled in 233 ms. That is the "hyper quick
after recording" moment.

### 8.4 Drag to a corner

- **Only the resting icon drags.** The panel takes mouse events only inside the icon's rect. While listening it
  ignores the mouse, as before.
- **Mouse down:** closed-hand cursor; the icon presses to 0.97 (`Springs.press`). Moving 3 pt starts the drag.
- **During the drag:**
  - The panel swaps to a 64 × 64 drag window (icon + shadow) that follows the cursor 1:1 through
    `setFrameOrigin`. That's direct manipulation, not an animation.
  - The icon shows at 32².
- **Release, choosing the corner:** project the drop point by the release velocity × 0.15 s, so a flick picks
  the corner it is thrown toward. The corner is that point's quadrant of the `visibleFrame` of the screen under
  the cursor.
- **Release, the fly:**
  - Drive the drag window's origin to the corner with `Springs.corner` (0.38 / 0.74, 3% over, settled 399 ms) on
    the display link, starting from the drag's velocity (pt/s over the last 50 ms of events).
  - This is the one place a window frame moves per frame. It's a 64 pt window, never the 560 × 660 panel.
- **Settled (< 0.5 pt):** restore the full panel at the new corner, set the matching alignment, and the icon
  returns 32² → 24² on `Springs.unfold`.
- **Saved:** the corner and the display in UserDefaults. Settings shows a four-corner picker and a "Show in
  corner" switch, nothing else.
- **fn during a fly:** jump to the target corner, then unfold.

### 8.5 Reduce Motion

- Unfold, snap, morph and fold become a 120 ms crossfade between the two frames.
- The fly becomes a jump.
- The words appear without the wipe.
- The meter stays, because it is information.

## 9. Key frames

`willow-keyframes.png` (752 × 567, 29 KB):

1. +20 ms
2. +200 ms
3. +800 ms
4. R + 50
5. processing
6. card + 170 ms
7. card + 270 ms
8. card at rest
9. dismiss + 230 ms
10. the Text demo's sweep at +350 ms

Pill crops are 1:1 at the bottom 51 px of the frame; cards are at 50%.

## 10. Reproduce

The demos live on willowvoice.com as `*.lottie` (zip: `a/animation.json`). Unzip one and load it with lottie-web
in Playwright. Call `goToAndStop(ms / 1000 * 60, true)` per 10 ms and screenshot with `omitBackground`. The alpha
channel's bounding box then gives the pill's frame per step. None of the downloaded files are in the repo.
