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

---

# v3.1 (2026-12-16): smoother, better logo, a real app, dictation everywhere else

The user's feedback on v3: "make motion design, collapses, expansions, designs, fluidity etc. all much much
smoother. Make the logo better and the actual app as well." They sent two screenshots of Willow's main window
(`/tmp/claude-0/s/388841438834/scratchpad/willowapp/5.jpg` home, `6.jpg` settings sheet) as the quality bar,
with the instruction: don't clone it; some of it doesn't make sense for us. We are for AI prompting; that is the
whole selling point. Everywhere else, Sotto is a plain, excellent voice transcriber.

## 6. Motion: smooth is the feature

Rules that make it smooth (binding for the prototype and SwiftUI alike):

- **One shape, one spring, velocity kept.** Pill ↔ card is a single container whose frame (x, y, w, h) and
  corner radius animate on one spring. Never animate size and position on different curves. A reversal mid-flight
  (insert while still opening, cancel while expanding) retargets from the current value _and velocity_: no snap.
- **Content never reflows during a morph.** Lay the card's content out at its final width from the start; reveal
  it through the growing container (mask), don't let text re-wrap as the box widens. Collapse is the exact reverse.
- **Critically-damped by default.** Use `spring(duration: 0.42, bounce: 0.12)` for morphs and
  `spring(duration: 0.32, bounce: 0.18)` for small elements (SwiftUI `.spring(duration:bounce:)`; web: a real
  spring integrator, no CSS cubic-beziers for the morph). The v3 overshoot read as wobbly; keep the bounce
  subtle and let blur + opacity carry the liquid feel.
- **Height changes animate.** The card grows when the prompt lands, the transcript expands with "Show all", the
  agent switch changes length: every height change is the same spring, anchored so the edge nearest the pill stays put.
- **Stagger is short.** Content blurs in over the morph's last 60%, 24 ms apart, max 5 groups.
- **Meter at display rate.** The dot meter and rim run off the display link (120 Hz on ProMotion), interpolating
  levels between 30 Hz audio samples. Never step.
