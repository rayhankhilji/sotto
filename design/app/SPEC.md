# Sotto for Mac: design spec

For the mac agent. Everything here is in macOS points. Mockups are in `png/` (rendered @2x, light and dark);
`render.cjs` + `mockup.css` are their source and the tiebreaker if a number here is ambiguous. Colours, type,
radii and motion come from `SottoUI/Theme/Tokens.generated.swift` (`SottoTokens.*`); never hard-code a hex value.

**Content is real.** Every prompt and question in the mockups is output of `@sotto/core` (retrieve, intent,
render, fidelity) with a live model call (Claude Sonnet 5.5 via OpenRouter; model and core commit are recorded in
`design/examples/intents.json`); lexicon entries are from `lexicons/*.json`. Source data: `design/examples/examples.json` (written by `bun design/examples/examples.ts`). Regenerate the PNGs with `node design/app/render.cjs`.

**Stand-ins.** The mockups render on Linux, so Inter stands in for SF Pro and simple strokes stand in for SF
Symbols. Build with the system font and the SF Symbol named in each section.

---

## 0. Global rules

- **Fonts.** App chrome: system font (`.body` 13, `.callout` 12, `.caption` 11, `.headline` 13 semibold,
  `.title3` 15, `.title2` 17, `.title` 22). Prompt text, terms, key hints, stage lines, fidelity line:
  Spline Sans Mono via `SottoTokens.Typography.prompt / promptSmall / keycap`. Bundle
  `design/fonts/spline-sans-mono/SplineSansMono-Variable.ttf` and `-Italic-Variable.ttf`; register with
  `CTFontManagerRegisterFontsForURL` at launch.
- **Colour.** `SottoTokens.Colors.<role>.color`. Yellow (`signal*`) only marks what Sotto added: term
  highlights, the point in the mark, the fidelity dot. Never on buttons, selection or focus in light mode.
- **Glass.** Floating surfaces (overlay, menu) use Liquid Glass: `.glassEffect(.regular, in: .rect(cornerRadius: 22))`.
  Content that must be read at length (the prompt) sits in a solid inset well (`surface`), never directly on
  glass. With Reduce Transparency on, glass becomes `overlayFallback` plus `shadow.overlay` and a 0.5 pt `line` border.
- **Hairlines** are 0.5 pt (1 px on Retina) in `line`. Card borders 0.5 pt `line`. Dividers that must read: `lineStrong`.
- **Keycaps** (`kc`): height 18, min width 20, horizontal padding 5, radius 4, fill `surfaceSunken`, 0.5 pt
  `lineStrong` border, `keycap` style in `textSecondary`. Hint = keycap + 5 pt + label (`.callout`, `textTertiary`); 12 pt between hints.
- **Motion.** Durations and curves from `SottoTokens.Duration` / `.Easing`. Nothing over 220 ms. All motion is
  interruptible: a new input retargets the animation from its current value. Reduce Motion: replace movement
  with a 120 ms cross-fade; the highlighter pass becomes instant.
- **Copy** in this spec is final. Sentence case, no exclamation marks, no ellipsis on status text.
- **Accessibility.** Every control has a VoiceOver label (given below where not obvious). The overlay is an
  `NSPanel` that becomes key while it shows a card, so arrow keys, Tab and the shortcuts work; it must not
  steal focus while listening. Focus ring: `focus` colour, 2 pt, 2 pt offset.

---

## 1. Overlay

A non-activating floating `NSPanel` (`.nonactivatingPanel`, level `.floating`, joins all Spaces, ignores
Mission Control). **Width 560.** Height hugs content. Corner radius 22 (`Radius.xl`). Padding: 14 top, 16 sides, 12 bottom.

**Position:** horizontally centred on the screen that has the frontmost window; bottom edge 40 pt above the
bottom of that screen's `visibleFrame` (above the Dock). It does not follow the cursor. Height changes grow
upward (the bottom edge stays put) with `Duration.base` / `Easing.standard`.

**Appear:** opacity 0 → 1 and scale 0.98 → 1 from the bottom centre, `Duration.slow`, `Easing.enter`.
**Dismiss:** opacity → 0, 4 pt down, `Duration.fast`, `Easing.exit`.

