# Direction v3: Willow-grade overlay (software first)

Owner: orchestrator. The user rejected v2's look ("I hate it") and the brand v3 board was stopped before it
produced anything. They sent four screenshots of Willow's Mac app and said: make it look more like Willow; the
beauty, movement, liquid fluid feel and colours are what they want. Website is frozen (see bottom). This file
replaces DIRECTION-v2's _look_ everywhere; v2's state machine, keys, zero-call retarget, ⌥ insert-as-said,
auto-insert setting and lean rules stay.

Reference screenshots (the user's own captures of Willow): `/tmp/claude-0/s/388841438834/scratchpad/willowapp/1-4.png`
(+ zoom `pills.png`). Match their _quality and feel_; do not copy Willow's copy text, logo or assets.

## Palette (dark only for the overlay, always)

| role                                         | value                                                                                |
| -------------------------------------------- | ------------------------------------------------------------------------------------ |
| surface                                      | `#000000` (pure black)                                                               |
| surface stroke                               | white 14% hairline (1 px)                                                            |
| raised (transcript box, chips, icon buttons) | `#1C1C1E`                                                                            |
| raised hover / keycap fill                   | `#2C2C2E`                                                                            |
| text                                         | `#FFFFFF`                                                                            |
| text secondary                               | `#A1A1A6`                                                                            |
| text tertiary                                | `#6E6E73`                                                                            |
| accent (lock, added-term underline, success) | `#F8D849`                                                                            |
| danger (mic-off glyph)                       | `#FF453A`                                                                            |
| primary button                               | fill `#FFFFFF`, text `#000000`                                                       |
| rim (listening glow)                         | conic: `#F58BD9` pink → `#A88CFF` lavender → `#79D2F2` cyan → `#F4E8B8` cream → pink |

Type: SF Pro everywhere in the overlay (no mono). Titles 17 semibold, body/prompt 15/21 regular, buttons 15
medium, captions 13 medium, keycap 11 medium.

## 1. The pill (listening, compiling, locked)

Vertical capsule. **40 pt wide**, height hugs content (hold mode 112, locked 140), radius 20, black, 1 px
white-14% stroke, shadow `0 8 24 black/45%`.

Top → bottom, centred, 10 pt top/bottom padding:

1. **Target app icon**, 24×24, the real `NSRunningApplication.icon` of the app you are dictating into
   (Terminal, Ghostty, iTerm, Cursor, …). This is how Sotto shows where the prompt will land.
2. 14 pt gap, then the **dot meter**: 8 dots in a column, 3 pt dots, 6 pt pitch. Each dot is a capsule whose
   _width_ grows with voice level: `w = 3 + 11·level·env(i)`, `env` peaks in the middle dots (0.45, 0.65, 0.85,
   1, 1, 0.85, 0.65, 0.45); height stays 3. Opacity `0.45 + 0.55·level·env(i)`. Level is smoothed RMS
   (attack 50 ms, release 180 ms) with a small per-dot phase offset so it ripples like liquid rather than
   pumping in sync. Silence: all dots 3 pt, white 45%.
3. Locked (hands-free) only: 14 pt gap, `lock.fill` 18 pt in accent yellow.

**Rim glow** while voice is detected: a 1.5 pt conic-gradient stroke (palette above) replacing the grey stroke,
plus the same gradient blurred 8 pt at 35% outside it. The gradient rotates (one turn per 5 s); its opacity
follows level (0.35 at silence, 1 at speech). This is the "liquid colour" moment; nowhere else uses it.

**Position:** next to where the text will go. Use AX: the focused element's frame (or the caret rect via
`kAXBoundsForRangeParameterizedAttribute` on the selected range when available); place the pill 12 pt to the
left of that frame's left edge, bottom-aligned with it, clamped on screen. If AX gives nothing (many terminals),
anchor to the frontmost window: 16 pt inside its bottom-left corner. Last resort: screen bottom-left of centre.
The card (below) grows from the same anchor.

**Compiling:** dots stop following voice and run a soft brightness wave top→bottom (1.1 s loop, each dot 0.35→1
opacity, 90 ms offset); the rim keeps rotating at 2× speed with opacity 0.6. No text in the pill.

## 2. The card (ready)

Grows out of the pill: the pill's frame springs to the card's frame (width 40→440, radius 20→24) as one shape,
and content blurs in. Pure black, radius 24, 1 px white-14% stroke, padding 20, width 440, height hugs (max
min(520, 60% of screen)).

