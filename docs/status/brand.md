# brand status

## Now

Design v3.2 is in (DIRECTION-v3 §10–15). For mac: the tokens (true black, `cardEdge`/`cardHighlight`,
`Glow.display`, `Agent.*`, `Bloom.*`, `Aura.*`, `Meter.*`, `Spring.meter|swing|pop|liquid`,
`Duration.countUp|fly|checkDraw|cardStagger`, `DisplayFont` Syne), `design/icons/swift/SottoIcons.generated.swift`
(38 UI icons + 31 Simple Icons marks), `design/auras/*.jpg`, and SPEC §3.2 (meter, wake), §3.6 (the fly), §4
(true black, History, the window's motion moments). See Asks for the two copy-in steps.

## Done

- **Design v3.2: true black, real icons, auras, Syne, History, glitch-free motion** (09f336a, efcf05e, b8b04ca,
  2c3df10, 9a84e25 and the v3.2 window commit).
  - Glitch hunt, frame by frame at 60 fps and 4x (before/after: `design/app/motion/glitch-fixes-v3.2.png`): square
    corners past the rounded shape; pill glyphs lingering in the growing card; the said box and Show all arriving
    before their text; a long empty container; Show all riding over the lines it uncovers; a double prompt and a
    label outside its chip on agent switch; the pager slicing and ghosting the old transcript; the fold cutting
    content; the hint over moving body text; overflow lines under the footer before the fade; an antialiased seam
    in the fill; the same agent label re-swapped. Fixed by one rule (§15): the container owns clip, shadow and
    stroke, content rides its scale, arrives only once the container is larger (w/W ≥ 0.8) and leaves first.
  - Meter: per-bar critically damped springs on a smoothed band signal (attack 25 / release 140 ms, a travelling
    wave, per-band texture), symmetric stretch, soft white gradient, faint glow, breathing at rest, 120 Hz. The
    wake swings the Settle line once and splits its point into the bars; on insert the point flies to the caret.
  - Icons: 38 UI icons (20 pt, 1.6 stroke, on the Settle curve) and 31 brand marks from Simple Icons 16.41.0
    (CC0, pinned via bun in `design/icons`), as SVGs, sprites and SwiftUI paths; `make-icons.ts --check` and tests
    keep them fresh. Not in Simple Icons, never drawn: OpenAI (Codex, ChatGPT), VS Code, Slack, Terminal, Messages.
  - Auras: eight procedural landscapes (`design/auras/make_auras.py`), 64 × 40, about 1 KB each; contact sheet.
  - Type: Syne (OFL) for display, subset to 31 KB WOFF2; specimen and the why in BRAND.md.
  - Window: true black with glowing display type, the bloom, auras, Syne, the icons; History per §14 (filters,
    sticky days, prompt cards, compact dictations, in-place expansion with an aura header). Overlay: Sotto icons,
    Simple Icons app tiles, the agent mark in the footer flips on ⇥. Mockups re-rendered, dark and light.
  - Motion moments (each < 600 ms, skipped under Reduce Motion): the wake, the fly to the caret, count-up stats,
    self-drawing checks, liquid selection (sidebar, settings nav, filters), staggered history cards, popping term
    chips, the brand flip. Recordings: `motion/overlay-v3.mp4` (with 4x close-ups of the meter and the morph),
    `motion/window-v3.mp4`, `motion/morph-2x.gif`.
  - Trace (real time, 2x): 22 morphs, 816 frames, 768 presented, 0 dropped, 0 layout, 0 paint, longest main-thread
    task 3.9 ms.

- **Design v3.1: smooth motion, the logo, the window.**
  - Tokens (21f42ea, then this pass): springs are `{duration, bounce}` (morph 0.42/0.12, appear 0.32/0.18,
    settle 0.32/0); Swift `SpringParams(duration:bounce:)`, `.spring(duration:bounce:)`; `window.*` light/dark
    pairs → `SottoTokens.Window.*` and `--window-*`; v2 `instrument`, `radius.sheet`, `shadow.instrument`,
    `spring.pop|snappy` removed; `duration.blurStagger` 30 → 24 ms. Verified: `build.test.ts` (window text ≥ 4.5:1
    on content, card, cardHover, sidebar and sheet in both modes; morph peak < 1%, appear 1–3%); the generated Swift
    type-checks against the stub SDK.
  - Prototype rebuilt (1afe5b6): one container on one vector spring (x, w, h, r) with velocity kept through
    reversals; content laid out at its final size under a counter-scaled mask; Show all, pager and agent height
    changes on the same spring, anchored at the pill edge; meter and rim interpolate at display rate; the tour
    adds Show all and a reversal (esc mid-expand). Transform and opacity only.
  - Trace (`design/app/prototype/trace.cjs`, real time, 2x, 58 s): 22 morphs, 795 frames, 0 dropped, 0 layout,
    0 paint, longest main-thread task 10.5 ms. Same harness on the first 21.5 s of the v3 prototype vs v3.1:
    v3 dropped 130 frames with 934 layouts and 3,075 paints (its morph: 42 layouts, 125 paints); v3.1 dropped 2
    with 55 layouts and 175 paints, none inside a morph.
  - Logo (acf8083): five marks compared at 16/32/128, in a menu bar and as a dock icon; "Settle" chosen (a voice
    line that swings once, rings down and settles into one point). Lowercase Host Grotesk 520 lockup; black
    squircle icon, `Sotto.icon` (Icon Composer: black fill, wave and point layers), iconset with a heavier small
    cut, menu bar template at 16/18 pt. The overlay's menu bar uses it. Site favicons left alone (site frozen).
  - Window (a89cb40 and this pass): Home, Home with an expanded history row, Agents, Lexicon, Shortcuts and the
    Settings sheet (General, Dictation with the Parakeet download, Models, Context & privacy), dark and light,
    from `window.cjs` + `screens.css`. SPEC.md §0–3 updated (springs, fixed-frame content, reversal, trace), §4
    rewritten as the window spec.
  - Recordings: `overlay-v3.mp4` (57 s, 1440×900, 60 fps, 3.9 MB) and `window-v3.mp4` (19 s, 1.5 MB, from
    `design/app/window-demo.cjs`: a set-up card ticking, scrolling, a history row expanding, sidebar navigation,
    the settings sheet opening and switching pane); a 2x morph GIF for review.
  - Self-critique, two passes. Motion, frame by frame against v3: the bottom fade showed square corners through
    the rectangular mask, the pill's glyphs and the insert check sat under the card's fade on the fold, the clip
    cut the icon as the pill shrank, "Show all" covered the transcript; all fixed. Window against the Willow
    screenshots: agent icons read as a cluttered strip (now 30 pt circles with a 2 pt ring), set-up lines
    truncated (shortened), the Models sheet overflowed (merged), agent card rows misaligned (fixed sample height).
    The mark at 16 px reads as a wave and a point in the menu bar; the 16 px app icon uses the small cut.

- **Design v3: the overlay.**
  - Tokens (5e9ded3): `overlay.*` (black surface, raised, text roles, accent, danger, primary, keycap, the conic
    `rim` gradient, rim width/glow/opacity/turn, `compileWave`, `blurIn`/`blurOut`), `spring.appear|settle`,
    `spring.morph` 0.46/0.80, `radius.pill` 20 + `card|box|row|keycap`, `shadow.pill`, `duration.exit` 160,
    `blurStagger` 30, `settle` 500. Swift: `SottoTokens.Overlay.*`, `BlurParams`, `SottoTokens.Spring.appear|
    morph|settle`. Verified: `build.test.ts` (appear overshoots > 3%, settle < 1%, every spring at rest ≤ 500 ms,
    overlay text ≥ 4.5:1 on surface and raised, keycap ≥ 3:1, outputs current); the generated Swift type-checks
    against the stub SDK (`swift build --target SottoUI` with only `Tokens.generated.swift`).
  - Prototype `design/app/prototype/overlay.html` (hold Space; double-tap to lock; `?autoplay` plays a 50 s
    tour through Ghostty, Cursor and a light Terminal, a question and an error). The shape is drawn on a fixed
    560 × 660 canvas like the app's panel (frame, radius, conic rim via `createConicGradient` + a blurred copy);
    content sits in a box that follows the shape (layout, not clip-path) and blurs in with `filter: blur()` +
    transform. Dot meter with per-dot delay and spring wobble, compile wave, pager over 3 real compiles, ⇥ agent
    re-render with a blur cross-fade, ⌘ → "Insert and send", insert → pill → yellow check → circle. App icons and
    glyphs are drawn for the prototype (no third-party artwork).
  - Recording `design/app/motion/overlay-v3.mp4` (50.2 s, 1440×900, 60 fps, H.264, 3.5 MB), frame-stepped, with
    a camera that zooms to the pill and card. Verified with ffprobe and a contact sheet of every scene.
  - 32 PNGs @2x in `design/app/png/`: 12 overlay states (pill, listening, locked, compiling, card, codex,
    insert-and-send, pager, cursor, question, error, inserted) over dark and light desktops, and History,
    History expanded, Lexicon, Settings in dark and light (§4: black / #1C1C1E rows; white / #F2F2F7 rows, black
    primary). v2 instrument prototype, video, keyframes and the v2 overlay, onboarding and menu bar PNGs removed.
  - Self-critique against the four reference screenshots at the same scale, three passes: dots read as bars and
    the icon crowded the pill (retuned, see Asks); the rim was too saturated (wider, softer glow, stroke at 88%);
    pager reads "3 / 3"; the insert moment sat small at the frame edge (camera follows the fold; pasted text
    capped with a fade); mockups hide the tour captions.
  - `design/app/SPEC.md` rewritten for v3; BRAND.md motion and overlay colour sections updated.

- **Design v2: the instrument.**
  - Tokens: `spring.pop|snappy|morph` (SwiftUI response/damping → `SottoTokens.Spring.*` as `Animation`; web
    `--spring-*` as sampled `linear()` with a cubic-bezier fallback), `easing.out`, `duration.settle` 450,
    `instrument.*` (always-graphite roles), `radius.pill|sheet`, `shadow.instrument`. Verified in `build.test.ts`:
    every spring settles ≤ 450 ms, closed-form step response and critical damping, instrument text ≥ 4.5:1 over a
    white and a black desktop.
  - Prototype `design/app/prototype/instrument.html` (open it, hold Space; `?autoplay` plays the tour). One virtual
    clock drives interruptible JS springs with the token values; data is real `examples.json` output via `sync.ts`.
    Verified in `prototype.test.ts`: JS spring matches the token step response within 0.01, retargeting keeps
    position and velocity, the dictation cleaner matches the Swift tests, verbatim ranges.
  - Recording `design/app/motion/instrument.mp4` (69.6 s, 1440×900, 60 fps, H.264, ~3 MB): frame-stepped capture
    (`record.cjs` advances the clock 1/60 s and screenshots each frame), so no dropped frames. Key frames @2x in
    `design/app/motion/keyframes/`.
  - 40 PNGs @2x in `design/app/png/` (overlay states 1–11 are frozen prototype frames; window, onboarding, menu bar
    from `render.cjs` + `screens.css`), light and dark. v1 PNGs and `mockup.css` removed.
  - `design/app/SPEC.md` rewritten (fixed transparent `NSPanel`, SwiftUI shape morph, hit-testing, key handling,
    meter maths, three-tone body, states table with token springs, window/onboarding/menu bar). BRAND.md motion,
    instrument colour and menu bar sections updated. DIRECTION-v2 numbers corrected (see Decisions).

- **Identity (phase 1).** Direction "Point" chosen from three boards (`design/explorations/*.png`); reasons in `design/BRAND.md`.
  - `design/BRAND.md`: essence, positioning, voice, logo, icon, colour (light + dark, contrast table), type, space, motion (the settle), iconography, imagery, do/don't.
  - `design/tokens.json` (W3C design tokens) → `bun design/build.ts` writes `design/web/tokens.css` and
    `apps/mac/Sources/SottoUI/Theme/Tokens.generated.swift`. `bun design/build.ts --check` fails on stale outputs.
  - Verified: `design/build.test.ts` (outputs up to date, every text role ≥ 4.5:1 on every surface in both modes,
    durations ≤ 220 ms (v2: springs settle ≤ 450 ms), parser errors). Swift output typechecks with `swiftc -typecheck -swift-version 6` on Linux
    (pure part; the SwiftUI/AppKit bridge is behind `#if canImport(SwiftUI) && canImport(AppKit)`, so it is only
    compiled on macOS: mac agent, please confirm it builds in CI).
  - Logo SVGs `design/logo/` (mark, wordmark, lockup × on-light/on-dark/mono-black/mono-white), outlined, rendered and checked at 16–128 px.
  - App icon `design/icon/` (SVG, 1024 PNG, full `Sotto.iconset`, flat layers for Icon Composer), favicons in `design/web/`.
  - Fonts with OFL licences: `design/fonts/host-grotesk/`, `design/fonts/spline-sans-mono/` (variable TTFs).

- **App design spec (phase 2).** `design/app/SPEC.md` + 38 PNGs @2x in `design/app/png/` (light + dark): overlay
  (listening, compiling with stages, question, ready, ready retargeted to Codex, gloss popover, edit, inserted, error),
  main window (History, Models, Lexicon, Settings), onboarding (5 steps), menu bar menu. Rendered from
  `design/app/render.cjs` + `mockup.css` at true point sizes. Prompts and the question are real `@sotto/core` output from
  `design/examples/examples.json` (see below). Lexicon screen reads `lexicons/*.json`.

- **Site (phase 3).** New site in `rayhankhilji/sotto-app` (serves sottovoice.online on Vercel): hero demo that replays
  real compiler output and retargets across Claude Code / Codex / Cursor / Gemini CLI, then how it works, what it
  reads, specialist terms, per-agent formats, models (incl. local), privacy, pricing, download, FAQ. Plain HTML/CSS
  plus one 26 KB (6.5 KB gzip) module built with Bun; built files committed at the repo root so Vercel needs no build.
  Zero layout shift (demo is rendered statically; playback toggles opacity), reduced motion skips playback, no
  third-party requests. Verified: Playwright at 1440/390, light/dark, no console errors, no horizontal overflow,
  chips/tabs/arrow keys; curl on the preview gate (401 without credentials, 200 with, robots.txt disallow, noindex).
  - What the site takes from here, via its `site/sync.ts`: `design/web/` (tokens.css, woff2 subsets, favicons),
    `design/logo/lockup-on-light.svg`, `design/examples/examples.json` and the model note from `intents.json`.
  - `design/examples/`: `examples.ts` runs four utterances through the real core. `--live <provider/model>` makes the
    one model call per example (after `scripts/openrouter-budget.sh`) and records the replies in `intents.json` with
    `_meta` (model, core commit, date); `--only a,b` re-records just those. Without `--live` it replays them
    offline; `--check` reports drift from today's core. `examples.json` is a pinned snapshot (the site and the
    mockups show exactly it), recorded with **Claude Sonnet 5.5 via OpenRouter at the final core (`bbfbdcb`)**, one live call per example. Its test checks
    the snapshot's fidelity and that the replies still run through today's core, not equality, so compiler work
    never breaks the gate.

