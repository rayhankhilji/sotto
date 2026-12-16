# Sotto for Mac: design spec (v3.2, the overlay and the window)

For the mac agent. This replaces the v2 "instrument" spec. `design/DIRECTION-v3.md` is the brief; this file turns
it into SwiftUI/AppKit. Everything is in macOS points. Three sources, in order of authority when they disagree:

1. **The motion prototype** `prototype/overlay.html` (open it in a browser; hold Space). Every moving value is a
   spring or tween on one clock, using the token springs. It is the reference for timing.
   `motion/overlay-v3.mp4` is a 60 fps recording of its `?autoplay` tour; `motion/window-v3.mp4` shows the window.
   `prototype/trace.cjs` proves the prototype's motion with a Chromium trace (§2.1).
2. **This file**, for structure, numbers, copy and implementation.
3. **The PNGs** in `png/` (@2x). Overlay PNGs are frozen frames of the prototype (the overlay is always dark; the
   `-light` versions show it over a light desktop). Window PNGs come from `render.cjs` + `window.cjs` +
   `screens.css` on the `--window-*` tokens, in dark and light.

Colours, radii and motion come from `SottoUI/Theme/Tokens.generated.swift`. The overlay uses
`SottoTokens.Overlay.*`, `SottoTokens.Spring.appear | morph | settle`, `Radius.pill | card | box | row | keycap`,
`Shadows.pill`, `Duration.exit | blurStagger | settle`; the window uses `SottoTokens.Window.*` (§4). Never
hard-code a hex value or a duration. (The v2 `Instrument.*`, `Spring.pop | snappy` tokens are gone.)

Content in every mockup is real `@sotto/core` output from `design/examples/examples.json`; lexicon entries are
`lexicons/*.json`. The mockups render on Linux, so **Inter stands in for SF Pro** (use the system font). Glyphs
are Sotto's own UI icons (`design/icons`, generated to `SottoIcons.generated.swift`); app tiles in the mockups
are Simple Icons marks on a tile standing in for the installed app icon: use the real `NSRunningApplication.icon`.

Regenerate: `bun design/app/prototype/sync.ts` (prototype data), `node design/app/render.cjs` (PNGs),
`node design/app/prototype/record.cjs` (video; `--gif=<path> --from=7.9 --to=8.8` for the pill → card close-up),
`node design/app/prototype/trace.cjs` (the frame trace).

---

## 0. Global rules

- **Type: SF Pro (system font) everywhere in the overlay, no mono.** `Font.system(size:weight:)`:

  | Role                                                | Size / line | Weight   |
  | --------------------------------------------------- | ----------- | -------- |
  | Card and question title, error title                | 17 / 22     | semibold |
  | Prompt, what you said, error body, question options | 15 / 21     | regular  |
  | Buttons, agent name, pager count                    | 15 / 20     | medium   |
  | "Show all", hints ("Press Return to insert")        | 13 / 18     | semibold |
  | Question "why" line                                 | 13 / 18     | regular  |
  | Keycap chips (⇥ ↵ 1 2 3)                            | 11 / 14     | medium   |

  `lineSpacing` = line height − 1.2 × size (the `TextStyle.lineSpacing` formula).

- **Yellow** (`Overlay.accent`) only for what Sotto added or a state you set: the added-term underline, the lock,
  the insert check. Never on buttons, focus, selection or links.
- **The overlay is always dark**, in light and dark mode. The window follows the system appearance (§4).
- **Motion is springs** (§2). Every animation is interruptible: a new input retargets from the current value.
  Input never waits on animation (insert pastes first, then animates).
- **One shape, one spring, velocity kept.** Every size change of the overlay (arm, morph, Show all, agent switch,
  pager, fold, shrink) is the same shape retargeting its spring from where it is, at the speed it has. A reversal
  (esc mid-expand) turns around without a stop.
- **Content never reflows.** It is laid out once at its final size and revealed by the growing shape's clip.
- **Blur-in is the signature.** Anything that appears goes from `Overlay.blurIn` (blur 10, opacity 0, scale 0.97)
  to rest on `Spring.appear`; anything that leaves goes to `Overlay.blurOut` (blur 6, opacity 0, scale 0.96)
  over `Duration.exit` (160 ms) with `Easing.exit`. Groups stagger 24 ms, at most five, inside the morph's last
  60%. Never `.blur` large text while the morph runs: blur only the groups as they arrive.
- **Reduce Motion:** every movement becomes a 150 ms cross-fade, no blur, no overshoot (use `Spring.settle` for
  shape changes), static rim at 0.6 opacity, the meter still follows level but with no ripple, underlines appear
  without sweeping. **Reduce Transparency:** no glow; the rim becomes a solid 1 pt `Overlay.stroke`.
- **Copy** here is final. Sentence case, no exclamation marks.
- **Contrast:** every overlay text role is ≥ 4.5:1 on `surface` and `raised`, `onPrimary` on `primary` too; the
  keycap glyph is ≥ 3:1 (tested in `design/build.test.ts`).

---

## 1. Panel architecture (read first)

One `NSPanel`, created once at launch and reused; ordered out when idle (0% CPU: no timers, no audio engine, no
`TimelineView`).