- **Header** (height 32): left, a pager capsule `‹ 1/3 ›` (`#1C1C1E`, height 32, radius 16, chevrons text
  tertiary, count 15 medium white) to step through recent compiles (the last 10); right, a close button (28 pt
  circle `#1C1C1E`, `xmark` 12 pt semibold white).
- 16 pt, then **what you said**: a `#1C1C1E` box, radius 14, padding 14 16, 15/21 text in white 75%, max 3 lines
  then a "Show all" text button.
- 16 pt, then **the prompt**: 15/21 white, plain SF Pro, structured with real line breaks and "Done when:" lists
  as-rendered for the target. Added lexicon terms keep white text with a 1.5 pt accent underline (offset 3) that
  draws in left→right after the text lands. Scrolls inside the card past the max height with a 28 pt bottom fade;
  never clip a line hard.
- Flexible space, then a right-aligned hint, 13 semibold white: "Press Return to insert" (fades in 400 ms after
  the card settles, fades out on any key).
- 12 pt, then the **footer** (height 36): left, the agent pill (`#1C1C1E` capsule, padding 0 6 0 14): agent name
  15 medium white ("Claude Code") + a keycap chip `⇥` (`#2C2C2E` fill, white 14% stroke, radius 6, 11 medium
  text secondary); clicking or ⇥ cycles Claude Code → Codex → Cursor → Gemini with a zero-call re-render (body
  cross-fades with a 6 pt blur). Right: three 18 pt line icon buttons, 14 pt apart, white 90%, hover `#1C1C1E`
  circle: copy, `arrow.clockwise` (recompile), `text.quote` (insert what I said; same as ⌥↵). Then 14 pt and the
  **primary**: white capsule, height 36, padding 0 8 0 18, "Insert" 15 medium black + keycap chip `↵` (light grey
  fill `#E5E5EA`, radius 6, 11 medium `#6E6E73`). ⌘↵ inserts and sends; holding ⌘ changes the label to "Insert
  and send".

**Question** (ambiguity): same card; title 17 semibold white, one line of secondary text, then options as
`#1C1C1E` rows (height 44, radius 12, number keycap on the left); speak or press 1–3.

**Error** (Willow's error card is the model): mic-off or relevant SF Symbol 20 pt in danger red, title 17
semibold ("Sotto didn't hear anything", "No model reachable", …), body 15 secondary, then for audio problems a
playback row (28 pt white play circle + the recording's dot waveform in white 45%), then a full-width white
primary capsule (height 44) with the one fix ("Check microphone", "Open model settings"), close button top right.
Card is 380 wide.

**Inserted:** the card collapses back into the pill (reverse morph), the pill shows a checkmark in accent yellow
for 600 ms instead of the dots, then shrinks to a 40 pt circle and fades.

## 3. Motion: liquid, not snappy

- **Springs:** `appear` (response 0.38, damping 0.72: visible overshoot), `morph` (0.46, 0.80), `settle`
  (0.30, 0.88). Exits are 160 ms ease-in fades with scale 0.96.
- **Blur-in** is the signature: everything that appears goes blur 10 → 0, opacity 0 → 1, scale 0.97 → 1 over the
  spring; lists stagger 30 ms. Everything that leaves goes blur 0 → 6 with the fade.
- **Pill appear:** starts as a 40 pt circle at the anchor, stretches to full height on `appear`; icon then dots
  blur in (30 ms stagger). Dismiss: shrink to the circle, fade.
- **Pill → card:** one shape morph on `morph`; header, transcript, prompt, footer blur in staggered from 80 ms.
- All interruptible; input never waits on animation (insert pastes first, then animates).
- Reduce Motion: 150 ms cross-fades, no blur, static rim. Reduce Transparency: no glow, solid stroke.

## 4. Main window

Same palette family as the card in dark mode (black, `#1C1C1E` rows), light mode the inverse (white, `#F2F2F7`
rows, black primary buttons). One column, History · Lexicon · Settings. History rows look like mini cards (the
transcript box + first two lines of the prompt). Calm, no yellow except added-term underlines and the lock.

## 5. Website: frozen

Do not touch `rayhankhilji/sotto-app` or the preview. The Willow reference clone stays only at its private,
password-gated teardown URL; it must never be published as Sotto's site (it is Willow's work).