## Notes for other agents

- **mac (v3):** `design/app/SPEC.md` replaces the v2 spec. Same panel rules (fixed transparent `NSPanel`, never
  animate the window frame, hit-test the visible shape, key only with a card, paste first). New: the pill anchors
  beside the focused field via AX (§1.1), the rim is an `AngularGradient` stroke + a blurred copy, everything
  blurs in (`Overlay.blurIn` on `Spring.appear`). The window needs v3 light/dark colour tokens; ask and I'll add them.

- **mac (v2):** `design/app/SPEC.md` replaces v1. The overlay is one fixed transparent `NSPanel` sized to the largest
  state; pill ↔ sheet is pure SwiftUI shape/frame animation on `SottoTokens.Spring.morph`. Never animate the
  `NSWindow` frame; hit-test only the visible shape; the panel becomes key only while a sheet shows. Paste first,
  then fold. The prototype is the timing reference.

- **mac:** use `SottoTokens.Colors.<role>.color` (dynamic light/dark), `SottoTokens.Typography.prompt.font` for prompt text,
  `SottoTokens.Duration/Easing` for motion. App chrome uses SF Pro (system text styles); bundle only
  `design/fonts/spline-sans-mono/SplineSansMono-Variable.ttf` (+ Italic) and register them at launch. Icon:
  `design/icon/Sotto.iconset` (run `iconutil -c icns`), or the layers in Icon Composer.