- **Fixed, transparent, sized to the largest state.** Content 560 × 660: the 440 × max-520 card, 48 pt to the left
  of the shape for its glow and shadow, the rest for the shadow below and the rim glow. The shape's
  **bottom-left corner is the anchor** (§1.1) and sits at (48, 48) from the panel's bottom-left; the shape grows up
  and to the right from it (left and up if that would leave the screen, §1.1).
- **Never animate the `NSWindow` frame.** It janks and can't spring. Every state is one SwiftUI shape in a
  `ZStack(alignment: .bottomLeading)` filling the panel: a `RoundedRectangle(cornerRadius: r, style: .continuous)`
  whose `.frame(width: w, height: h)`, `.offset(x:)` and `cornerRadius` are animated model values. Pill → card is
  `withAnimation(SottoTokens.Spring.morph) { shape = .card(size) }`. Content is clipped to the shape
  (`.clipShape(RoundedRectangle(cornerRadius: r, style: .continuous))` on the content `ZStack`, which resizes with
  the frame), so the growing shape reveals it. The card's content inside the clip has a **fixed** frame (440 × H,
  `alignment: .bottomLeading`), so text is laid out once at its final width and never rewraps while the shape
  grows; only the clip moves. Height changes inside the card (Show all, ⇥, ← →) keep the bottom (the pill edge)
  fixed: the transcript box and the prompt are fixed-size views revealed by their own clips.
- `styleMask: [.borderless, .nonactivatingPanel]`, `isOpaque = false`, `backgroundColor = .clear`,
  `hasShadow = false` (the shadow is drawn in SwiftUI so it follows the shape), `level = .floating`,
  `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]`.
- **Hit-test only the visible shape.** Subclass the hosting view; return `nil` from `hitTest(_:)` outside the
  current shape rect (the model publishes it), so the transparent 560 × 660 never blocks the terminal. While it is
  a pill, `ignoresMouseEvents = true`.
- **Key only while a card shows.** `canBecomeKey` is true only for card / question / error. Make it key when the
  card appears so ↵ ⇥ ← → esc 1–3 and ⌘ (flagsChanged) arrive; it must never take focus while listening or
  compiling (the hotkey monitor owns the talk key). As a non-activating panel it never activates the app.
- **Insert pastes first, then animates.** On ↵: resign key, put the text in the previous app (pasteboard +
  synthesized ⌘V, restore the pasteboard after; ⌘↵ also posts Return), _then_ run the fold (§3.6). The fold never
  delays the paste.

### 1.1 Anchor: where the pill appears (AX)

The pill sits next to where the text will go, so you can see where the prompt will land.

1. **Focused element.** `AXUIElementCreateSystemWide()` → `kAXFocusedUIElementAttribute`. If it has a selected
   range, ask `kAXBoundsForRangeParameterizedAttribute` for it (caret rect); else read `kAXPositionAttribute` +
   `kAXSizeAttribute`. Convert from AX (top-left origin) to Cocoa (bottom-left) on the screen that contains it.
   Anchor = **12 pt left of the element's left edge, bottom-aligned with its bottom edge**: the pill's right edge is
   12 pt from the field, its bottom matches the field's bottom. Use the element frame, not the caret, for x; use
   the caret only if the element is taller than 200 pt (a big text view): then bottom-align to the caret line.
2. **No AX frame** (most terminals: Ghostty, Terminal, iTerm report nothing useful): the frontmost window's frame
   (`kAXFocusedWindowAttribute` → position/size, or `CGWindowListCopyWindowInfo` for the frontmost app's layer-0
   window). Anchor = **16 pt inside its bottom-left corner**.
3. **Nothing:** the screen with the mouse, `visibleFrame`, bottom-left of centre: x = midX − 220, y = minY + 24.

Clamp so the pill is 8 pt inside `visibleFrame`. When the card would leave the screen to the right, the shape's x
springs left by the overflow (the prototype does this with the Cursor chat at the right edge); when it would leave
the top, it grows down from the pill's top-left instead (flip the `ZStack` alignment to `.topLeading`, decided when
the card is requested, never mid-morph). Recompute the anchor at arm, not while listening.

---

## 2. Motion tokens

| Spring          | duration / bounce | Use                                                                                        |
| --------------- | ----------------- | ------------------------------------------------------------------------------------------ |
| `Spring.morph`  | 0.42 / 0.12       | the shape: pill ↔ card, every card height change, the fold, the reversal (peak < 1%)       |
| `Spring.appear` | 0.32 / 0.18       | pill appear (circle → pill), every blur-in (a hint of give, ~1–3%)                         |
| `Spring.settle` | 0.32 / 0          | small things that must not wobble: label swaps, hint, pill → circle, chips, capsule widths |

In SwiftUI each is `.spring(duration: d, bounce: b)` (`SottoTokens.Spring.morph` is that `Animation`; raw values in `SottoTokens.Spring.Params.morph`); `response` and
`dampingFraction` are derived (= d and 1 − b) for code that needs them. Exits: `Duration.exit` 160 ms,
`Easing.exit`, to `Overlay.blurOut`. The meter and rim run at display rate (`TimelineView(.animation)`),
interpolating the 30 Hz level samples, never stepping.

### 2.1 Proof: the frame trace