- Transform and opacity only on the web; in SwiftUI avoid `.blur` on large text blocks during the morph (blur the
  container's snapshot or fade instead) to stay at frame rate. Measure: no dropped frames in the prototype trace.

## 7. Logo

The current hairpin "> ·" reads as a terminal prompt or a typo. Explore at least four marks, render each at
16, 32, 128 and in the app icon, and pick one. Brief: one simple glyph that still reads at 16 px in the menu bar,
owns the idea "loose words become a precise prompt" (a sound wave resolving into a point, a voice line
collapsing into a cursor, …), pairs with a lowercase "sotto" wordmark in a refined grotesk, works white on black
like the overlay. No sparkles, no robot, no microphone clip-art, no gradient. The chosen mark becomes the app
icon (macOS 26 squircle, black ground, layered for Icon Composer), the menu-bar template icon and the wordmark lockup.

## 8. The app window (Willow's craft, Sotto's purpose)

Dark by default, follows the system (Light / Dark / System). Sidebar 220 pt, black `#0B0B0C`; content `#111113`
with a 1 px white-8% inset edge and radius 16, like the reference. SF Pro. Calm: white text, `#1C1C1E` cards,
radius 16, one accent (yellow, for added terms only); primary buttons white with black text.

**Sidebar:** logo lockup · Home · Agents · Lexicon · Shortcuts · bottom: plan/usage card (Sotto Cloud quota or
"Your own model"), account row with settings gear.

**Home**

- Headline: "Hold `fn` to prompt" followed by the detected agents as overlapping 28 pt app icons (the agents
  Sotto found installed: Claude Code, Codex, Cursor, Gemini CLI, plus Claude/ChatGPT desktop if present).
  Second line, secondary: "Anywhere else, it types what you say."
- Stats card, four columns: **Prompts written** (count) · **Terms added** (lexicon terms Sotto supplied) ·
  **Words said** · **Time saved** (estimated typing time minus speaking time). Large number 28 regular + unit
  15 secondary, like the reference.
- **Set up** (only until done): numbered task cards, horizontally: 01 Talk to your agent once · 02 Choose your
  model · 03 Connect GitHub (optional; better context) · 04 Pick your default agent. Completed cards get a
  check; the next one is highlighted.
- **History**: search field ("Search N prompts") and a ⋯ menu (export, clear). Grouped by day. Each row: time,
  what you said (15 white, 2 lines), and under it, behind a 1 px left rule, the first two lines of the prompt it
  became (secondary) with an agent chip; dictation rows show only the text. Clicking a row expands it in place
  (smooth height spring) to the full prompt with retarget tabs, Copy, Insert again. Silent recordings get one
  row "Nothing heard · Try again" (not repeated rows).

**Agents** (our "Style", but for prompting): one card per agent with its prompt format (Claude XML tags, Codex
Markdown, Cursor rules, Gemini constraints-first), the model it targets (e.g. "Claude Opus 5.5"), and toggles
that matter: "Ask one question when it changes what gets built", "Add a Done when section", "Keep my wording
verbatim where possible". Default agent picker.

**Lexicon:** the expert terms Sotto can add, by field, searchable; your own terms (names, project words) on top.

**Shortcuts:** talk key (hold / double-tap for hands-free), insert, insert and send, insert what I said, switch
agent, with key recorders.

**Settings** opens as a sheet over the window (like the reference): sections General (launch at login, sounds,
theme), Dictation (engine: Parakeet on-device / Apple / provider; language; remove filler words), Models (local
detected, API keys, Sotto Cloud), Context & privacy (read repo, read GitHub issues, what is sent where), Account.
Grouped rows in `#1C1C1E` cards, title 15 + description 13 secondary, native switches.

## 9. Dictation everywhere else (the router)

- If the frontmost target is an AI agent (terminal running claude/codex/gemini/cursor-agent; Cursor; Claude
  desktop; Codex app; ChatGPT desktop; a browser whose focused tab is claude.ai, chatgpt.com, gemini.google.com,
  cursor.com/agents or similar, read via AX window title / `AXURL` where available) → **compile** as today.
- Otherwise → **dictate**: transcribe, clean lightly (remove fillers and false starts, punctuation and casing),
  and paste straight into the field with no card. The pill shows its normal listening state; on release it shows
  a brief check. History records it as dictation. A per-app override lives in the ⋯ of a history row ("Always
  prompt in Notion" / "Always dictate in Terminal").
- **Engine:** Parakeet TDT 0.6B v3 on-device through FluidAudio (Apache-2.0), vendored into the repo trimmed to
  ASR + VAD (no TTS, diarizer, speaker or NeMo text-processing binary). The model (~0.6 GB, CoreML) downloads on
  first use with progress in Settings → Dictation; until it's ready, Apple SpeechAnalyzer is used. Both feed the
  same live words and the same cleanup. The compile path uses the same transcriber.

---

# v3.2 (2026-12-16): personality, depth, real icons, flawless motion

User feedback on v3.1, verbatim intent: real icons of the companies and software (Claude, OpenAI/Codex, Cursor,
Gemini, GitHub, terminals, editors); more, better, funner animations; a better-formatted History; fix the weird
overlaps and glitches in the pill → card expansion; much better, higher-quality motion of the meter bars;
custom icons; more UI polish; depth and personality through blurred high-saturation landscape images behind
cards and a splash of accent colour fading in the background; custom fonts; and dark mode that is actually
black with glowing white text, modern, "without the vibe-coded slop".

## 10. True black, glowing type

- Dark surfaces are `#000000`. Cards are `#0A0A0B` with a 1 px white-7% edge and a 1 px white-5% top inner
  highlight (light catching the top edge). Hover lifts to `#111113`. No grey-on-grey haze, no borders on
  everything: separate with space and the top highlight.
- Primary text is pure white. Display text (headline, stat numbers, card titles) gets a soft glow:
  `0 0 18px white/22%` plus `0 0 2px white/30%`. Body text does not glow (glowing body text is the slop).
  Secondary text white 56%, tertiary white 36%.
- Light mode stays (white `#FFFFFF`, cards `#F5F5F7`), no glow.

## 11. Depth and personality

- **Accent splash:** behind the top of Home and the Settings sheet, one large soft radial bloom of the accent
  (yellow `#F8D849` into warm amber) at 10–14% opacity, blurred ~120 pt, drifting slowly (40 s loop, a few
  percent of travel) and parallaxing slightly on scroll. One bloom, never a rainbow mesh.
- **Aura images:** blurred, high-saturation landscapes behind feature cards (the set-up cards, the plan card, an
  expanded history entry's header, onboarding). Lean: ship them as tiny images (~64×40 px JPEG, under 3 KB
  each) and scale them up with a heavy blur at draw time; they read as dreamy landscapes and cost nothing.
  Generate an original set of 8 (dusk desert, sea at night, alpine meadow, neon city haze, forest fog, salt
  flats, aurora, autumn) procedurally or from your own renders; no stock photos. A user folder
  (`~/Library/Application Support/Sotto/Auras/`) lets the user drop their own (the user offered to generate
  some); the app picks them up. Overlay a black gradient so text stays AA-legible.
- **Per-agent tints:** each agent gets a tint used in its chip, its history accent rule and its aura choice:
  Claude Code terracotta, Codex/OpenAI white-mint, Cursor silver-violet, Gemini blue-violet. Used at low
  saturation; yellow stays "Sotto added this".

## 12. Icons

- **Brand icons** for integrations: real marks from the CC0 Simple Icons set (GitHub, Anthropic/Claude, OpenAI,
  Google Gemini, Cursor, Ghostty, iTerm2, Warp, VS Code, Zed, Xcode, Notion, Slack, Linear, Chrome, Safari,
  Arc, …, whatever exists there), used only to identify the app or service they belong to, in their own
  colours or monochrome. In the Mac app, a target's real installed app icon (`NSWorkspace`) always wins; brand
  marks are the fallback and are used for services (GitHub, model providers).
- **Custom UI icon set:** our own 20 pt line icons (1.6 stroke, rounded, drawn on the Settle mark's curve
  language) replacing SF Symbols for the sidebar, set-up cards, settings sections, history actions and the
  overlay buttons. 24+ icons, generated into SwiftUI paths.

## 13. Type

Pick one characterful display face (SIL OFL, bundled, subset) for the wordmark, headlines and stat numbers;
SF Pro stays for UI text and SF Mono for code. Not Inter, Geist, Space Grotesk, Bricolage, Instrument Serif or
Fraunces (the vibe-coded set). Justify the choice in BRAND.md and show a specimen.

## 14. History, formatted

Sticky day headers. Filter chips: All · Prompts · Dictation · per agent (brand icons). Each prompt entry is a card:
left, the time and the real target app icon; body, what you said as a quoted line (white 64%, 2 lines), a thin
connector, then the prompt's first line in white with the next line secondary, added-term chips (yellow
outline), the agent chip (brand icon + name, agent tint), and a meta line "42 → 118 words · inserted · Claude
Code in pool-hall". Dictation entries are compact one-line rows with the app icon and "Typed in Notes". Expanding
a card springs it open in place: the aura header fades in, full prompt, retarget tabs with brand icons, Copy,
Insert again, the ⋯ menu.

## 15. Motion: flawless, then fun

- **Zero glitches.** Step through the pill → card → pill morph frame by frame at 60 fps and fix every overlap:
  content over the pill's app icon, corners poking past the mask, the shadow lagging the shape, text visible
  outside the container, z-order flips. The container owns clipping, shadow and stroke together; content fades
  in only after the container is larger than the content's bounds in that axis; on collapse, content fades out
  before the container gets smaller than it.
- **Meter bars, high quality.** Each bar is its own critically-damped spring towards a target taken from a
  smoothed band of the signal (not raw RMS), with a symmetric stretch, a soft white gradient and a faint glow,
  a gentle idle "breathing" at silence, and a wave that travels between neighbours. 120 Hz. No jitter, no
  stepping, no bars snapping to zero.
- **Fun, purposeful moments:** the pill wakes with the Settle mark's line swinging once and settling into the
  point, which becomes the meter; on insert, the yellow point flies from the pill to the text caret and the pill
  folds away; stat numbers count up on Home; set-up checks draw themselves with a spring; the sidebar selection
  slides like liquid; history cards stagger in on scroll; term chips pop in with a small overshoot; the agent
  chip's brand icon flips when you switch agent. Each one is under 600 ms and skips under Reduce Motion.