- **mac:** build the UI from `design/app/SPEC.md`; every number is in points and every string is final copy.
- **compiler (earlier):** retrieval missed natural phrasings in my examples ("I press jump right at the edge and nothing happens" found
  no coyote-time candidate; "smoky ... beams of light" found no volumetric-light). I rephrased the examples to hit existing aliases.
- Don't edit the generated files; change `design/tokens.json` and run `bun design/build.ts`.

## Decisions

- v3.2: `window.textTertiary` stays white 50% in dark, not §10's 36%: 36% on black is 3.1:1 and fails the house
  4.5:1 rule for the times and meta lines it carries. 36% is `textQuiet`, for decoration only (hairlines, the
  quote mark). Mac's `WindowInk.textTertiary` uses 36%; see Asks.
- v3.2: the display face is Syne over Funnel Display, Familjen Grotesk and Schibsted Grotesk (each read as one
  more neutral grotesk next to SF). Stats use `lnum tnum`: Syne's default figures are old-style.
- v3.2: aura file names are themes, not seeds, so the FNV pick spreads them and a user's file named after a seed
  wins; the mockups compute the same pick as `AuraCatalog`, so they show what the app will.
- v3.2: aura cards keep white text on the scrim in light mode too (a dark island), rather than a light scrim
  that would wash the landscape out. The plan card's aura is quieter (a darker scrim, 1.1× saturation): it sits in
  the sidebar on every page.