`NODE_PATH=$(npm root -g) node design/app/prototype/trace.cjs --seconds=58` runs the tour in real time in
Chromium (2x) with a CDP trace, and counts frames and main-thread work inside each morph (the windows come from
`performance.mark` in the prototype). v3.2: 22 morphs (arm, expand, Show all, pager, collapse, shrink, the
reversal, question, error), 816 frames, 768 presented, **0 dropped, 0 layout, 0 paint**, longest main-thread task
3.9 ms. The
prototype gets there by animating only transforms and opacity: the shape is built from slices (four scaled discs
and two scaled rects, the hairline from four quarter-arcs and four lines), the reveal is a counter-scaled mask,
and nodes are removed only after a morph ends. SwiftUI's equivalent is the fixed-frame content and animated
clip of §1.

**Blur-in modifier** (use for every appearing view):

```swift
struct BlurIn: ViewModifier {
  let shown: Bool
  func body(content: Content) -> some View {
    let p = SottoTokens.Overlay.blurIn
    content
      .blur(radius: shown ? 0 : p.radius)
      .opacity(shown ? 1 : p.opacity)
      .scaleEffect(shown ? 1 : p.scale)
  }
}
// in: withAnimation(SottoTokens.Spring.appear.delay(d)) { shown = true }
// out: a transition built from Overlay.blurOut, .animation(.easeIn(duration: Duration.exit))
extension AnyTransition {
  static var sottoBlur: AnyTransition {
    .asymmetric(insertion: .modifier(active: BlurIn(shown: false), identity: BlurIn(shown: true)),
                removal: .modifier(active: BlurOut(shown: false), identity: BlurOut(shown: true)))
  }
}
```

`BlurOut` is the same with `Overlay.blurOut`. Use `.transition(.sottoBlur)` on views that come and go, and the
modifier with explicit delays where content must stagger.

---

## 3. The overlay

### 3.1 Surface

Fill `Overlay.surface` (pure black). 1 pt `Overlay.stroke` hairline inside the edge (`strokeBorder`). Shadow
`Shadows.pill` (0 8 24, black 45%) on the shape, so it follows the morph. Radius `Radius.pill` (20) as a pill,
`Radius.card` (24) as a card, always `.continuous`.

### 3.2 The pill (`overlay-1-pill`, `-2-listening`, `-3-locked`, `-4-compiling`)

Vertical capsule, **40 wide**. Height: hold mode 112, locked (hands-free) 140. Top → bottom, centred on x = 20:

1. **Target app icon**, top 11 pt: `NSRunningApplication.icon` of the app you are dictating into, drawn at the
   size below. It says where the prompt will land.
2. **Dot meter**: 8 dots in a column, centred between the icon and the bottom padding (10 pt; locked: the lock).
   Each dot is a `Capsule` of fixed height whose width follows level; `Canvas` inside `TimelineView(.animation)`
   while the pill is visible.
3. **Locked only:** `lock.fill`, 14 × 16 pt (~13 pt symbol), `Overlay.accent`, bottom 12 pt.

**The meter (v3.2, DIRECTION-v3 §15)**, all numbers `SottoTokens.Meter.*`: 8 bars, 2.5 thick, 5 pitch, at rest
2.6 wide, at most 20; each bar a capsule that stretches symmetrically from the pill's centre line, filled with a
soft white gradient (`#E9E9EC` → white → `#DEDEE2`) and a faint glow (`Meter.glow`, 35%). Pipeline, at display
rate (120 Hz on ProMotion) in a `TimelineView(.animation)` `Canvas`, drawn only while the pill shows its bars:

1. **Envelope**: input RMS (`pow(x, 0.8)`, 0…1) through an attack/release follower, `Meter.attack` 25 ms,
   `Meter.release` 140 ms (one-pole: `k = 1 − exp(−dt/τ)`), pushed into a 1 s ring buffer at 120 Hz.
2. **Band signal**: bar _i_ reads the envelope from `|i − 3.5|·Meter.travel` (28 ms) ago, so a wave travels out
   from the middle; times `env(i)` (0.45 0.65 0.85 1 1 0.85 0.65 0.45) and a slow per-band texture
   `0.7 + 0.3·sin 2π(f_i·t + 0.61·i)` (f = 1.9, 2.6, 1.3, 2.2, 1.7, 2.9, 1.5, 2.4 Hz), times `Meter.gain` (1.25),
   clamped, then `^1.15`.
3. **Spring**: each bar's width chases `rest + (max − rest)·level` on its own critically damped spring
   (`Spring.meter`, 0.12 s, no bounce): no overshoot, no jitter, never snapping to zero.
4. **Breathing** at silence: `+ Meter.breathe·(0.5 − 0.5·cos 2π(t/Meter.breath − 0.07·i))·quiet`, a 2.6 s
   swell passing down the column, faded out as the voice comes in (`quiet = clamp(1 − 6·level)`); opacity
   `0.5 + 0.5·min(1, 1.4·level)` (+ 12% of the breath). Off under Reduce Motion.

**The wake** (arm): the Settle mark's wave appears in the pill's centre, swings once from −18° past rest on
`Spring.swing`, pulls into its point (the point slides to the centre), and the point splits into the eight bars,
which fan out from the centre on `Spring.settle` (all within 600 ms; under Reduce Motion the bars fade in).

**Rim glow** while listening (the liquid-colour moment; nowhere else uses it):