### 1.1 Header row (all states)

Height 28. `HStack(spacing: 8)`: mark 18×18 · status label (`.headline`, 13 semibold, tracking -0.08) ·
spacer · context (`.callout` 12, `textTertiary`): "<Agent> · <repo name>", e.g. "Claude Code · pool-hall".
If no repo: just the agent or app name. If nothing is known, omit it.

The **mark** is `mark-mono` geometry drawn in SwiftUI (`Path`): strokes in `text`, point filled `signal` with a
0.75 pt `signalEdge` stroke (visible on white glass; transparent in dark).

### 1.2 Listening (`overlay-listening-*.png`)

- Header status: **Listening**. The mark's point is the level meter: scale 1.0 → 1.6 with input RMS (smoothed,
  attack 40 ms, release 160 ms). Under Reduce Motion it stays at 1.0 and the status reads "Listening".
- Live words: 8 pt below header. System 15/22, tracking -0.1, colour `textSpoken`; the word currently being
  recognised (the volatile tail from SpeechAnalyzer) in `text`. Max 3 lines (66 pt); older lines scroll up
  under a top fade mask (transparent → opaque over 22 pt). New words fade in over `Duration.instant`.
- Before the first word: show nothing in the words area and keep the panel at its minimum height (header + footer).
- Footer (10 pt below, height 24): hints `fn` **Release to compile** · `esc` **Cancel**.
  (Show the user's actual hotkey glyph, not always "fn".)
- Esc cancels: panel dismisses, nothing is inserted, no history entry.

### 1.3 Compiling (`overlay-compiling-*.png`)

Starts the moment the key is released.

- Header status: **Compiling**. The point holds at 55% opacity and pulses to 100% at 1 Hz (static under Reduce Motion).
- Words stay, dimmed to `textTertiary` at 70% opacity. They do not move.
- Stage row (10 pt below words, height 24, `promptSmall` 11.5 mono): only stages that have started, in order;
  never a pending or fake stage. Completed: checkmark (`checkmark`, 12 pt) + past-tense label in `textTertiary`.
  Current: 6 pt `signal` dot + present-tense label in `text`. Right-aligned elapsed seconds, tabular, one decimal ("0.9 s").

| `compile.progress` stage | While running                    | When done                                    |
| ------------------------ | -------------------------------- | -------------------------------------------- |
| `context`                | Reading <repo>                   | Read <repo>                                  |
| `lexicon`                | Finding terms                    | <n> terms to consider (or "No terms needed") |
| `intent`                 | Working out what you mean        | Understood                                   |
| `question`               | (switches to the question state) |                                              |
| `render`                 | Writing for <Agent>              | Written                                      |
| `fidelity`               | Checking your words are kept     | Checked                                      |

Use `detail` from the notification when present (e.g. candidate count). Most stages finish in under 50 ms; show a
stage only if it is still running after 120 ms, so the row doesn't flicker. Only the latest two completed stages
stay visible.

- Esc cancels (`compile.cancel`) and dismisses.

### 1.4 Question (`overlay-question-*.png`)

From a `ClarifyingQuestion`.

- Header status: **One question**.
- Question: 10 pt below header, system 17/22 semibold, tracking -0.2, `text`. Wraps; no truncation.
- Why: 4 pt below, `.body` 13, `textSecondary`.
- Options: 12 pt below, vertical stack, 6 pt gap. Each row: height 40, radius 10, padding 0 12, fill
  `surfaceSunken` at 80%, 0.5 pt `line` border; keycap with its number, 10 pt, option text `.body`.
  Hover / arrow-key selection: fill `surface`, border `lineStrong`. Click, number key, or Return on the selected row answers.
- Footer: `1–n` **Choose** · `esc` **Cancel**.
- Answering calls `compile.run` again with `answers: { [id]: option }` and returns to Compiling (stages restart from `intent`).

### 1.5 Ready: the compiled-prompt card (`overlay-ready-*.png`, `overlay-ready-codex-*.png`)

- **Header row:** target chips on the left, context on the right ("pool-hall · three.js": repo name · first stack item).
  - Chips: a segmented control. Track: padding 2, gap 2, radius 9, fill `surfaceSunken` at 85%. Chip: height 24,
    padding 0 10, radius 7, `.callout` 12 medium. Off: `textSecondary`, no fill. On: fill `primary`, text `onPrimary`.
  - Order and labels: **Claude · Codex · Cursor · Gemini** (`claude-code`, `codex`, `cursor`, `gemini-cli`).
    The detected agent is selected first. Shortcuts ⌘1–⌘4; ←/→ when the chip row has focus. VoiceOver: "Target, Claude, 1 of 4".
  - Switching calls `compile.retarget` (no model call). The prompt text cross-fades over `Duration.instant`; the well's
    height animates over `Duration.base`. Highlights appear without a second pass.
- **Well** (10 pt below header): fill `surface`, 0.5 pt `line` border, radius 14, padding 14 16. Max height 380; beyond
  that it scrolls, with a 16 pt fade at the bottom edge while more content is below.
- **Prompt text:** `Typography.prompt` (Spline Sans Mono 13, line height 21, tracking -0.1), `text`, selectable,
  wraps at the well width (≈ 66 characters). Render the string exactly as returned: no Markdown or XML styling.
- **Added terms:** each `TermUse.term` occurrence in the prompt gets a highlight: background `signalTint`, text
  `signalText`, radius 4, 3 pt horizontal padding (negative margin so text doesn't reflow). Highlight only the first
  occurrence of each term. Terms are focusable (Tab order: chips → terms → nothing else).
- **Gloss popover** (`overlay-gloss-*.png`): on hover after 300 ms, or on focus, or Space when focused. Width 288,
  padding 12 14, radius 12, fill `surfaceRaised`, 0.5 pt `lineStrong` border, `shadow.popover`. Placed above the term
  with an 8 pt gap, left edges aligned (flip below if there's no room). No arrow. Contents:
  1. Term, mono 12/16 semibold, `signalStrong`.
  2. Definition (`gloss`), `.body` 13/18, `text`, 4 pt below.
  3. "Settles" label (`.caption` 11 medium `textTertiary`, 10 pt above) + `settles` (12/17 `textSecondary`).
  4. "You said" label + `“replaces”` in mono 11.5 `textSecondary`. Omit this pair when `replaces` is absent.
     Appear `Duration.fast` / `Easing.enter`; disappear on mouse-out after 100 ms or Esc (Esc here only closes the popover).
     When learn mode is off (`gloss` absent), show term, Settles and You said only.
- **Footer** (10 pt below well, height 24): fidelity line left, hints right.
  - Fidelity (`promptSmall` mono, `textTertiary`): "● 1 term added · 4 phrases kept". The ● is 9 pt in `signalStrong`.
    Zero terms: "No terms added · 4 phrases kept". Counts: `terms.length`; `intent.specifics.length`. With no
    specifics (most short briefs weave your words into the prose), the second half reads "your words checked":
    "● 2 terms added · your words checked".
    If `specificsPreserved` is false or `untracedClaims`/`ungroundedTerms` is non-empty: warning triangle
    (`exclamationmark.triangle`) + "One of your phrases changed. Check before sending." in `danger`.
  - Hints: `↩` **Insert** · `⌘↩` **Insert and send** · `E` **Edit** · `esc`.
- **Keys:** Return inserts the prompt at the cursor of the app that was frontmost before listening.
  ⌘Return inserts and presses Return in that app. E enters edit mode. Esc dismisses (the entry stays in History).

### 1.6 Edit (`overlay-edit-*.png`)

E makes the prompt an editable text view in place: same font and size, caret in `text`, a 2 pt `focus` ring around
the well. Highlights stay on terms until their text is edited. Hints become `⌘↩` **Insert and send** · `esc` **Stop editing**.
Return inserts a newline while editing. Esc leaves edit mode and keeps the edits; Return then inserts the edited text.
History stores the edited text and marks the entry "Edited".

### 1.7 Inserted (`overlay-inserted-*.png`)

The panel morphs to a pill: height 44, radius 22, padding 0 18 0 14; `checkmark.circle` 18 pt in `success` + 8 pt +
"Inserted into Claude Code" (13 medium; use the target app's name). Morph `Duration.base`, `Easing.standard`.
Holds 1.2 s, then dismisses. VoiceOver announces "Inserted into Claude Code".
If insertion failed (no focused text field): stay on the card and show the error state with "Copy prompt" as the primary action.

### 1.8 Error (`overlay-error-*.png`)

- Header: `exclamationmark.triangle` (16 pt, `danger`) in place of the mark + title (`.headline`) + context.
- Body: 8 pt below, `.body` 13/19, `textSecondary`, max width 500.
- Footer: secondary buttons left (height 28, radius 10, padding 0 12, fill `surface`, 0.5 pt `lineStrong`), hints right.
- Copy by case (title / body / buttons, primary action on Return):

| Case                        | Title                       | Body                                                                                                                     | Buttons                            | Return      |
| --------------------------- | --------------------------- | ------------------------------------------------------------------------------------------------------------------------ | ---------------------------------- | ----------- |
| Model timeout / unreachable | Couldn't reach <provider>   | No response after 20 seconds. Your words are kept, so nothing is lost. Try again, or insert what you said as plain text. | Insert what I said · Open Settings | Try again   |
| Bad key (401/403)           | <provider> rejected the key | Check the key in Models, or switch to another model.                                                                     | Insert what I said · Open Models   | Open Models |
| No model configured         | No model to compile with    | Start Ollama or LM Studio, paste a key, or sign in to Sotto Cloud.                                                       | Insert what I said · Open Models   | Open Models |
| Nothing heard               | Didn't catch anything       | Hold the key and speak again. Check the microphone in System Settings if this keeps happening.                           | Open Sound Settings                | (dismiss)   |
| Insert failed               | Couldn't type into <app>    | Click into a text field and press Return, or copy the prompt.                                                            | Copy prompt                        | Insert      |

"Insert what I said" calls `compile.run` with `mode: "verbatim"` (no model) and inserts the result.
Use the `CompileError` message/next-step strings from the daemon when present; the table is for errors the app raises itself.

### 1.9 The settle (listening → ready)

See BRAND.md › Motion. Concretely in the overlay:

1. Words recede: opacity → 0, y −4, `Duration.fast`, `Easing.exit`.
2. Panel height animates to fit header + well + footer, `Duration.base`, `Easing.standard`.
3. Prompt lines: each visual line fades in from y +4, `Duration.base`, `Easing.enter`, `Duration.stagger` (18 ms) apart;
   lines after the 12th start together with the 12th.
4. Highlighter pass, after the last line lands: each term's `signalTint` background scales X 0 → 1 from its leading
   edge, `Duration.fast`, `Easing.highlight`, 40 ms between terms. Text is drawn before the pass; only the background moves.
5. Fidelity line fades in, `Duration.fast`.

Any key press during the settle completes it instantly and acts on the key.

---

## 2. Main window (`window-*.png`)

Standard `NSWindow`, **1040 × 660** default, min 880 × 560, unified toolbar, full-size content.
Sidebar: `NavigationSplitView` sidebar (macOS 26 floating glass sidebar), width 212, items with SF Symbols:
**History** (`clock`), **Models** (`cpu`), **Lexicon** (`book.closed`), **Settings** (`gearshape`). Row height 30,
radius 8, `.body`. Sidebar footer: mark 14 + "Hold fn to talk" (`.callout`, `textTertiary`, uses the real hotkey).
Toolbar: title (`.title3` 15 semibold) and, where shown, a search field 240 wide.
⌘, opens Settings in this window.

### 2.1 History (`window-history-*.png`)

- List column 300 wide, divider 0.5 pt `line`. Grouped by day: "Today", "Yesterday", then "Mon 14 Dec"
  (`.caption` 11 semibold `textTertiary`, padding 4 12 6).
- Row (padding 10 12, radius 10, 2 pt gap): outcome (`intent.outcome`, 13 medium, 2 lines max) · what you said
  (12 `textSecondary`, 1 line, in quotes) · meta (11 `textTertiary`): "Claude Code · pool-hall · 14:32". Selected: fill `text` at 7%.
- Detail (padding 4 24 20): "You said" label, then the full utterance (14/21 `textSecondary`). 16 pt below, the prompt
  card: radius 14, `surface`, 0.5 pt `line`, `shadow.card`. Card head (padding 10 12, bottom hairline): small chips
  (height 22, padding 0 8, 11.5) · spacer · **Copy** (`doc.on.doc`) · **Insert again** (small buttons: height 24,
  padding 0 10, 12 medium). Prompt (padding 14 16, scrolls). Card foot (padding 8 16 10, top hairline): fidelity line.
- Chips retarget the stored intent (`compile.retarget`), so history can be re-sent to a different agent.
- Search filters on utterance and prompt text. Empty history: "Nothing yet. Hold fn and say what you want." centred, `textSecondary`.
- Delete: ⌫ on a selected row, no confirmation, with Undo (⌘Z) for the session.

### 2.2 Models (`window-models-*.png`)

Inset grouped form: horizontal padding 28; group title (11 semibold `textTertiary`, margin 16 4 6); group radius 12,
`surface`, 0.5 pt `line`; rows min height 48, padding 8 14, hairline between.

- **Compile with:** "Model" + "Auto uses the first available model in the order below." + pop-up: "Auto · <resolved provider, model>"
  or a specific `<provider>/<model>`.
- **Providers** ("Drag to reorder"): one row per provider in `providerOrder`. Leading icon tile 28×28 radius 7 `surfaceSunken`
  (`laptopcomputer` for local, `key` for keys, `cloud` for Sotto Cloud, `link` for a custom URL). Name (13 medium) and one
  detail line (12 `textSecondary`). Trailing status: 7 pt dot + text (12): green `success` "Detected · 640 ms" / "Tested · 1.2 s"
  from `providers.test`; grey "Not set"; or a small button (**Sign in**, **Add key**). Row click opens its sheet (key field, model picker, Test).
- **Speech to text:** "Recogniser" + "Apple's on-device recogniser keeps audio on this Mac." + pop-up: On this Mac / Groq / OpenAI.

### 2.3 Lexicon (`window-lexicon-*.png`)

Three columns: Fields (212) · Terms (220, mono 12) · Detail. Long field names and terms truncate with an ellipsis (counts never truncate); source URLs wrap. Fields list each lexicon's `title` with its entry count.
Detail (padding 0 22 20): term (mono 15/20 semibold), definition (13/19 `textSecondary`), then labelled blocks:
**Settles**, **What the agent should do** (`implies`), **How people say it** (aliases as pills: height 22, radius 11,
`surfaceSunken`, 12 `textSecondary`), **Used when the repo has** (`stackHints`, mono 11.5), **Sources** (URLs, mono 11.5, open in browser).
Read-only in v1. Search matches terms and aliases.

### 2.4 Settings (`window-settings-*.png`)

Same form style. Groups and copy:

- **Talking:** Hotkey ("Hold to talk, release to compile.", keycap + **Change**) · Open at login (toggle).
- **Prompts:** Default target ("Used when Sotto can't tell which agent you're talking to.", pop-up) ·
  Explain added terms ("Show what each highlighted term means and the decision it settles.", toggle → `learn`).
- **What Sotto reads:** Agent sessions ("The last few turns of Claude Code and Codex sessions for the current repo, so
  follow-ups make sense. Read on this Mac only." → `readSessions`) · GitHub issues ("Look up issues and pull requests you
  mention by number, using gh." → `readGitHub`).
- Footer paragraph (12/17 `textSecondary`): "Your repo, sessions and words stay on this Mac. When you use a hosted model,
  only the trimmed request for that prompt is sent. Sotto never sends telemetry and never stores keys outside your Keychain."

Toggles: 32 × 20, on = `primary` track with `onPrimary` knob (use the system `Toggle` with `.tint(primary)`).

---

## 3. Onboarding (`onboarding-*.png`)

Window 600 × 520 (step 5: 600 × 600), centred, not resizable, titlebar hidden with traffic lights. Body padding 64 48 0.
Footer height 64, top hairline, padding 0 24: step dots left (6 pt dots, 6 gap; current is an 18 × 6 capsule in `text`,
done `textTertiary`, upcoming `lineStrong`), buttons right (height 28; primary = `primary`/`onPrimary`). Headings: 22/28 bold,
tracking -0.4 (welcome: 30/34). Lede 13/19 `textSecondary`, max width 460, 20 below.

1. **Welcome.** Mark 56 pt, 40 pt from body top. "Say it loosely. / Send it precisely." Body (14/21): "Hold a key and say what
   you want, the way you'd say it to a friend. Sotto reads your repo, works out what you mean, and writes the prompt a
   specialist would, for the agent you're using." Button **Get started**.
2. **Two permissions.** Lede: "Sotto needs to hear you and to type where your cursor is. Nothing is recorded when you're not
   holding the key." Rows (min height 60): Microphone ("To hear you while you hold the key.") and Accessibility ("To put the
   prompt into Claude Code, Codex, Cursor or your terminal."). Trailing live status, polled every 1 s:
   **Allowed** (green dot) / **Waiting for System Settings** (hollow ring) / **Allow** button when not yet requested.
   Note under the group: "Turn on Sotto in System Settings › Privacy & Security › Accessibility. This page updates on its own."
   Buttons: **Open System Settings** (deep link to the pane) · **Continue** (disabled until both are allowed).
3. **Your key.** Lede: "Hold it and talk. Let go and Sotto compiles. Try it now." A 96 × 72 keycap (radius 14) showing the
   hotkey; while held it fills `primary` with `onPrimary` text and drops 2 pt. After release: `checkmark` + "Got it. Released after
   1.4 s." in `success`. Below: segmented choice of the hotkeys the app actually supports, plus **Record another…** if custom
   recording is implemented (omit it otherwise).
4. **Pick a model.** Lede: "Any model works. You can change this any time in Models." Three radio cards (padding 12 14,
   radius 12, 8 gap; selected = 1.5 pt `text` ring): **Ollama on this Mac** "qwen3:8b is installed. Free, private, works offline."
   with a **Found** tag (`successTint`/`success`) — shown only when `providers.detectLocal` finds a server, with its real model;
   LM Studio uses the same card. **Paste an API key** "OpenRouter, Anthropic, OpenAI, Groq or Gemini. Stored in your Keychain."
   (selecting reveals a provider pop-up + secure field + Test). **Sotto Cloud** "Sign in and we run the model for you. Free to start."
   Default selection: local if found, else Sotto Cloud.
5. **Try one.** Lede: "Hold fn and describe a change to one of your projects." After the user speaks, their words appear in quotes
   (13/19 `textSecondary`) and the real compiled card below (chips, prompt at `promptSmall` 11.5/17, max height 206, fidelity footer).
   Buttons: **Try another** · **Done**. With no repo context the compile still runs; that's fine.

---

## 4. Menu bar (`menubar-menu-*.png`)

Status item: the mark as a template image (`design/logo/mark-mono-black.svg` → PDF, 16 pt). Listening: the point is drawn
filled and slightly larger (template, so it stays monochrome). Compiling: point pulses at 1 Hz (static under Reduce Motion).

Menu (native `NSMenu`, 300 wide):

```
>· Ready · hold fn to talk          (disabled header; or "Listening", "Compiling", "Needs Accessibility permission")
──────────
Recent                              (section header)
<outcome of last 3 entries, truncated with …>   (click: copy prompt; ⌥-click: insert again)
──────────
Target                Auto · Claude Code  ›   (submenu: Auto, Claude, Codex, Cursor, Gemini)
Model                         qwen3:8b    ›   (submenu: Auto + available models)
──────────
Open Sotto
Settings…                          ⌘,
──────────
Quit Sotto                         ⌘Q
```

---

## 5. Sounds and haptics

None by default. If the mac agent adds start/stop sounds, they must be off by default and under 120 ms.

## 6. Checklist for implementation review

- [ ] No hex literals in SwiftUI; all from `SottoTokens`.
- [ ] Yellow appears only on terms, the point and the fidelity dot.
- [ ] Every overlay state reachable by keyboard alone; Esc always backs out one level.
- [ ] Reduce Motion and Reduce Transparency both checked in light and dark.
- [ ] VoiceOver reads: state changes, the prompt, each term with its gloss, chip selection, insertion result.
- [ ] Copy matches this file.