- v3.2: Codex has no Simple Icons mark (OpenAI asked to be left out); it shows the installed app icon, else a
  monogram or ring in its tint. The overlay's app tiles are now Simple Icons marks (Ghostty, Cursor) and a
  neutral tile for Terminal, replacing v3.1's hand-drawn look-alikes.

- v3.1: the web prototype draws the shape from slices (scaled discs and rects, quarter-arc hairlines) and reveals
  content through a static mask on a scaled wrapper, because every alternative (clip-path, overflow clip, inline
  SVG under a scaling ancestor, removing nodes mid-morph) repainted each frame in the trace. SwiftUI keeps the
  simpler shape + clipShape, with the card content on a fixed frame so it never rewraps.
- v3.1 window: switches are white with a black thumb in dark (black / white in light), not the system blue, to
  keep the window black and white like the card. Agent icons in mockups are neutral stand-ins; the app uses the
  real icons from the system.
- v3.1 window mockup user is "Alex Kim"; no real names in mockups.

- v3: the prototype morph is a canvas-drawn shape plus a layout box that follows it, not `clip-path`, so it maps
  one-to-one onto a SwiftUI shape frame animation with clipped content.
- v3: onboarding and menu bar mockups withdrawn rather than restyled half-way; the SPEC tells mac to keep their
  structure on the window palette until v3 mockups exist.