```swift
let rim = AngularGradient(colors: SottoTokens.Overlay.rim.map(\.color) + [SottoTokens.Overlay.rim[0].color],
                          center: .center, angle: .radians(angle))
shape.strokeBorder(rim, lineWidth: Overlay.rimWidth)                 // 1.5 pt, replaces the hairline
     .opacity(rimOpacity * 0.88)
shape.stroke(rim, lineWidth: 6).blur(radius: Overlay.rimGlowRadius)  // the glow copy, behind the fill
     .opacity(Overlay.rimGlowOpacity * rimOpacity)
```

Draw order, back to front: glow copy, shadowed black fill (it hides the glow's inner half), hairline at
`1 − rimOpacity`, rim stroke. `angle` turns once per `Overlay.rimTurn` (5 s), twice as fast while compiling;
drive it from the `TimelineView` date, not an animation. `rimOpacity = 0.35 + 0.65·min(1, 1.15·peak)` where peak
is the loudest dot's level (`Overlay.rimIdleOpacity` at silence), animated on `Spring.settle`. The stroke sits at
88% so the pastel stops stay soft on black.

**Compiling** (after release): the dots stop following voice and run a brightness wave top → bottom: dot _i_'s
opacity `0.35 + 0.65·(0.5 − 0.5·cos 2πφ)^1.6`, `φ = frac((t − t0 − 0.09·i) / Overlay.compileWave)` (1.1 s loop,
90 ms between dots), width at rest. The rim keeps turning at 2× and holds 0.6 opacity. No text in the pill.

### 3.3 Pill motion

| Moment                     | What moves                                                                                                                                                    | Animation              |
| -------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------- |
| Arm (key down)             | shape starts as a 40 pt circle at the anchor (h = 40) and stretches to 112 (140 locked); the panel fades in; icon blurs in at 80 ms, dots at 104 ms, lock 128 | `Spring.appear`        |
| Speech                     | dots and rim follow level (3.2)                                                                                                                               | per-dot springs        |
| Double-tap the talk key    | locks hands-free: the pill re-arms at 140 with the lock; tap once to finish                                                                                   | `Spring.appear`        |
| Release / finish           | dots switch to the compile wave, rim 2×                                                                                                                       | `Spring.settle` on rim |
| Cancel (esc, or too short) | icon, dots, lock blur out; shape shrinks to the 40 pt circle; the panel fades from 100 ms                                                                     | exit + `Spring.settle` |

### 3.4 Pill → card (the morph) (`overlay-5-card`, PNGs 6–9)

One shape: the frame springs from 40 × 112 to 440 × h, radius 20 → 24, on `Spring.morph`, from the anchor
(bottom-left fixed). The pill's icon and dots blur out as it starts. Card content blurs in, staggered over the
morph's last 60%: header at 168 ms, transcript box 192, prompt 216, pager 240, footer 264 (`0.4·d + 0.024·i`);
the hint 840 ms after the morph starts on `Spring.settle`. Added-term underlines draw in from 620 ms (3.5).
**Reversal:** esc before the morph settles retargets the same spring to the pill frame from its current size and
velocity (the tour does this at 25.9 s), then the pill shrinks to the circle and the panel fades.

### 3.5 The card (`overlay-5-card`, `-6-card-codex`, `-7-insert-and-send`, `-8-pager`, `-9-card-cursor`)

Width 440, radius 24, padding 20, height hugs content, **max `min(520, 60% of visibleFrame.height)`**.
Vertical layout: 20 · header 32 · 16 · transcript box · 16 · prompt · 12 · hint 18 · 12 · footer 36 · 20.

- **Header** (32): left, the **pager** capsule `‹ 3 / 3 ›`: `Overlay.raised`, height 32, radius 16, padding 0 10,
  `chevron.left` / `chevron.right` 12 pt semibold in `textTertiary` (disabled at the ends: 40%), count 15 medium
  white, min width 44, 10 pt gaps. It pages through the last 10 compiles, newest last (opens on the newest).
  Right: **close**, a 28 pt `raised` circle, `xmark` 12 pt semibold white, 2 pt down so it centres on the pager.
- **What you said**: a `raised` box, `Radius.box` (14), padding 14 16, 15/21 in `Overlay.textTranscript`,
  `lineLimit(3)`. If it truncates, "Show all" (13 semibold white) sits at the bottom right over a 44 pt
  left-to-right fade of the box colour; clicking it expands the box on `Spring.morph`. This is the cleaned
  transcript (`DictationCleaner`), not the raw ASR.
- **The prompt**: the string exactly as returned, 15/21 white, plain SF Pro, its own line breaks kept. A blank line
  is an 8 pt gap; `- ` bullets hang (continuation lines indent by the width of `- `). **Added terms** (the first
  occurrence of each `TermUse.term`) stay white with a 1.5 pt `Overlay.accent` underline, radius 1, 3 pt below the
  baseline (17 pt from the line top), no skip-ink. **Implementation:** lay the text out once with TextKit 2
  (`NSTextLayoutManager`) at 400 pt to get visual lines and each term's x-range per line, render each visual line as
  its own non-wrapping `Text` in a `VStack(spacing: 0)`, and each underline segment as a `Capsule` that scales x
  0 → 1 from its leading edge (`.scaleEffect(x:anchor: .leading)`). Sweep: 240 ms per term split across its
  segments, 80 ms between terms, `Easing.out`, starting 620 ms after the morph begins. Past the max height the body
  scrolls (`ScrollView`, no indicators until scrolled) and its bottom 28 pt fades out with a `LinearGradient` mask;
  never clip a line hard.
- **Hint**: "Press Return to insert", 13 semibold white, right-aligned, blurs in once per card ~400 ms after
  settle, blurs out on the first key and does not come back for that card.
- **Footer** (36):
  - **Agent pill**: `raised` capsule, height 36, padding 0 6 0 14: the agent name (15 medium white; "Claude Code",
    "Codex", "Cursor", "Gemini") + 8 pt + a `⇥` keycap chip (height 22, min width 26, padding 0 6,
    `Radius.keycap`, `raisedHover` fill, 1 pt `stroke` inset, glyph 11 medium `textSecondary`). Its width follows
    the name on `Spring.settle`. Click or ⇥ cycles Claude Code → Codex → Cursor → Gemini (⇧⇥ back) with the
    zero-call re-render (`compile.retarget`).
  - **Icon buttons**, right-aligned before the primary: three 30 pt hit circles, 6 pt apart, glyphs 18 pt at white
    90%, hover / pressed `raised` circle: `doc.on.doc` (copy), `arrow.clockwise` (recompile), `text.quote` (insert
    what I said; same as ⌥↵).
  - **Primary**: 14 pt after the icons, white capsule (`Overlay.primary`), height 36, padding 0 8 0 18: "Insert"
    15 medium `onPrimary` + 12 pt + a `↵` chip (`keycapOnPrimary` fill, `Radius.keycap`, glyph 11 medium
    `keycapOnPrimaryText`). **Holding ⌘** swaps the label to "Insert and send" (blur cross-fade, the capsule width
    on `Spring.settle`); release swaps back.

**Card motion**

| Moment                        | What moves                                                                                                                                                                         | Animation                       |
| ----------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------- |
| ⇥ / ⇧⇥ (`-6-card-codex`)      | agent name blur cross-fades; the prompt blur cross-fades (old out to blur 6 over 160 ms, new in at 60 ms, blur 6 → 0, no scale); card height follows; underlines present, no sweep | `Spring.settle`, `Spring.morph` |
| ← → pager (`-8-pager`)        | the count, the transcript box (40 ms) and the prompt (60 ms) blur cross-fade to that compile; its agent is shown; height follows                                                   | same                            |
| Show all (S, or click)        | the transcript box grows to its full text on `Spring.morph`; the prompt moves down with it; the card grows from its top; nothing rewraps                                           | `Spring.morph`                  |
| ⌘ held (`-7-insert-and-send`) | primary label swaps                                                                                                                                                                | `Spring.settle`                 |
| Copy / recompile              | the button's `raised` circle flashes 350 ms; recompile folds to the compiling pill (3.6, without the check) and morphs back when the new compile lands                             | `Spring.morph`                  |
| esc / close                   | content blurs out, the shape folds back to the pill (from wherever it is), shrinks to the circle at 380 ms, the panel fades at 480 ms                                              | `Spring.morph`, `Spring.settle` |

### 3.6 Inserted (`overlay-12-inserted`)

**The point flies to the caret (v3.2):** on insert the pill's check appears, then a 10 pt yellow point (the mark's
point, with a soft glow) leaves the check and travels a quadratic curve to the text caret (`AXBoundsForRange`)
over `Duration.fly` (460 ms, ease 0.45 0 0.2 1); at the caret a ring opens and the caret glints once while the
pill folds away. Skipped under Reduce Motion (the text lands, the pill fades).

