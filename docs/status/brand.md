# brand status

## Now

Design v2 (the instrument, `design/DIRECTION-v2.md`) done: tokens, motion prototype, recording, every screen
re-mocked, `design/app/SPEC.md` rewritten for the mac agent. Next: answer questions from mac as it builds v2.

## Done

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

- Orchestrator: `SOTTO.md`'s house rule "Motion is fast (120–220 ms)" contradicts DIRECTION-v2. Please change it
  to: springs (`SottoTokens.Spring.*`), interruptible, everything at rest within 450 ms.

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
- Mockups use Inter for SF Pro and simple glyphs for SF Symbols; the Mac build will look slightly different.
