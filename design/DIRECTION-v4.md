# Direction v4: Measured

Owner: orchestrator. Binding. It replaces the _look_ of v3.2 (§10, §11, §13), v3.1's logo (§7) and the palette everywhere.
The rest of v3.x still holds: the overlay structure and motion rules (§1–3, §6), the glitch-free morph rule and the
spring meter (§15), window information architecture (§8), the router (§9), the History structure (§14) and real brand
icons (§12).

**User verdict on v3.2:** "I don't like the colour scheme, the design, the branding … the logo isn't great … the
glowing accent on the dark mode looks cheap." They want what the reference window does: "high quality spacing and
everything measured, no slop, pixel perfect, curves all equate a shared design and brand."

**Reference:** the user's screenshot of Willow's main window, at
`/tmp/claude-0/-home-user/a326d571-0cdb-5a94-a8da-6ad2931bafdf/images/7.jpg` (2000×1411 @2x). The values below were
measured from it. Match its _discipline_, not its brand. Do not copy Willow's purple, logo, copy or layout one-to-one.

## The rule

Every value comes from a scale below. A designer should be able to name the token behind every pixel.

- **No glow, bloom, gradient wash, coloured shadow, text shadow or noise overlay anywhere in the window.**
- No display font.
- Depth comes only from three things: surface steps, a single 1 px hairline, and spacing.
- Personality comes from real app icons, the logo, motion, and the photographs, which appear only inside defined image
  slots (§6).

## 1. Surfaces (dark)

Measured greys. Neutral, no blue or warm tint.