1. Paste (1, above). 2. All card content blurs out; the shape folds back to the 40 × 112 pill at the anchor on
   `Spring.morph` (reverse morph; x returns if it had shifted). 3. The app icon blurs in at 140 ms and a
   `checkmark` (16 pt, bold, `Overlay.accent`) blurs in at 200 ms where the dots were, from scale 0.5. 4. After
   800 ms the check and icon blur out; at 900 ms, once they are mostly gone, the shape shrinks to the 40 pt circle on
   `Spring.settle` (the clip must never cut through a glyph). 5. At 1.05 s the panel blurs out. With "Review before inserting" off, compiling goes straight to steps 1, 3–5 from the pill.

### 3.7 Question (`overlay-10-question`)

Same morph into a 440-wide card. Close at top right (20, 20). Title 17/22 semibold white, 340 wide, top 22; 4 pt;
why it matters 13/18 `textSecondary`, 360 wide; 14 pt; options as `raised` rows, height 44, `Radius.row` (12),
6 pt apart, 400 wide: a number keycap (the `⇥` chip style) 11 pt in, 12 pt, then the option 15/19 regular white
(wraps to two lines if needed; the row grows). Hint "Say it or press 1–3" (13 semibold, right) 8 pt under the
rows. Rows stagger in 24 ms apart. Speak the answer (`AnswerMatcher`) or press 1–3: the chosen row fills with
`raisedHover` over 120 ms, holds 320 ms, then the card folds back to the compiling pill and the compile continues
with the answer.

### 3.8 Error (`overlay-11-error`)