- v3 error copy for model and insert failures is in SPEC §3.8 (DIRECTION-v3 gave only titles).

- v2 changes to DIRECTION-v2, each proven by a mockup: meter pitch 4 → 6 pt (13 bars at 4 pt are 50 pt, not 76);
  `inkTertiary` 40% → 45% (40% fails 4.5:1 over a white desktop); sheet max `min(460, 50% of the visible screen)`;
  gloss on ← → instead of Tab (⇥ already switches agents) and it adds "You said …"; the prompt body in three tones
  (your words white, Sotto's scaffolding 62%, added terms white + underline) instead of flat 88%, because the flat
  sheet read as a generic dark card; History stats show said → sent as an expansion (real data: 133 → 319 words),
  not a compression; the error shake is keyframed (a `pop` spring gives barely one cycle).
- The prototype morphs the shape with `clip-path: inset(… round r)` (paint, not transform). Fine for a prototype; in
  SwiftUI it is a shape frame animation inside the fixed panel.

- Yellow (`#FFD43D`) is reserved for what Sotto added (terms, the point). Buttons are graphite/paper. Why: the rule is the product, and it keeps us clear of Claude's terracotta, Gemini's gradient and the pastel dictation apps.
- App chrome in SF Pro, prompts in Spline Sans Mono; Host Grotesk for site and wordmark. Why: native on macOS 26; our identity in-app is the prompt itself.
- Token colours as hex strings (`#RRGGBBAA` for alpha), dimensions/durations as `{value, unit}` objects. Light/dark as parallel `color.light` / `color.dark` groups; the build fails if a role is missing in either.
- Logo/icon generators are dev tools (`fonttools` in Python for wordmark outlines; Playwright for rasterising). Outputs are committed; nothing in the product build depends on them.

- The site stays outside the monorepo (user's call): `apps/web` is gone; the token CSS goes to `design/web/` and the site copies it.
- Hero outputs come from Claude Sonnet 5.5: cleaner briefs than Haiku 5.5 in a side-by-side run (Haiku wrote "Runs on the
  speaker's laptop"). The question example is "let people share a list with someone else"; the original "levels different
  every time" compiled straight to a prompt with a live model, so it no longer showed a question.
- Final core writes short briefs as plain prose for every agent (structure only for bigger briefs), so the site now
  says that, and the formats section shows each agent's layout for longer briefs (section order from core's renderer)
  instead of four near-identical prompts. "Kept word for word" underlines runs of 4+ of your words that the prompt
  repeats verbatim; the card line reads "your words checked" when core keeps no separate quoted phrases (also in SPEC).
- `TermUse.use` is the sentence the prompt itself contains, so the popover doesn't repeat it; the "Specialist words"
  figure shows exactly that sentence instead of a line excerpt.
- Site fonts use `font-display: optional` (no swap, no shift): a first visit on a slow connection may show the system font.

## Asks

- Mac (v3.2 tertiary text): `WindowInk.textTertiary` is white 36% in dark; design's token is 50% because 36% on
  black is 3.1:1 (times, meta lines and counts need 4.5:1). Please read `SottoTokens.Window.textTertiary`, and use
  `textQuiet` (36%) only for decoration.
- Mac (v3.2 moments): SPEC §4 lists the window's moments with their tokens (count-up, self-drawing check, liquid
  selection, staggered cards, popping chips, brand flip, filters); §3.2 the meter and wake; §3.6 the fly.
- Mac (v3.2 auras): the eight bundled auras are `design/auras/*.jpg` (64 × 40, about 1 KB each). Please copy them
  into `Contents/Resources/Auras/` in `bundle.sh`, where `Auras.shared` reads. Their names are themes, not seeds,
  so the hash spreads them and a user's file named after a seed (`claude-code.jpg`) still wins.
- Mac (v3.2 icons): `design/icons/swift/SottoIcons.generated.swift` is generated SwiftUI (no assets): `SottoIcon`
  (38 UI icons, 20 pt, 1.6 stroke; draw with `SottoIconImage(icon:size:)`, which scales the stroke) and `SottoBrand`
  (31 Simple Icons 16.41.0 marks, CC0; `SottoBrandShape`, filled, in `hex` or the text colour). Copy it into
  `apps/mac/Sources/SottoUI/Theme/` (or let design own `Icons.generated.swift` there, like `Tokens.generated.swift`),
  then point `UIIcon` at it role for role: home, agents, lexicon, shortcuts, general, dictation, models, privacy,
  account, microphone, more keep their names; github → `SottoBrand.github` (or `SottoIcon.branch`); the remaining
  SF Symbols map to close (xmark), search (magnifyingglass), general (gearshape), warning, textCursor, app
  (app.dashed), plus, play, stop, chevronLeft/Right/Down, check, copy, returnKey, tab, retry, said. `BrandIcon`'s last
  fallback before the tint monogram: `SottoBrand` for Claude Code (`claude`), Cursor, Gemini (`googlegemini`).
  Simple Icons has no OpenAI, VS Code, Slack, macOS Terminal or Messages mark: keep the installed icon or the tint;
  never draw one.

- Orchestrator: DIRECTION-v3 §6 says stagger 24 ms; the token `duration.blurStagger` is now 24 ms to match (was
  30). §7 asks for the mark to work white on black: the lockup and icon are pure white / black now, not the v2
  graphite and paper; BRAND.md says so.
- Orchestrator: when the site unfreezes, run `node design/icon/make-icon.cjs --site` to give it the new favicons.

- Orchestrator: adopt these DIRECTION-v3 pill numbers, tuned against the reference at the same scale (SPEC §3.2
  lists both; mac uses the tuned ones unless you say no): app icon 24 → 20, dot 3 → 2.5, pitch 6 → 5, width
  `3 + 11·level·env` → `2.5 + 6·level·env`, opacity boosted `min(1, 1.6·level·env)`. At the brief's numbers the dots
  read as bars and the icon crowds the 40 pt capsule. Also: everything at rest within 500 ms, not 450 (the
  `morph` spring at 0.46/0.80 settles at ~470 ms).
- Orchestrator: `SOTTO.md`'s house rule "Motion is fast (120–220 ms)" still contradicts the springs; please change
  it to: springs (`SottoTokens.Spring.*`), interruptible, blur-in, at rest within 500 ms.

- Sotto Cloud Pro price is undecided; the site says "Pro pricing will be announced at launch" (marked with an Ask comment in
  `site/src/index.html`). Give me a number and I'll add it.
- Orchestrator: `SOTTO.md` (ownership table line 132, line 139) and the root `README.md` (line 17) still mention `apps/web`;
  the site is now `rayhankhilji/sotto-app/site/` and the token CSS is `design/web/tokens.css`.

## Risks

- The site shows the Cloud free tier as "a weekly allowance" and Pro as "removes the weekly cap and adds a stronger model",
  from cloud's starred (unconfirmed) decisions. If those change, update the pricing copy.
- Vercel: there is no `build` script and `.vercelignore` hides `package.json`, so Vercel should serve the committed files
  as is. Not verified on Vercel itself (no access); check the first deploy after merging.
- The SwiftUI bridge in `Tokens.generated.swift` can't be compiled on Linux; only the pure part is verified here
  (now including `SpringParams.animation` and `SottoTokens.Spring.pop|snappy|morph`).
- Mockups use Inter for SF Pro and drawn glyphs and app icons for SF Symbols and real icons; the Mac build will
  look slightly different (SF is a touch narrower).
- v3 prototype gaps: the answered question has no recorded compile, so the tour folds to the compiling pill and
  stops there; the Cursor editor backdrop stays dark over a light desktop.
