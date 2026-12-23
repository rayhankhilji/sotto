# Onboarding (v5, 2026-12-17)

The first run, rebuilt after the first real-Mac run. It replaces SPEC §4.5's onboarding bullet. Mockups:
`design/app/png/onboarding/<step>-<state>-{dark,light}.png`, 21 frames in each mode (rendered by
`design/app/v4/onboarding.cjs`, checked by `textaudit.cjs`); motion:
`design/app/MOTION.md` §5 and `design/app/motion/onboarding-study.mp4`.

What was wrong (the user's screenshot, CI snapshots): row subtitles cut mid-word, "Waiting for System Settings"
on two lines out of step with "Allowed", a top-heavy column over an empty gap, 4 pt page dots lost at the left, a
generic heading ("Three permissions"), one "Open System Settings" for three different things, no moment when a
permission turns on, and a Continue that stayed disabled while Accessibility never ticked (a stale grant).

## 1. Principles

1. **One thing per step, and every step proves something.** Each step ends with evidence: the meter moves, the
   switch ticks, the model answers, the prompt appears. If a step can't show evidence, it has no step.
2. **Never trap.** Every step can be left: Continue becomes "Skip for now" when its proof hasn't happened, and the
   finish step says what was skipped and where to fix it. Back is always there from step 2.
3. **Every action is where the eye is.** The step's one action is the primary button, bottom right, always the same
   place. Secondary actions sit beside it, never in the body.
4. **Nothing truncates.** The window is a fixed 840 × 560 (it doesn't resize), so every string below is written to
   fit its box at that size (SF Pro Text 14, 13 and 12 pt). Single-line strings carry
   `lineLimit(1)` only as a guard; multi-line strings wrap with `.fixedSize(horizontal: false, vertical: true)` and
   never end on one word (`lineBreakStrategy = .pushOut`). `textaudit.cjs` checks every mockup.
5. **The painting is the calm half.** Text never sits on it. It changes per step with the Bayer crossfade
   (MOTION.md §5.2) and drifts slowly, so the window feels alive without anything demanding attention.

## 2. The window

- **Size** 840 × 560 pt (`Layout.onboardingWidth/Height`), not resizable, radius 28, full-size content view,
  hidden title, traffic lights at (20, 20) over the painting (they stay; the close button ends onboarding and
  reopens it at the same step next launch). Centred on the active screen; background `bgPanel` (on light, `bgBase` and `bgControl` are too close for controls to read).
- **Painting** at x 8, y 8, 360 × 544, radius 20 (= 28 − 8, concentric), `object-fit: cover` with the focal point
  per image, an inner `line` hairline. No text or control on it.
- **Column** from x 416 to 792 (48 pt from the painting's edge and from the window's right edge): **376 pt wide**.
  Everything below is placed on this column, on the 4 pt grid; y is from the window's top.

| Band     | y         | Contents                                                                                                                                                                                                                                                  |
| -------- | --------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Progress | 48 – 72   | `caption` `textTertiary` "2 of 6 · Microphone" (a 16 pt line), then at y 68 a 376 × 4 track (`bgControl`, radius 2) with an `accent` fill to the step's share; the fill moves with `Springs.settle`. Welcome shows the lockup here instead (x-height 10). |
| Title    | 104 – 136 | `display` (SF Pro Display Semibold 26/32), `textPrimary`, one line, ≤ 376 pt.                                                                                                                                                                             |
| Lede     | 148 – 208 | `body` 14/20 `textSecondary`, at most three lines (≤ 60 characters a line at 376 pt); the box is always 60 tall.                                                                                                                                          |
| Stage    | 224 – 472 | The step's evidence area, **248 tall on every step**, so steps line up and nothing floats.                                                                                                                                                                |
| Footer   | 504 – 536 | 32 pt buttons. Left: Back (borderless, `label`, `textSecondary`, from step 2) or a meta note. Right: secondary (capsule, `bgControl`) then primary (capsule, `accent`), 8 apart, primary at x 792 − width.                                                |

- Steps whose title is two lines (Welcome only): title 104 – 168, lede 180 – 220 (two lines), stage 236 – 472
  (236 tall). Every y is on the 4 pt grid.
- **Cards in the stage**: `bgRaised`, radius 14 (`md`), inner `lineRaised` hairline, padding 20. Rows 56 tall.
- **Status chips** (one style everywhere): 24 tall capsule, 16 pt icon + `label`, 6 apart, padding 8 left and 12 right. Waiting:
  `bgControl` + `textSecondary` with the waiting dots; Allowed: `successTint` + `success` with a check; Needs you:
  `bgControl` + `textPrimary` with an arrow; Skipped: `bgControl` + `textTertiary` with a dash. Always one line;
  the longest is "Waiting" (no "for System Settings": the card says what we're waiting for).

## 3. Steps

Six steps (seven when Speech Recognition is needed, §3.3). The progress label counts only the steps shown.

| #   | Step          | Painting                  | Proves                                        | Primary                       |
| --- | ------------- | ------------------------- | --------------------------------------------- | ----------------------------- |
| 1   | Welcome       | onboard-1-welcome         | what Sotto does, in one example               | Get started                   |
| 2   | Microphone    | onboard-2-microphone      | the meter moves when you speak                | Allow microphone → Continue   |
| 3   | Accessibility | onboard-3-accessibility   | the switch ticks (Sotto can type)             | Open Accessibility → Continue |
| 4   | Model         | onboard-4-dictation       | the model answers a test call                 | Test and continue → Continue  |
| 5   | Try it        | onboard-5-ready           | a prompt from your voice, in a practice field | Continue                      |
| 6   | Done          | onboard-1-welcome (again) | what's on, what's skipped                     | Open Sotto                    |

### 3.1 Welcome

- Progress band: the lockup (`Logo.lockupMarkSmall` + wordmark, x-height 10) at y 48.
- Title (two lines, y 104 – 168): **"Say it loosely.** / **Send it precisely."**
- Lede (y 180, two lines): "Hold fn and talk. Your agent gets the prompt an expert would write; anywhere else,
  Sotto types what you say."
- Stage (y 236 – 472, 236 tall): **the example card**, a `bgRaised` card 376 × 236, padding 20.
  - Row 1, `caption` `textTertiary`: "YOU SAY" (y +20).
  - The utterance in `body` `textSecondary`, two lines, in quotes: "ok the jump feels floaty, make it snappier,
    and let me jump just after I run off a ledge".
  - A 0.5 pt `line` rule 16 below, then `caption` "CLAUDE CODE GETS" with the Claude Code app icon (16, from
    `NSWorkspace`, never redrawn) 6 pt before it.
  - The prompt's first three lines in `body` `textPrimary`, one line each at 336 pt: "Make the platformer's jump
    feel snappy:" / "- Fall faster than you rise; keep the apex short." / "- Add 100 ms of coyote time at ledges."
    The terms Sotto added ("coyote time") underlined in `accent` (SPEC §3.5).
  - Motion: the utterance types in word by word (40 ms a word), then the prompt lines blur in (MOTION.md §6), once;
    it doesn't loop.
- Footer: left `meta` `textTertiary` "About two minutes"; primary **Get started**.

### 3.2 Microphone

- Progress "2 of 6 · Microphone". Title **"Let Sotto hear you"**.
- Lede: "Sotto listens only while you hold the talk key. Audio stays on this Mac and is never saved."
- Stage: **permission card** 376 × 248.
  - Header row (40): a 40 pt icon tile (radius 10, `bgControl`, the `microphone` UI icon 20 pt in `textPrimary`),
    12 pt gap, `title` "Microphone" over `meta` `textSecondary` "To hear you while you hold fn", status chip right.
  - Then 20 pt down: **the level meter**, 336 × 48: 42 bars, 4 wide with 4 gaps, 2 radius, centred vertically,
    `textTertiary` at rest (2 pt tall dots), `accent` while hearing you, heights from the live level
    (`Springs.meter`). Under it (`meta` `textSecondary`, one line): the state's line below.
  - Card layout from its top: header 20 – 60, meter 80 – 128, meter line 136 – 152, and at the card's bottom
    (196 – 228) `meta` `textTertiary` on two lines: "You can change this in System Settings › Privacy & Security › Microphone."
- States:

| State     | Chip      | Meter line                                                                      | Footer                                                                   |
| --------- | --------- | ------------------------------------------------------------------------------- | ------------------------------------------------------------------------ |
| Not asked | Needs you | "The bar moves when Sotto hears you."                                           | Back · primary **Allow microphone**                                      |
| Asking    | Waiting   | "Choose Allow in the dialog."                                                   | Back · primary disabled "Allow microphone"                               |
| Allowed   | Allowed   | "Say something. The bar should move." → "Sotto hears you." after 0.5 s of voice | Back · primary **Continue**                                              |
| Denied    | Needs you | "macOS has the microphone turned off for Sotto."                                | Back · secondary **Open Microphone settings** · primary **Skip for now** |

On Allowed the chip morphs (MOTION.md §5.3) and the meter starts. Continue doesn't wait for voice: the meter is
evidence, not a gate.

### 3.3 Speech Recognition (only when needed)

Shown only when dictation runs on Apple's engine (Parakeet not installed or not supported on this Mac); with
Parakeet, no step and no permission. Same layout as Microphone with the `dictation` icon.

- Title **"Turn speech into words"**. Lede: "macOS turns your voice into text on this Mac. Sotto asks once."
- Card: `title` "Speech Recognition", `meta` "To turn what you say into words". No meter: the stage's lower part
  shows `meta` `textSecondary` "Sotto uses on-device recognition. Nothing you say is sent to Apple." States as
  Microphone (Not asked → Asking → Allowed / Denied), primary **Allow speech recognition**.

### 3.4 Accessibility

- Progress "3 of 6 · Typing". Title **"Let Sotto type for you"**.
- Lede: "To put prompts where your cursor is, macOS needs Sotto switched on in Accessibility. Sotto never reads
  your screen."
- Stage: card 376 × 248.
  - Header row (40) as Microphone, icon `accessibility`, `title` "Accessibility", `meta` "To type into your apps", chip.
  - Then, 12 pt down, **the how-to**: two numbered rows (each 36 tall, `body`): a 20 pt number disc (`bgControl`, `caption`)
    and "Open Accessibility settings." / "Drag Sotto into the list, or switch it on." Under row 2, inset 32:
    **the mini list**, 304 × 64, radius 10, `bgControl`: two generic rows (a grey 16 pt tile and a 96 pt grey bar,
    a switch off) and the Sotto row (the app icon 16, "Sotto", a switch that turns on in the Waiting state's
    loop). It is a diagram, drawn with tokens; no screenshot and no other app's icon.
- **The drag helper** (Rectangle and Raycast do this): when System Settings opens, a borderless panel, 288 × 72,
  radius 14, `bgRaised` with the overlay shadow, floats 16 pt below the System Settings window's bottom-left
  (or above it if there's no room), level `.floating`, not key. Contents, padding 12: the Sotto app icon 48 pt as a
  drag source (`NSDraggingSource` with the app bundle's file URL, so dropping it in the list adds Sotto), then
  `title` "Drag Sotto into the list" over `meta` `textSecondary` "Then switch it on." It follows the System
  Settings window if it moves (AX observer on its frame; without AX it stays put). It closes when Sotto is
  trusted, when onboarding moves on, or with its own 16 pt close button. Mockup:
  `accessibility-helper-{dark,light}.png`.
- States:

| State     | Chip      | Body below the how-to                                                                                                                                                                                                                                                                                                      | Footer                                                                     |
| --------- | --------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------- |
| Not asked | Needs you | the how-to and mini list                                                                                                                                                                                                                                                                                                   | Back · primary **Open Accessibility**                                      |
| Waiting   | Waiting   | the mini list's Sotto switch animates on every 2.4 s (MOTION.md §5.4); helper open                                                                                                                                                                                                                                         | Back · secondary **Open Accessibility** (again) · primary **Skip for now** |
| Stale     | Needs you | replaces the how-to: the `warning` icon (`textSecondary`, not `danger`: nothing is broken) and `body` "**Switched on and still waiting?**" over `label` `textSecondary` "macOS can keep the switch for an older copy of Sotto. Reset clears it and asks again." and a secondary button **Reset and ask again** in the card | Back · primary **Skip for now**                                            |
| Allowed   | Allowed   | both numbers become checks, row 2 reads "Sotto is on. Nothing else to do." and the diagram's switch stays on (the evidence stays visible)                                                                                                                                                                                  | Back · primary **Continue**                                                |

**Stale** shows after 12 s in Waiting, or as soon as the user comes back to the onboarding window while still
untrusted after having opened the pane once. Reset runs `tccutil reset Accessibility <bundle id>`, re-requests
(the system prompt), reopens the pane and returns to Waiting. **Skip** leaves Sotto working with paste: prompts
go to the clipboard and the card's Insert reads "Copy" (the Done step and Home's set-up say so).

### 3.5 Model

- Progress "4 of 6 · Model". Title **"Pick who writes prompts"**.
- Lede: "Sotto writes prompts with a language model. One on this Mac is free and private; you can change it any
  time."
- Stage: three option rows in one card 376 × 248 (radius 14, rows separated by `line` hairlines): collapsed rows
  64 tall, the selected row expands to 120 (64 + 120 + 64 = 248). Each row: a 16 pt radio, 12 gap, `title` over
  `meta` `textSecondary` (one line each), right side a status chip.
  1. **On this Mac.** On appear Sotto probes Ollama (`localhost:11434/api/tags`) and LM Studio (`localhost:1234/
v1/models`) in parallel, 1.5 s timeout. - Scanning: `meta` "Looking for Ollama and LM Studio…", chip Waiting. - Found: `title` "Ollama", `meta` "qwen3-coder:30b, found on this Mac", chip Allowed "Found"; selected by
     default. Expanded: a pop-up of the found models (32 tall, full width) and `meta` `textTertiary` "Sotto picks
     the largest coding model; change it here." - None: `meta` "Install Ollama or LM Studio, then check again", chip none; expanded shows two text buttons
     "Get Ollama" · "Get LM Studio" (open their sites) and "Check again".
  2. **Your API key.** `meta` "Anthropic, OpenAI, OpenRouter, Groq or Gemini". Expanded: a 32 pt secure field
     (placeholder "Paste a key") and under it `meta` `textSecondary` naming the provider read from the prefix
     (`sk-ant-` Anthropic, `sk-or-` OpenRouter, `sk-` OpenAI, `gsk_` Groq, `AIza` Gemini): "Anthropic key. Stored
     in your Keychain." Selected by default when nothing local is found.
  3. **Sotto Cloud.** `meta` "Free to start. We run the model for you." Expanded: "Sign in with Apple" (black
     system button, 32 tall) and `meta` "50 prompts a week free. No card."
- Primary: **Test and continue** sends a one-line test compile. Testing: the button shows a 12 pt spinner and
  "Testing", the row's chip Waiting. Success: chip "Answered in 640 ms" (Allowed style) for 600 ms, then the step
  advances. Failure: the row stays open with `meta` in `danger` "That key didn't work (401 from Anthropic)." and
  the button reads "Test again"; secondary **Skip for now** appears. The window never shows a raw error body.

### 3.6 Try it

- Progress "5 of 6 · Try it". Title **"Try it here"**.
- Lede: "Hold fn and ask for a change to any project. Let go, and the prompt appears below. Nothing is sent."
- Stage: **the practice field**, 376 × 248, `bgControl` well, radius 14, padding 16. A top row (`caption`
  `textTertiary`) "PRACTICE" left and a keycap hint right ("Hold" + `fn` keycap 20 pt). Below, the field is an
  editable text view (`body`, `textPrimary`) with a blinking caret, focused on appear.
- The real overlay runs, anchored to this field as to any text field (SPEC §1.1), in the dark overlay palette:
  - Ready: the hint keycap pulses once every 3 s (opacity 0.6 → 1) until fn is pressed.
  - Listening: the pill appears at the caret (SPEC §3.2) with the live waveform; the field's text dims to
    `textTertiary`.
  - Compiling: the pill's compile state.
  - Card (the field shows only its caret meanwhile, so no text peeks out behind the card): the pill morphs into
    the card (MOTION.md §7) at 344 wide, centred on the field, its bottom 8 pt above
    the field's bottom; Insert ⏎ and Copy as in SPEC §3.5.
  - Inserted: the prompt is typed into the field; the card leaves with the exit; a success line replaces the hint
    row: check + `label` "That's it. In an agent, Insert types it into the chat."
- **Talk key**: footer left, a borderless button "Use a different key" opens a popover (240 wide) with four rows:
  fn (Globe), Right Option, Right Command, Right Control, each a radio and a keycap. Choosing one updates the hint
  keycap and the lede's "fn".
- If the model step was skipped the card shows the raw transcript with `meta` "Pick a model to get prompts.".
- Footer primary: **Continue** (always enabled; it reads **Skip for now** until a prompt has been inserted).

### 3.7 Done

- Progress "6 of 6 · Done" with the bar full. Title **"You're set"**.
- Lede: "Hold fn in any app. In a coding agent you get a prompt; anywhere else, Sotto types what you say."
- Stage: a summary card 376 × 248, rows 48 tall: icon (16) + `body` label + right-aligned `label` value and a chip.
  - Microphone — Allowed.
  - Typing — Allowed, or **Skipped** with `meta` "Prompts go to the clipboard" and a small secondary button "Turn on" (24 tall).
  - Model — "Ollama · qwen3-coder" (Allowed), or Skipped "Pick one in Settings".
  - Talk key — `fn` keycap.
  - Last row (no chip): switch "Open Sotto when you log in" (on by default).
- Footer left: the ghost mark (16) and `meta` `textSecondary` "Sotto lives in the menu bar."; primary **Open
  Sotto** (closes onboarding, opens the main window on Home).

## 4. Copy rules

- Titles are verbs about the user ("Let Sotto hear you"), never counts or nouns ("Three permissions").
- Every permission names its reason in one line in the card and its privacy promise in the lede.
- Buttons say what happens: "Allow microphone", "Open Accessibility", "Test and continue", "Skip for now".
- No "please", no exclamation marks, no "simply". Numbers in figures. Sentence case.
- Width budget at 376 pt: title ≤ 24 characters; lede ≤ 180 characters (three lines); card `meta` ≤ 44
  characters (one line at 296 pt after the icon and chip). Every string in this file fits; new strings get
  checked by `node design/app/v4/textaudit.cjs --only onboarding`.

## 5. Keyboard and accessibility

- Return triggers the primary; ⌘[ or Escape goes Back (not on step 1); Tab cycles body controls then the
  footer. Focus rings: 3 pt `accent` at 50 %, radius matching.
- VoiceOver: each step is a group labelled with its title; the status chip's label is read with the card title
  ("Microphone, allowed"); state changes post an announcement ("Accessibility allowed").
- Reduce Motion: MOTION.md §9. Increase Contrast: hairlines become `textTertiary`; chips keep their icons.

## 6. For the mac

`OnboardingView.swift` today has four steps and one permissions list. The change list:

1. Window 840 × 560 (tokens), painting 360 × 544 at 8, column 376 at x 416, bands at the y values in §2.
2. Replace `StepDots` with the progress band (caption + 4 pt bar). Replace the permissions list with three steps
   (Microphone, Speech only with the Apple engine, Accessibility), each with its own primary action.
3. Status chips (§2) replace `PermissionStatus`; "Waiting" fits one line.
4. Accessibility: the drag helper panel, the Waiting loop, the Stale state after 12 s (or on return), Reset
   (already in 41c0f0f), Skip → paste mode with "Copy".
5. Model: parallel probe of Ollama and LM Studio, the expanding rows, key prefix detection, Test and continue.
6. Try it: the practice field with the real overlay anchored to it; the talk-key popover.
7. Done: the summary with skipped states and the login switch.
8. Motion per MOTION.md §5; the painting's Bayer crossfade uses the existing texture shaders (TEXTURES.md).

## 7. Frames

`design/app/png/onboarding/`, each in `-dark` and `-light`: `1-welcome`; `2-microphone-ask`, `-asking`, `-allowed`,
`-denied`; `2b-speech`; `3-accessibility-ask`, `-waiting`, `-stale`, `-allowed`, `-helper` (the drag helper beside a
plain settings window drawn with tokens); `4-model-scanning`, `-found`, `-testing`, `-error`; `5-try-ready`,
`-listening`, `-card`, `-inserted`; `6-done`, `6-done-skipped`. Rebuild with
`NODE_PATH=$(npm root -g) node design/app/v4/onboarding.cjs`; PNGs are 255-colour median cut (`quantize.py`).