A 380-wide card. Close (16, 16). Head at top 20, 340 wide: the SF Symbol 20 pt in `Overlay.danger`
(`mic.slash` for audio, `exclamationmark.triangle` otherwise) at the left, the title 17/22 semibold white
beside it (32 pt in, 40 pt clear of the close button); body 15/21 `textSecondary` below the title at the same indent. For audio problems, 18 pt below: a **playback row** (height 28): a 28 pt white circle with
`play.fill` in black, 12 pt, then the recording's waveform as 3 pt bars, 3 pt apart, in `meterIdle`, max 20 tall,, height from the
recording's RMS (3 pt floor). 18 pt, then the fix: a full-width white capsule, height 44, 15 medium black. 20 pt
padding below. Copy:

| Case                        | Title                         | Body                                                                                                 | Fix                 |
| --------------------------- | ----------------------------- | ---------------------------------------------------------------------------------------------------- | ------------------- |
| Nothing heard               | Sotto didn't hear anything    | Nothing came through the microphone. Play the recording back, then check which input Sotto is using. | Check microphone    |
| Model timeout / unreachable | `<Provider>` didn't answer    | It didn't respond within 20 seconds. Try again, or insert what you said as it is.                    | Try again           |
| Bad key (401/403)           | `<Provider>` rejected the key | Check the key in Settings, or pick another model.                                                    | Open model settings |
| No model configured         | No model reachable            | Sotto needs a local model, an API key or Sotto Cloud to write prompts.                               | Open model settings |
| Insert failed               | Couldn't type into `<app>`    | Copy the prompt and paste it yourself.                                                               | Copy prompt         |

Prefer the daemon's `CompileError` message and next step when present. The playback row only appears for audio
cases. Errors stay until a key, a click or 8 s. No shake.

### 3.9 Keys

Talk key (fn by default; the prototype uses Space): hold to talk, release to compile; **double-tap to lock
hands-free, tap once to finish**. With a card: ↵ insert · ⌘↵ insert and send · ⌥↵ insert what I said (no compile) ·
⇥ / ⇧⇥ next / previous agent · ← → previous / next compile · C copy · R recompile · esc dismiss (the entry stays in
History). Question: 1–3 or speak. Error: ↵ runs the fix, esc dismisses.

VoiceOver: announce "Listening, Ghostty" on arm, "Writing the prompt" on release, then the card title or first line
of the prompt; the pager is "Prompt 3 of 3"; added terms are read with "added term" after them.

---

## 4. The window (`window-*.png`, dark and light)

Dark by default; follows Light / Dark / System (Settings → General → Theme). Window 1080 × 760 by default, min
900 × 620, full-size content view, hidden title, traffic lights at (20, 18). Colours are `SottoTokens.Window.*`
light/dark pairs (CSS `--window-*`):

| Role                                      | Dark                            | Light                         |
| ----------------------------------------- | ------------------------------- | ----------------------------- |
| `sidebar`                                 | `#000000`                       | `#F5F5F7`                     |
| `content` (+ `contentEdge`, 1 pt inset)   | `#000000` (+ white 7%)          | `#FFFFFF` (+ black 8%)        |
| `card` / `cardHover`                      | `#0A0A0B` / `#111113`           | `#F5F5F7` / `#EDEDF0`         |
| `cardEdge` / `cardHighlight` (v3.2)       | white 7% / white 5% (top, 1 pt) | black 6% / none               |
| `control` (pop-ups, segment thumb)        | `#2C2C2E`                       | `#FFFFFF`                     |
| `selection` (sidebar row), `line`         | white 8%                        | black 6%, 8%                  |
| `text` / `textSecondary` / `textTertiary` | white / white 56% / white 50%   | black / `#48484D` / `#636368` |
| `textQuiet` (decoration only, v3.2)       | white 36%                       | `#8E8E93`                     |
| `primary` / `onPrimary`                   | white / black                   | black / white                 |
| `accent` (added-term underline only)      | `#F8D849`                       | `#E8C21E`                     |
| `success` (status dots)                   | `#30D158`                       | `#248A3D`                     |
| `toggleOff`, `sheet`, `scrim`             | `#2C2C2E`, `#0A0A0B`, black 70% | `#E5E5EA`, white, black 20%   |

**v3.2 depth and type (DIRECTION-v3 §10–13).** Dark mode is true black: no grey haze, no border on everything;
a card is its fill, a 1 pt `cardEdge` and a 1 pt `cardHighlight` on its top edge, in one shape. Display text
(the headline, stat numbers, card titles, page and pane titles, section heads) is **Syne** (`DisplayFont`,
registered from `Resources/Fonts`) and in dark mode glows (`SottoTokens.Glow.display`: white 22% at 18 px over
white 30% at 2 px); body text never glows. One accent bloom (`SottoTokens.Bloom`: `#F8D849` into `#E9A23B`, 12%,
blur 120, 640 pt, drifting a few percent over 40 s, parallax 0.25 with scroll) sits behind the top of Home and of
the settings sheet, nowhere else. Auras (`SottoTokens.Aura`, `design/auras`) sit behind feature cards only: the
next set-up card, the plan card, an expanded history card's header, onboarding; blurred 28, saturated 1.35×,
under `aura.scrim`, with white text on them in both modes. Agent tints (`SottoTokens.Agent.*`) colour only the
agent chip and a faint wash on its Agents card.

Text roles pass 4.5:1 on `content`, `card`, `cardHover`, `sidebar` and `sheet` in both modes (`build.test.ts`).

