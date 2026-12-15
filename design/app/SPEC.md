# Sotto for Mac: design spec (v2, the instrument)

For the mac agent. This replaces the v1 spec. Everything is in macOS points. Three sources, in order of
authority when they disagree:

1. **The motion prototype** `prototype/instrument.html` (open it in a browser; hold Space). Every moving
   value there is a spring or tween on one clock, with the token springs. It is the reference for timing.
   `motion/instrument.mp4` is a 60 fps recording of its `?autoplay` tour.
2. **This file**, for structure, numbers, copy and SwiftUI/AppKit implementation.
3. **The PNGs** in `png/` (@2x, light and dark). Overlay PNGs are frozen frames of the prototype; window,
   onboarding and menu bar PNGs come from `render.cjs` + `screens.css`.

Colours, type, radii and motion come from `SottoUI/Theme/Tokens.generated.swift` (`SottoTokens.*`); never
hard-code a hex value or a duration. Content in every mockup is real `@sotto/core` output from
`design/examples/examples.json`; lexicon entries are `lexicons/*.json`. Inter stands in for SF Pro and simple
glyphs stand in for SF Symbols (named below), because the mockups render on Linux.

Regenerate: `bun design/app/prototype/sync.ts` (data for the prototype), `node design/app/render.cjs` (PNGs),
`node design/app/prototype/record.cjs` (the video).

---

## 0. Global rules

- **Fonts.** App chrome: system font. Prompt text, terms, labels in the instrument, hints, stats: Spline Sans
  Mono (bundle `design/fonts/spline-sans-mono/*.ttf`, register with `CTFontManagerRegisterFontsForURL`). Host
  Grotesk (bundle `design/fonts/host-grotesk/HostGrotesk-Variable.ttf`) is the editorial face: the question
  in the instrument, what-you-said in History, onboarding headings. Nowhere else.
- **Yellow** (`signal`) marks only what Sotto added: the point, the underline under added terms, the footer dot
  (which _is_ the point). Never on buttons, selection, focus or links.
- **The instrument is always graphite**, in light and dark mode: `SottoTokens.Instrument.*`. The window
  follows the system appearance with `SottoTokens.Colors.*`. When the window shows a prompt it embeds the
  graphite instrument sheet as-is: the app has one prompt look.
- **Motion** is springs: `SottoTokens.Spring.pop | snappy | morph` (SwiftUI `Animation`s). Short fades use
  `SottoTokens.Easing.out` / `.exit` with `Duration.fast` (120) / `.exit` (140). Everything is at rest within
  450 ms (`Duration.settle`). Every animation is interruptible: a new input retargets from the current value
  (SwiftUI does this for springs; never wait for completion before accepting a key).
- **Reduce Motion:** every movement becomes a 120 ms cross-fade; the meter is a static hairpin whose opacity
  follows the level; underlines appear without sweeping; no shake. **Reduce Transparency:** the instrument fill
  is `Instrument.surfaceSolid`.
- **Copy** here is final. Sentence case, no exclamation marks.
- **Accessibility.** VoiceOver labels below where not obvious. Contrast: every instrument text role is ≥ 4.5:1
  on the instrument surface over a white or black desktop (tested in `design/build.test.ts`).

---

## 1. The instrument (overlay)

### 1.1 Panel architecture (read first)

One `NSPanel`, created once at launch and reused; ordered out when idle (0% CPU: no timers, no audio engine).