| token            | value     | use                                                                                    |
| ---------------- | --------- | -------------------------------------------------------------------------------------- |
| `bg.base`        | `#0F0F0F` | window, sidebar, **recessed** wells (a panel that holds cards, like the set-up strip)  |
| `bg.panel`       | `#141414` | the content panel, flat cards that only have a hairline                                |
| `bg.raised`      | `#1E1E1E` | raised cards (set-up cards, menus, popovers, the overlay's transcript box)             |
| `bg.control`     | `#202020` | keycaps, icon buttons, segmented controls                                              |
| `bg.selected`    | `#272727` | the selected sidebar row, the selected segment, row hover is `#1A1A1A`                 |
| `line`           | `#2A2A2A` | the one hairline: 1 device pixel (0.5 pt on Retina), panel edge, card edges, dividers  |
| `line.raised`    | `#303030` | the edge of raised cards                                                               |
| `text.primary`   | `#F5F5F5` | titles, body, values, nav                                                              |
| `text.secondary` | `#9E9E9E` | labels, units, prompt previews, descriptions, placeholders                             |
| `text.tertiary`  | `#858585` | times, day headers, meta lines (4.5:1 on base, panel and raised; was `#717171`, 3.8:1) |

**The hierarchy is fixed: base < panel < raised < control < selected.**

- A card always sits on a surface darker than itself, with one exception: a recessed well uses `bg.base` inside
  `bg.panel`.
- Never put a card on a card of the same colour without a hairline.

**Light mode** keeps the same structure:

| token            | value                                                             |
| ---------------- | ----------------------------------------------------------------- |
| `bg.base`        | `#F4F4F4`                                                         |
| `bg.panel`       | `#FFFFFF`                                                         |
| `bg.raised`      | `#FFFFFF` (with `line.raised`)                                    |
| `bg.control`     | `#F0F0F0`                                                         |
| `bg.selected`    | `#E8E8E8`                                                         |
| `line`           | `#E6E6E6`                                                         |
| `line.raised`    | `#DEDEDE`                                                         |
| `text.primary`   | `#161616`                                                         |
| `text.secondary` | `#616161` (was `#6B6B6B`, darkened to keep a step above tertiary) |
| `text.tertiary`  | `#737373` (4.5:1 on white; was `#8A8A8A`, 3.5:1)                  |

**The overlay** stays black (`#000`) with the v3 rim, because the user loved Willow's pill. Text in the overlay never
glows.

## 2. One accent

A single brand accent, used in exactly these places:

- the primary action (one per screen)
- progress
- the selected check on set-up cards
- focus rings
- the "Sotto added this" term underline in prompts

Never use it for backgrounds, headings or decoration.

**Choosing it:**

- Not purple (Willow), not orange or terracotta (Claude), not yellow, not a neon.
- It must carry white text at ≥ 4.5:1 on a `#141414` panel.
- Render three candidates on the Home mockup, pick one and justify it in BRAND.md. Start from a deep ultramarine, a
  deep green, and a signal red.

**Agent tints from v3.2 §11 are dropped.** Agents are identified by their real icons only.

**Primary button styles:**

- Accent fill with white text, capsule, 32 pt tall.
- Secondary: `bg.control` fill, `text.primary`.
- Tertiary: text only, `text.primary`, medium weight. This is like "Open Learning Center" in the reference.

## 3. Radii: one family, concentric

| token       | pt  | use                                                    |
| ----------- | --- | ------------------------------------------------------ |
| `r.xs`      | 6   | term chips, keycap inner, small tags                   |
| `r.sm`      | 10  | sidebar rows, icon buttons, segmented items, menu rows |
| `r.md`      | 14  | cards                                                  |
| `r.lg`      | 20  | the content panel, the settings sheet, recessed wells  |
| `r.capsule` | ∞   | buttons, search field, the overlay pill                |

**Concentric rule:** a shape nested inside another with inset `p` uses radius `outer − p`, floored at `r.xs`.

The scale is built so that this rule holds with the spacing scale:

- `r.lg` 20 − 6 inset = `r.md` 14
- `r.md` 14 − 4 = `r.sm` 10
- a recessed well (`r.lg`) holding cards at 6 pt inset gives cards `r.md`

Every corner is continuous (`.continuous` squircle style in SwiftUI, never circular-arc `cornerRadius`).

## 4. Spacing: 4 pt grid

Scale: 2, 4, 6, 8, 12, 16, 20, 24, 32, 40, 48. Nothing else.

**Window**

- Sidebar: 208 wide, 12 inner padding, rows 32 tall with 2 pt gaps.
- The content panel sits inset 8 from the window's top, right and bottom edges. It has radius `r.lg` and a `line`
  edge.

**Content panel**

- Padding: 36 sides, 32 top. The reference measures ~37, so use 36 (on grid).
- Sections are 40 apart.
- A section header row is 32 tall, then 16 to its content.

**Cards**

- Padding: 24 for stat or summary cards, 16 for small cards, 20 for list cards.
- Stat card: 4 equal columns. Label first, 8 pt gap, then the value.
- Set-up well: 24 padding on its intro column, 6 pt inset around the card strip, 6 pt gaps between cards, cards 220 ×
  264.
- History: a day header (12 tall, tertiary), 12 pt gap, then a list card.
  - Rows inside the list card: 20 vertical and 24 horizontal padding.
  - A 64 pt time column, then the body.
  - Rows are separated by `line` dividers that start at the body, not the card edge.

**Alignment**

- Text baselines align across columns.
- Icons are optically centred on the cap height of their label, not the line box.

## 5. Type: SF Pro only, one scale

Use SF Pro Text below 20 pt and SF Pro Display from 20 pt. Use SF Mono only for code and keycaps that show code.
Use tabular figures for every number (stats, times, counts).

| token        | size/line | weight  | use                                                     |
| ------------ | --------- | ------- | ------------------------------------------------------- |
| `t.headline` | 20/26     | medium  | page headline ("Hold `fn` to prompt …")                 |
| `t.value`    | 24/28     | regular | stat numbers, paired with `t.unit` on the same baseline |
| `t.title`    | 15/20     | medium  | section titles, card titles, sheet titles               |
| `t.body`     | 14/20     | regular | nav, history "what you said", rows, body                |
| `t.label`    | 13/18     | regular | stat labels, units, descriptions, prompt preview        |
| `t.meta`     | 12/16     | regular | meta lines, day headers                                 |
| `t.caption`  | 11/14     | medium  | times, keycaps, chip text                               |

- Measured reference: headline cap 13.5 pt (≈ 19–20 pt), values ≈ 24 pt, labels and nav ≈ 13–14 pt, times ≈ 11 pt.
- Letter-spacing is the system default. No all-caps labels.
- The Syne bundle is removed from the app (the font, the bundle step and the BRAND.md entry move to `design/explorations/`).

## 6. Images (photographs, in slots only)

The user is generating a photo series (see `design/IMAGES.md`).

**Slots.** Images live only in these places. They are clipped to the slot's radius, sit flush, and carry no text,
except onboarding, where text sits on a flat `bg.base` panel beside the image, never on top of it:

- set-up card covers: the top 128 pt of each 220 × 264 card
- onboarding: the left half of each step
- agent card headers: 72 pt tall
- the plan card: a 56 pt strip at its top
- empty states: 16:9, 360 wide

**Treatment**

- Show the photo as delivered: cropped, never tinted with the accent, never blurred behind text.
- Add one inner `line` edge so the image sits on the card instead of bleeding.
- Ship each image at 2× slot size, as HEIC or high-quality JPEG. Each must be ≤ 120 KB, and the set ≤ 1.5 MB.
- Until the user's images arrive, the slots show a flat `bg.control` panel with the mark at 10% opacity. Do not use
  procedural auras.

**Other image rules**

- The v3.2 aura system moves to `design/explorations/`.
- Keep the user folder override.

## 7. Logo

The Settle mark goes. Make a new mark in the same "measured" spirit, and treat the logo as part of the system rather
than an illustration.

**Construction**

- Draw it on a 24-unit grid.
- Its stroke weight equals the UI icon stroke at 24 pt (1.5/20 → 1.8/24).
- Its curves use the same continuous-corner geometry as `r.md`/`r.lg`. The mark's curve and the window's corners
  should visibly be the same curve.

**What it must do**

- Read at 16 pt in the menu bar as a template image.
- Work as the 1024 app icon: macOS 26 squircle, `#0F0F0F` ground, mark in `#F5F5F5`, the accent used once or not at
  all.
- Pair with a lowercase **sotto** wordmark. Hand-adjust it from SF Pro Display medium (or draw it). Spacing should be
  optically tuned, and the mark sized to the wordmark's x-height or cap height by rule, not by eye.

**Explore six directions.** The idea is "loose speech becomes one precise line": a sound wave or meandering line that
resolves into a straight stroke or a point, the overlay pill itself as a glyph, a cursor that is also a voice, the
letter s drawn as a damped wave, and so on.

- No sparkles, mics, robots, waveform clip-art or gradients.
- Render all six on one sheet: 16, 24, 32 and 128 pt, the menu bar on light and dark, the app icon, and the lockup.
- Pick one and justify it in BRAND.md.
- The chosen mark replaces `SottoKit/Logo/Logo.generated.swift` (via `scripts/make-logo.py`), the iconset, the
  `.icon` and the menu-bar template.

## 8. Icons

- **UI icons:** the 38 custom icons stay only if each passes an audit.
  - Size: 20 pt.
  - Stroke: 1.5, round caps and joins, no fills except a "selected" variant.
  - Optical size: matched to SF Symbols regular at 14 pt text, the same visual weight as the reference's sidebar icons.
  - Redraw any icon that fails. Drop any icon no screen uses.
- **Real app icons:** these are the personality, so use them as the reference does. The Home headline ends with the
  detected agents' real icons, 28 pt, overlapping by 8, each in a 2 pt `bg.panel` ring.
- **Brand marks:** Simple Icons marks remain the fallback.

## 9. Motion (unchanged in spirit; restraint added)

- Keep the springs and the glitch-free morph. Keep the spring meter, but remove its "faint glow" (§15).
- **Window moments:**
  - Keep: liquid sidebar selection, set-up check drawing itself, history rows staggering in once on first load,
    expansion of history rows in place.
  - Drop: the count-up on stats (numbers just appear), the flying yellow point, the brand-icon flip.
- **Overlay moments:** keep the pill wake. Keep the insert fold, without the flying point.
- Durations stay ≤ 450 ms for the window and ≤ 600 ms for the overlay. All of it skips under Reduce Motion.

## 10. Screens to redo (mockups first, then SwiftUI)

Render dark and light versions of:

- Home (with set-up and History)
- Home with a history row expanded
- Agents
- Lexicon
- Shortcuts
- the Settings sheet (General, Dictation)
- onboarding step 1 and step 3
- the overlay card

Put a 4 pt grid overlay version of Home next to the clean one, to prove alignment. Measure the mockup against the
reference side by side.

**Acceptance**

- Every colour, radius, size and gap in the mockup and the SwiftUI maps to a token in this file.
- `design/tokens.json` is regenerated from this file. Theme.swift reads from the generated tokens.
- A token-lint test fails on any literal colour, radius or font size in SottoUI outside Theme.