**Structure.** Sidebar 220 wide (`sidebar`), 12 pt side padding. Content panel inset 10 pt from the top, right and
bottom edges, radius 16 continuous, `content` fill, a 1 pt `contentEdge` stroke drawn over its content; its
content scrolls inside it with 40 / 44 pt padding (top / sides). Type is SF Pro: page title 26 regular (−0.5
tracking); section heads 15 semibold (Home) or 15 medium `textSecondary` (pages); body 15; secondary 13;
captions 12. Cards are `card`, radius 16. Primary buttons are `primary` capsules with `onPrimary` text; other
buttons are `control` capsules with a `line` hairline, 30 tall, 13 medium. Switches are the system `Toggle`
tinted `primary` (white on, black thumb in dark). Yellow only for added-term underlines.

**Sidebar** (every `window-*` PNG): the lockup (`design/logo/lockup-*.svg`, 22 tall) 26 pt under the lights;
nav rows Home · Agents · Lexicon · Shortcuts (34 tall, radius 9, 18 pt SF Symbol in `textSecondary` + 14 pt
label; selected: `selection` fill, label medium, symbol `text`). ⌘1–⌘4 switch. Bottom: the plan card (`card`,
radius 14, padding 14: "Your own model" + the model in 12 `textSecondary`, and a "Try Sotto Cloud" capsule; with
Sotto Cloud it shows the quota left as a 4 pt bar and "N prompts left this month") and the account row (30 pt
initials circle, name 13 semibold, email 12, a gear that opens Settings; ⌘, too).

**Home** (`window-home`, `window-home-history`):

- Headline "Hold `fn` to prompt" (Syne 30/600, glowing; the key is a raised `card` capsule in SF) and the
  detected agents' app icons, 30 pt, overlapping 6 pt, each ringed 2.5 pt in `content` (`NSWorkspace` icons).
  Below, 15 `textSecondary`: "Anywhere else, it types what you say."
- Stats, no box: four equal columns, the number in Syne 40/600 with `lnum tnum`, glowing, then "Prompts
  written" (13: the noun in `text`, the verb in `textSecondary`). Computed from history (`HistoryStats`), never
  estimated; a column with nothing yet shows "–". They count up once per launch (§ motion below).
- Set up: head + "2 of 4 done" (13, right). Four cards in a row (gap 12, min height 172, padding 14 16): the step
  number 12 `textTertiary`; at right a 18 pt `primary` check circle when done or a "Next" chip on the next one;
  22 pt below, the symbol 20 `textSecondary`, then title 15 medium (done: `textSecondary`) and one 12 pt line.
  The next card carries the aura (`AuraImage(seed: "setup")`) with white text and a white-14% "Next" chip. 01
  Talk to your agent once · 02 Choose your model · 03 Connect GitHub (the GitHub mark) · 04 Pick your default
  agent. The check is a `success` circle whose stroke draws itself; the section folds away (`Spring.morph`) a day
  after the last tick.
- **History (v3.2, DIRECTION-v3 §14).** Head (Syne 17) and a search capsule "Search N entries". Filter chips:
  All · Prompts · Dictation, a hairline, then one chip per agent seen (its mark + name); each shows its count;
  the selected chip is `primary` and its highlight slides between chips (liquid, below). Day headers (12
  semibold `textSecondary`, a hairline, the day's count in `textTertiary`) are sticky: the current day pins to
  the top of the panel over a `content` fade.
  - A **prompt card** (`card`, raised, radius 16, padding 16 18, 8 apart): left column 58 wide with the time (12
    `textTertiary`) and the real target app icon (22). Body: what you said as a quoted line (14/20, white 64%,
    two lines, a Syne “ hanging in the margin), a 1 pt connector, the prompt's first sentence (15/21 medium,
    `text`, two lines) and its next line (13 `textSecondary`, one line). Then the added-term chips (12 medium,
    `text`, a 1 pt accent outline: yellow because Sotto added them) and the agent chip (its mark in `text` +
    name in the agent tint, on the tint at 13%). Meta: "74 → 155 words · inserted · Claude Code in pool-hall"
    (12 `textTertiary`, tabular).
  - A **dictation** is a compact 40 pt row, no card: time, the app icon (18), "Typed in Notion"
    (`textSecondary`), then the text on one line (white 64%). A silent recording: "Nothing heard · Try again".
  - **Expanding** springs the card open in place on `Spring.morph`: the card (one shape that owns its clip,
    shadow and stroke) first lets its collapsed content go (90 ms), grows, and only once it is larger than the
    new content does that arrive: the aura header first (`AuraImage(seed: agent)`, 104 tall, the agent chip on
    white 14%, the time and app at right, the example's title in Syne 22 glowing; in dark it melts into the
    card), then said, connector, the full prompt (14/21, added terms underlined), the term chips popping, the
    meta line, and the actions: retarget tabs with brand marks (Claude Code · Codex · Cursor · Gemini CLI;
    re-renders), Copy, a primary "Insert again" and the ⋯ menu (per-app override). Collapse runs the same in
    reverse: content fades out first, then the card shrinks.