- **Fixed, transparent, sized to the largest state.** Content area 640 × 680: the 600 × 460 max sheet, 20 pt
  either side and 44 pt below for its shadow, and 160 pt of headroom above for the live-words capsule and the
  gloss popover. Bottom-centre anchored: the instrument's bottom edge sits **28 pt above the
  `visibleFrame.minY`** of the screen that has the frontmost window, centred horizontally on that screen (so
  the panel's own frame extends 44 pt lower, into the Dock area; that is fine for a panel).
- **Never animate the `NSWindow` frame.** It janks and can't spring. Pill ↔ sheet is pure SwiftUI: a
  `ZStack(alignment: .bottom)` filling the panel, with one `RoundedRectangle(cornerRadius:style: .continuous)`
  whose `.frame(width:height:)` and corner radius change inside `withAnimation(SottoTokens.Spring.morph)`.
  The bottom edge never moves; it grows upward and outward from the centre.
- `styleMask: [.borderless, .nonactivatingPanel]`, `isOpaque = false`, `backgroundColor = .clear`,
  `hasShadow = false` (the shadow is drawn in SwiftUI so it follows the shape), `level = .floating`,
  `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]`.
- **Hit-testing only on the visible shape.** Subclass the hosting view and return `nil` from `hitTest(_:)`
  outside the current shape rect (the model publishes it), so the transparent 640 × 680 never blocks clicks
  on the terminal. While it is a pill, set `ignoresMouseEvents = true`.
- **Key only while a sheet shows.** `canBecomeKey` returns true only for ready / question / gloss. Make it key
  when the sheet appears so ↵ ⇥ ← → esc 1–3 arrive; it must never take focus while listening or compiling
  (the hotkey monitor handles the talk key and ⌥). Being a non-activating panel, it never activates the app.
- **Insert pastes first, then animates.** On ↵: resign key, put the text in the previous app (paste via the
  pasteboard + synthesized ⌘V, restoring the pasteboard after), _then_ run the fold (1.5). The fold must not
  delay the paste.

### 1.2 Surface

Fill `Instrument.surface` (graphite-950 at 97%). A 0.5 pt inner ring: `Instrument.highlight`-strength on the
top edge fading to half that by 40 pt down (`LinearGradient` stroke, `strokeBorder(lineWidth: 0.5)`), so the pill
holds an edge on a dark desktop. Outer 0.5 pt `Instrument.stroke`. Shadow `Shadows.instrument` (0 12 32,
black 35%). No Liquid Glass on the instrument: long text needs a solid ground.

### 1.3 The pill (`overlay-1-arm`, `-2-listening`, `-3-compiling`, `-9-error`, `-10-inserted`)

Height 36, radius 18 (`Radius.pill`), min width 132, 14 pt side padding. Content, left to right, centred if
the pill is wider than its content:

1. **Hairpin meter**, 74 × 20 (`Canvas` inside `TimelineView(.animation)`, only while visible). 13 bars,
   2 pt wide, **6 pt pitch**, rounded caps, `Instrument.ink`. Bar _i_ (0 = left, the wide end) has envelope
   `e(i) = 1 − 0.82·i/12` and half-height `a(i) = 10·e(i)`; its height is `2·a(i)·level(i)`, drawn only when
   ≥ 1.6 pt (min 2 pt). **The arms:** for every bar shorter than its envelope, draw two 2 pt dots at
   `±(a(i) − 1)` in white 30%. In silence the meter is therefore the mark, dotted: two arms converging on the
   point. `level` is a ring buffer of smoothed RMS (attack 40 ms, release 160 ms, `pow(x, 0.8)·1.15` clamped)
   sampled at 30 Hz: the newest sample enters at bar 0 and shifts right each tick. Interpolate between ticks
   (`level(i) = mix(ring[i+1], ring[i], 1 − frac)`) so sound visibly flows into the point at 60 fps.
2. **The point**: 6 pt circle `Instrument.signal`, 6 pt right of the last bar, vertically centred. One view
   for the whole flow (it travels; see 1.5).
3. **Label** (optional): 10 pt after the point, Spline Sans Mono 11/14, `Instrument.inkSecondary`. The pill
   widens to fit with `Spring.morph`; the label rolls (old: y 0 → −8, opacity → 0; new: y +8 → 0, opacity
   0 → 1; 160 ms `Easing.out`, the new one 40 ms late), and is revealed by the growing shape (clip content to
   the shape). Texts:
   - Listening: the repo name, 300 ms after arm ("pool-hall"); the agent name if there is no repo; omitted if
     nothing is known.
   - Compiling, one per stage, present tense: `Reading <repo> · <first stack item>` · `Finding terms` ·
     `Working out what you mean` · `Writing for <Agent>` · `Checking your words · <n> terms`. Show a stage only
     if it is still running after 120 ms.
   - Inserted (review off): `Inserted · 2 terms` (`Inserted` with none).
   - Error: the message in `Instrument.ink`, then hints in `inkTertiary`, 12 pt apart (1.9).

**Live words** (`overlay-2-listening`): their own capsule above the pill, 8 pt gap, height 26, radius 13,
same surface and shadow (0 8 22), padding 0 12, max width 560, centred on the pill, hugging the text
(width on `Spring.snappy`). System 13/18, white. Confirmed words at opacity 0.85, the volatile tail (the last
two words, or SpeechAnalyzer's volatile range) at 0.55. A new word: opacity 0 → 0.55, y +3 → 0, 120 ms
`Easing.out`. Past 536 pt of text the capsule stops growing and the text slides left (`Spring.snappy`) under a
32 pt left fade mask. No capsule before the first word.

### 1.4 States and motion

| Moment         | What moves                                                                                                                                                                                                                                         | Animation                                   |
| -------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------- |
| Arm (key down) | whole instrument y +14 → 0, scale 0.72 → 1 (anchor bottom), opacity 0 → 1 (100 ms)                                                                                                                                                                 | `Spring.pop`                                |
| Repo label     | pill widens, label rolls in, 300 ms after arm                                                                                                                                                                                                      | `Spring.morph`                              |
| First word     | capsule scale 0.9 → 1, y +6 → 0, opacity 0 → 1                                                                                                                                                                                                     | `Spring.snappy`                             |
| Release        | each bar's x → the point's x and height → 0, bar _i_ starts 10 ms after bar _i−1_; arms go with them; capsule scale → 0.92, y → +10, opacity → 0 (180 ms)                                                                                          | `Spring.snappy`                             |
| Compiling      | 240 ms after release: the pill re-fits to `point · label` (the point glides left); the point breathes 1 ↔ 1.35, 0.9 s period, ease-in-out (`TimelineView` + cos)                                                                                   | `Spring.morph`                              |
| Ready          | the pill becomes the sheet: shape width, height and radius 18 → 20 as one shape; **the point travels to the footer dot** (x 19, y 20 from the bottom)                                                                                              | `Spring.morph`                              |
| Sheet content  | top row and lines from 90 ms after the morph starts: each line y +4 → 0 and opacity 0 → 1 (200 ms), 14 ms stagger, lines after the 12th start with the 12th; footer from 160 ms                                                                    | `Spring.snappy`                             |
| Term underline | after the lines land (≈ 330 ms after the 12th line starts), each term's 2 pt underline scales x 0 → 1 from its leading edge, 180 ms per term split across its line segments, 40 ms between terms                                                   | `Easing.out`                                |
| Retarget (⇥)   | tab highlight slides; body cross-fades 120 ms; sheet height follows; underlines present, no sweep                                                                                                                                                  | `Spring.snappy`, `Spring.morph`             |
| ⌥ held         | footer primary swaps (y ±4, 120 ms cross-fade); body cross-fades to the cleaned transcript; tabs dim to 35%                                                                                                                                        | `Easing.out`, `Spring.morph`                |
| Insert (↵)     | text pasted first; content fades 80 ms; sheet folds to a 132 × 36 pill with the point centred; at 260 ms the point flashes scale 1 → 1.8 → 1 with a 10 pt `Instrument.signalGlow`; 160 ms later the instrument drops y → +12 and fades over 140 ms | `Spring.morph`, `Spring.pop`, `Easing.exit` |
| Cancel (esc)   | scale → 0.9, opacity → 0, 140 ms                                                                                                                                                                                                                   | `Easing.exit`                               |
| Error          | label rolls to the error, the point cross-fades to `Instrument.danger`; after the pill has its width (300 ms) it shakes ±4 pt, two cycles in 360 ms, decaying (`keyframeAnimator`: −4, +4, −2.7, +1.3, 0)                                          | `Spring.morph` + keyframes                  |

Visual response to any input within one frame. A key press during the settle completes nothing early: it
retargets (e.g. ⇥ while lines are still landing is fine).

### 1.5 The sheet (`overlay-4-ready`, `-5-ready-codex`, `-6-alt-held`, `-11-long-prompt`)

Width 600, radius 20 (`Radius.sheet`), height hugs content: `40 + 4 + body + 12 + 40`. **Max height
`min(460, 50% of visibleFrame.height)`** (the terminal stays visible above it); body max `min(360, max − 96)`.

**Top row**, 40 tall. Left, 10 pt in: agent tabs `Claude  Codex  Cursor  Gemini` (system 12 medium, padding
4 8; active `Instrument.ink`, others `inkTertiary`; a 22 tall radius-7 white 8% highlight behind the active
one slides on `Spring.snappy`). The detected agent is active first. Right, 16 pt in: context, mono 11
`inkTertiary`: `<repo> · <first stack item>`. VoiceOver: "Agent, Claude, 1 of 4".

**Body**, padding 4 18 0, the prompt string exactly as returned, set in Spline Sans Mono 12.5/19, tracking
−0.1. Three tones, which is the product made visible:

- **Your words**: runs of 3+ consecutive words that also occur, in order, in what you said (case and
  punctuation ignored; greedy longest match, see `verbatimRanges` in `prototype/motion.js`) →
  `Instrument.inkStrong` (white).
- **What Sotto wrote around them** → white 62% (still ≥ 4.5:1).
- **Terms Sotto added** (first occurrence of each `TermUse.term`) → `inkStrong` + the 2 pt `signal`
  underline, 3 pt below the baseline (17 pt from the line top), square to the glyphs, no skip-ink.

Layout rules: a blank line is a 10 pt gap, not a full line; `- ` bullets hang (continuation lines indent by the
width of `- `); a line that is only a short label ending in a colon ("Done when:") is white 50%.
**Implementation:** lay the text out once with TextKit 2 (`NSTextLayoutManager`) at 564 pt to get visual
lines and each term's x-range per line, then render each visual line as its own non-wrapping SwiftUI `Text`
(`AttributedString` runs for the three tones) in a `VStack(spacing: 0)`, with the underline as a `Rectangle`
per segment. Per-line views make the stagger and the sweep trivial. `E` (edit) swaps the body for an
`NSTextView` with the same font; the tones drop away while editing.

**Long prompts** (`overlay-11-long-prompt`, a 1024 × 640 screen): the body scrolls; its bottom 32 pt fades to
the surface (mask), and `N more lines ↓` (mono 11 `inkTertiary`, on a 32 pt graphite fade so it never sits
on text) is pinned bottom-right inside the fade. Never show a clipped line without the fade.

**Footer**, 40 tall, 0.5 pt `inkHairline` above, padding 0 16 0 30. Left: the point (from the pill) then
`2 terms added · your words kept` (mono 11, white 50%; `No terms added · …`; if fidelity fails:
`One of your phrases changed · check before sending`). Right: a solid keycap `↵ Insert` (`Instrument.ink`
fill, `Instrument.onInk` text, radius 6, height 22, padding 0 8, system 12 medium, the glyph at 70%), then
`⌘↵ send` and `esc` in mono 11 `inkTertiary`, 14 pt apart. Holding ⌥: `⌥↵ Insert what I said` + `esc`.

**Keys:** ↵ insert · ⌘↵ insert and press Return · ⌥↵ insert the cleaned transcript (no compile;
`DictationCleaner`) · ⇥ / ⇧⇥ next / previous agent (`compile.retarget`, zero model calls) · ← → step through
added terms and show their gloss · E edit · esc dismiss (the entry stays in History; with a gloss open, esc
closes only the gloss).

### 1.6 Question (`overlay-8-question`)

The pill morphs into a 480-wide sheet (same morph; the point travels to this footer's dot). Padding 18 20.
Question: Host Grotesk 17/22 medium, tracking −0.2, white 95%, wraps. 6 pt below, why it matters: mono 11/16
`inkTertiary`. 12 pt below, options: rows 36 tall, 2 pt apart, inset 10, radius 9, mono numeral (11 medium
`inkTertiary`, 10 wide) + 12 pt + option (system 13 `ink`). Hover / selected: white 8% fill. Rows land like
lines (y +4 → 0, 30 ms stagger from 140 ms). Footer: `One question` left; `1–3 choose`, `esc` right. Speak the
answer (`AnswerMatcher`) or press the number; the row fills for 320 ms, then the sheet folds back to the
compiling pill (`Writing for <Agent>`) and the compile continues with the answer.

### 1.7 Gloss (`overlay-7-gloss`)

Hover a term 400 ms, or ← →. A 280-wide popover in `Instrument.surfaceRaised`, radius 12, padding 11 13 12,
inner top highlight, shadow 0 10 28 black 40%, 8 pt above the term, left-aligned to the term text (flip below
if it would leave the panel). Appears with `Spring.pop` from scale 0.92 and y +4, opacity 120 ms. Contents:
term (mono 12 medium, white) · definition (`gloss`, system 12/17, white 75%) · what it settles (`settles`, mono
11/16 `inkTertiary`, 8 above) · `You said “<replaces>”` (same style; omit if absent). The focused term gets a
white 10% rounded backing. Learn mode off (no `gloss`): term and settles only.

### 1.8 Inserted, review off (`overlay-10-inserted`)

With "Review before inserting" off, compiling goes straight to insert: the text is pasted, the label rolls to
`Inserted · 1 term`, the point flashes, and 1.1 s later the instrument drops away as in 1.4.

### 1.9 Error (`overlay-9-error`)

The pill keeps its shape; label = message (`ink`) + hints (`inkTertiary`); the point turns `danger`; shake.

| Case                        | Label                              | Hints                     | ↵        |
| --------------------------- | ---------------------------------- | ------------------------- | -------- |
| Model timeout / unreachable | `<Provider> didn't answer in 20 s` | `↵ retry` `⌥↵ as said`    | retry    |
| Bad key (401/403)           | `<Provider> rejected the key`      | `↵ settings` `⌥↵ as said` | Settings |
| No model configured         | `No model to compile with`         | `↵ settings` `⌥↵ as said` | Settings |
| Nothing heard               | `Didn't catch anything`            | `hold fn and speak again` | dismiss  |
| Insert failed               | `Couldn't type into <app>`         | `↵ copy`                  | copy     |

Prefer the daemon's `CompileError` message and next step when present. Errors stay until a key or 6 s.

### 1.10 Keyboard map

Talk key (fn by default) hold/release · ↵ · ⌘↵ · ⌥ (hold) / ⌥↵ · ⇥ ⇧⇥ · ← → · E · esc · 1–3. The prototype
uses Space for the talk key.

---

## 2. The window (`window-*.png`)

One window, no sidebar. Default 760 × 620, min 720 × 560. Background `Colors.bg` (paper in light, graphite in
dark). Unified toolbar 52 tall: traffic lights, 18 pt later the hairpin mark (16 tall, `text` strokes, `signal`
point), and a centred segmented control `History · Lexicon · Settings` (track `surfaceSunken`, padding 2,
radius 9; segment padding 4 14, radius 7, system 12 medium; selected `surface` + 0.5 pt `lineStrong`).
⌘1–⌘3 switch; ⌘, opens Settings. Content: one column, max 600, centred, 56 pt side padding minimum.

### 2.1 History (`window-history`, `window-history-expanded`)

- **Stats line** (height 32, mono 11 `textTertiary`), computed from the stored entries, never estimated:
  `3 prompts · 133 words said → 319 sent · 3 terms added`. Right: search field 180 × 26, radius 8,
  `surfaceSunken`, "Search"; filters on what was said and what was sent as you type.
- **Entries**, separated by 0.5 pt `line`, padding 16 0 15. What you said, cleaned (Host Grotesk 15/21,
  `text`, 2 lines max, 110 pt clear on the right) over the first line of what was sent (mono 12/18,
  `textTertiary`, one line with ellipsis; added terms `text` with the 2 pt `signal` underline). Right-aligned
  at the top: agent name and time (mono 11 `textTertiary`, two lines).
- **Expand in place** (click or ↵): the entry's said text unclamps and the embedded instrument sheet springs
  open below it (`Spring.morph`): tabs (retarget the stored intent), the prompt in the three tones with a
  214 pt body max and the fade + `N more lines ↓`, footer `● 2 terms added · your words kept` and two quiet
  keycaps (white 10%): `⌘C Copy`, `↵ Insert again`.
- **Empty state:** the hairpin meter animating on a sample level track, centred, over "Hold fn and say what
  you want." (system 13 `textSecondary`). Delete with ⌫, Undo with ⌘Z.

### 2.2 Lexicon (`window-lexicon`)

Stats line `275 terms in 8 fields · each one settles a decision` + search ("Search terms and phrases", matches
terms and aliases). Field chips (height 24, radius 12, 0.5 pt `lineStrong` ring, system 12 medium, count in
mono 11 `textTertiary`; selected = `primary` fill): `All`, then fields by size of use. Rows: term (mono 13,
210 wide) + definition (system 13 `textSecondary`), 11 pt padding, hairlines. Selecting expands in place: term
mono 15 medium, definition in `text`, then a two-column list (labels mono 11 `textTertiary`, 128 wide):
`settles`, `then the agent` (`implies`), `people say` (aliases as 20 pt pills in `surfaceSunken`),
`when the repo has` (`stackHints`, mono), `sources` (mono; open in the browser). Read-only.

### 2.3 Settings (`window-settings`)

One scrolling page of grouped rows (group title system 13 semibold, 8 above the group; group radius 12,
`surface`, 0.5 pt `line`; rows min 48, padding 9 14, hairlines; name system 13 medium, detail 12
`textSecondary`). Groups and copy:

- **Talk key:** Hold to talk ("Release to compile. Hold ⌥ while it shows to insert what you said." · keycap +
  Change) · Open at login.
- **Model:** Compile with ("Auto uses the first one that answers, top to bottom." · pop-up `Auto · <resolved>`),
  then one row per provider in preference order with a 28 pt `surfaceSunken` tile (SF Symbols `laptopcomputer`,
  `key`, `cloud`) and a status: `● Detected · 640 ms` / `● Tested · 1.2 s` (`success`, from `providers.test`),
  `Not found`, or a button (`Add key`, `Sign in`). Local servers first, then keys, then Sotto Cloud. Drag to
  reorder. (The PNG shows one machine's state: Ollama found, OpenRouter key tested.)
- **Agents:** Default agent ("Used when Sotto can't tell which agent you're talking to.", Auto) · **Review before
  inserting** (on by default; "Show the prompt first. Off: it goes straight in and the pill says what was
  added.") · Explain added terms ("Hover or press → on a term to see what it means and what it settles.").
- **Context:** Agent sessions · GitHub issues (copy in the PNG).
- **Privacy:** Speech (`On this Mac` / providers) and the closing paragraph: "Your repo, sessions and words stay
  on this Mac. With a hosted model only the trimmed request for that prompt is sent. No telemetry. Keys live in
  your Keychain."

Toggles: system `Toggle` with `.tint(Colors.primary)`.

---

## 3. Onboarding (`onboarding-*.png`)

Window 560 × 600, not resizable, hidden title bar with traffic lights. Body padding 28 44. Footer 60 tall,
hairline above: step dots left (6 pt; current an 18 × 6 capsule in `text`; done `textTertiary`), buttons
right (height 26, radius 8; primary `primary`/`onPrimary`). Headings Host Grotesk 600: 30/34 (step 1), 22/28.
Lede system 13/19 `textSecondary`, max 440.

1. **The idea.** "Say it loosely. / Send it precisely." + lede "Hold a key and say what you want the way you'd
   say it to a friend. Sotto reads your repo and writes the prompt a specialist would, for the agent you use."
   Below: the instrument playing a real example on a loop (live-words capsule → sheet), the same views as the
   overlay at 472 wide with the 11.5/17 body. Button **Get started**.
2. **Three permissions.** "Sotto listens only while you hold the key, and types where your cursor is. This list
   ticks itself." Rows: Microphone, Speech recognition, Accessibility, each with a 20 pt tick (filled `text`
   when allowed) and a live status (`● Allowed` in `success` / `Waiting for System Settings`), polled every
   second. Note: "Turn on Sotto in System Settings › Privacy & Security › Accessibility." Buttons **Open System
   Settings** (deep link), **Continue** (enabled when all three are allowed).
3. **Your talk key.** "Hold it and talk; let go and Sotto compiles. Try it now: the instrument shows up here."
   A 84 × 64 keycap (radius 13) that fills `primary` and drops 2 pt while held, and below it the real pill
   with the live meter, inside a `surfaceSunken` well. Caption: the key in use and the alternatives the app
   supports (right ⌥, right ⌘, record your own — list only what is implemented).
4. **Pick a model.** "Any model works. Local ones are free and private; you can change this in Settings."
   Radio cards (padding 12 14, radius 12; selected 1.5 pt `text` ring): local server first with a `Found` tag
   and its real model (only when `providers.detectLocal` finds one), Paste an API key, Sotto Cloud. Default:
   local if found, else Sotto Cloud. Button **Try one** opens a real compile in the window (the user speaks
   about one of their projects; the embedded sheet shows the result).

---

## 4. Menu bar (`menubar-menu-*.png`)

Status item: the hairpin mark as a template image, **no point when idle**; while listening the point appears
and its scale follows the level (0.8–1.6); while compiling it breathes like the pill's point; static under
Reduce Motion. Menu (native `NSMenu`, ~290 wide): the last 3 entries (what was said, one line, truncated; a
second line `<Agent> · <time>` in mono 11 at 50%; click copies the prompt, ⌥-click inserts it again) ·
separator · Open Sotto ⌘O · Pause · separator · Quit Sotto ⌘Q. Nothing else.

---

## 5. Sounds

None by default.

## 6. Measure and publish (DIRECTION-v2 "Lean")

Key-up → first frame of the release animation (target: next frame), key-up → prompt p50/p95 with the model
named, idle CPU 0%, idle RSS of app and daemon, bundle size.

## 7. Review checklist

- [ ] The panel frame never animates; pill ↔ sheet is one SwiftUI shape on `Spring.morph`.
- [ ] Clicks pass through everywhere outside the visible shape; the panel is key only with a sheet up.
- [ ] Text is pasted before the fold starts.
- [ ] Silence draws the dotted arms; sound flows from the wide end into the point.
- [ ] The point is one view from arm to drop-away (it becomes the footer dot).
- [ ] Three tones in the body; yellow only on added terms, the point, the footer dot.
- [ ] No hex literals or durations in SwiftUI; all from `SottoTokens`.
- [ ] Reduce Motion and Reduce Transparency, light and dark desktops, VoiceOver for every state change.