**Agents** (`window-agents`): title + one line; the Default agent row (pop-up with the agent's icon); a 2 × 2
grid of agent cards (`card`, padding 18): 32 pt icon, name 17 semibold (+ "Default" chip), the format in 13
`textSecondary` (XML tags · Markdown · Cursor rules · Constraints first), a three-line mono sample of that format
(11.5/17, on `content`, radius 10), then "Model" and the target-model pop-up (Claude Opus 5.5, GPT-6.3, Any model,
Gemini). Below, "How prompts are written": Ask one question when it changes what gets built · Add a Done when
section · Keep my wording verbatim where possible (switches, with one line each).

**Lexicon** (`window-lexicon`): title + one line, a full-width search capsule and "Add a term"; "Your terms"
first (your spellings and names), then "Expert terms" with field chips (`card` capsules; selected `primary`,
count at 60%) and the rows in one group. A row: term 15 medium, definition 13 `textSecondary`; the open row adds
Settles / Then the agent / How people say it (alias capsules) / Used when the repo has.

**Shortcuts** (`window-shortcuts`): groups Talk (Hold to talk `fn`; Hands-free `fn` twice) and On the card
(Insert ↩ · Insert and send ⌘↩ · Insert what I said ⌥↩ · Switch agent ⇥). The recorder is a `control` well
(32 tall, min 84) of `card` keycaps; click, press the new keys, esc cancels.

**Settings sheet** (`window-settings-*`): a sheet over the dimmed window (`scrim`), 860 wide, 56 pt from the
window's top and bottom, radius 20, `sheet` fill, `contentEdge` stroke. Left column 230: "Search settings" and
General · Dictation · Models · Context & privacy · Account. Right: the pane title 20 semibold and a close button;
grouped rows in `card` groups (radius 16, 18 pt side padding, rows ≥ 66 tall, 14 pt vertical padding): title 15,
description 13 `textSecondary`, control at right.

- General: Launch at login · Sounds; Appearance → Theme (Light · Dark · System segmented); Card → Review before
  inserting · Explain added terms.
- Dictation: Speech to text → "Parakeet, on this Mac" (NVIDIA Parakeet TDT 0.6B v3 via FluidAudio) with the
  download row (a 220 × 4 bar in `text` on `toggleOff`, "Downloading · 372 of 600 MB", Pause), "Until it's ready"
  (Apple's recogniser, status "In use"), Engine pop-up; then Language · Remove filler words · Microphone.
- Models: Compile with (Auto · …); On this Mac (Ollama, LM Studio as detected, with status dots); Providers
  (keys in the Keychain, Tested / Add key) and Sotto Cloud (Sign in).
- Context & privacy: Agent sessions · GitHub issues · Open files and repo; What is sent where (Speech, Prompts,
  Telemetry: None); History → Clear history….

**Motion in the window (v3.2, §15):** navigation swaps the panel's content with a 120 ms cross-fade (no slide);
the sheet rises 12 pt and fades in on `Spring.morph` (scrim on `Spring.settle`). The moments, each under 600 ms
and each skipped under Reduce Motion (the end state is set at once):

- **Count-up**: the stats count from 0 over `Duration.countUp` (560 ms, ease-out), 40 ms apart, once per launch.
- **Self-drawing check**: a set-up check's circle pops on `Spring.pop` and its stroke draws over
  `Duration.checkDraw` (420 ms); the aura moves on to the next card (320 ms cross-fade).
- **Liquid selection**: the sidebar highlight, the settings nav and the history filter highlight move as two
  edges on `Spring.liquid`: the leading edge on a 62%-response copy of it, the tail on the spring itself, so the
  highlight stretches toward its target and its tail catches up.
- **Staggered history cards**: entering cards fade and rise 12 pt, `Duration.cardStagger` (32 ms) apart.
- **Popping term chips**: in an expanded card the added-term chips scale from 0.6 on `Spring.pop`, 60 ms apart.
- **Brand flip**: switching agent (retarget tabs, ⇥ on the overlay card) turns the agent mark edge-on, swaps it
  and turns it back (rotateY, response 0.26, damping 0.86); the tint, the aura and the prompt follow.
- **Filters**: rows that leave fade out first (90 ms), then fold on `Spring.morph`; rows that come back unfold,
  then fade in.

See `motion/window-v3.mp4`.

---

## 5. Review checklist

- [ ] The panel frame never animates; pill ↔ card is one SwiftUI shape on `Spring.morph`, clipped content.
- [ ] Card content has a fixed frame inside the clip: nothing rewraps while the shape grows or reverses.
- [ ] Esc mid-expand reverses the same spring without a stop; height changes keep the pill edge fixed.
- [ ] Clicks pass through outside the visible shape; the panel is key only with a card up.
- [ ] Text is pasted before the fold starts.
- [ ] The pill appears beside the focused field (12 pt left, bottom-aligned), else 16 pt inside the window.
- [ ] The rim is an `AngularGradient` stroke plus a blurred copy, turning, opacity on level; nowhere else.
- [ ] Every appearing view blurs in; every leaving view blurs out; groups stagger 24 ms in the morph's last 60%.
- [ ] Yellow only on added-term underlines, the lock and the insert check.
- [ ] No hex literals or durations in SwiftUI; all from `SottoTokens`.
- [ ] Reduce Motion, Reduce Transparency, light and dark desktops, VoiceOver for every state change.
- [ ] Window colours only from `SottoTokens.Window.*`; the window follows Light / Dark / System.
