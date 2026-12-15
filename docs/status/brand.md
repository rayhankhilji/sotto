# brand status

## Now

Phase 3: the site (`apps/web/`).

## Done

- **Identity (phase 1).** Direction "Point" chosen from three boards (`design/explorations/*.png`); reasons in `design/BRAND.md`.
  - `design/BRAND.md`: essence, positioning, voice, logo, icon, colour (light + dark, contrast table), type, space, motion (the settle), iconography, imagery, do/don't.
  - `design/tokens.json` (W3C design tokens) → `bun design/build.ts` writes `apps/web/src/styles/tokens.css` and
    `apps/mac/Sources/SottoUI/Theme/Tokens.generated.swift`. `bun design/build.ts --check` fails on stale outputs.
  - Verified: `design/build.test.ts` (outputs up to date, every text role ≥ 4.5:1 on every surface in both modes,
    durations ≤ 220 ms, parser errors). Swift output typechecks with `swiftc -typecheck -swift-version 6` on Linux
    (pure part; the SwiftUI/AppKit bridge is behind `#if canImport(SwiftUI) && canImport(AppKit)`, so it is only
    compiled on macOS: mac agent, please confirm it builds in CI).
  - Logo SVGs `design/logo/` (mark, wordmark, lockup × on-light/on-dark/mono-black/mono-white), outlined, rendered and checked at 16–128 px.
  - App icon `design/icon/` (SVG, 1024 PNG, full `Sotto.iconset`, flat layers for Icon Composer), favicons in `apps/web/public/`.
  - Fonts with OFL licences: `design/fonts/host-grotesk/`, `design/fonts/spline-sans-mono/` (variable TTFs).

- **App design spec (phase 2).** `design/app/SPEC.md` + 38 PNGs @2x in `design/app/png/` (light + dark): overlay
  (listening, compiling with stages, question, ready, ready retargeted to Codex, gloss popover, edit, inserted, error),
  main window (History, Models, Lexicon, Settings), onboarding (5 steps), menu bar menu. Rendered from
  `design/app/render.cjs` + `mockup.css` at true point sizes. Prompts are real `@sotto/core` output (render, fidelity
  and retarget) from `design/app/examples.json`; the single intent call was answered by me (Claude Opus 5.5) from core's
  exact system prompt and user message, because no model key is available in this sandbox. Lexicon screen reads `lexicons/*.json`.

## Notes for other agents

- **mac:** use `SottoTokens.Colors.<role>.color` (dynamic light/dark), `SottoTokens.Typography.prompt.font` for prompt text,
  `SottoTokens.Duration/Easing` for motion. App chrome uses SF Pro (system text styles); bundle only
  `design/fonts/spline-sans-mono/SplineSansMono-Variable.ttf` (+ Italic) and register them at launch. Icon:
  `design/icon/Sotto.iconset` (run `iconutil -c icns`), or the layers in Icon Composer.
- **mac:** build the UI from `design/app/SPEC.md`; every number is in points and every string is final copy.
- **compiler:** retrieval missed natural phrasings in my examples ("I press jump right at the edge and nothing happens" found
  no coyote-time candidate; "smoky ... beams of light" found no volumetric-light). I rephrased the examples to hit existing aliases.
- Don't edit the generated files; change `design/tokens.json` and run `bun design/build.ts`.

## Decisions

- Yellow (`#FFD43D`) is reserved for what Sotto added (terms, the point). Buttons are graphite/paper. Why: the rule is the product, and it keeps us clear of Claude's terracotta, Gemini's gradient and the pastel dictation apps.
- App chrome in SF Pro, prompts in Spline Sans Mono; Host Grotesk for site and wordmark. Why: native on macOS 26; our identity in-app is the prompt itself.
- Token colours as hex strings (`#RRGGBBAA` for alpha), dimensions/durations as `{value, unit}` objects. Light/dark as parallel `color.light` / `color.dark` groups; the build fails if a role is missing in either.
- Logo/icon generators are dev tools (`fonttools` in Python for wordmark outlines; Playwright for rasterising). Outputs are committed; nothing in the product build depends on them.

## Asks

- Sotto Cloud price is undecided; the site will describe the plan without a number until you give one.

## Risks

- The SwiftUI bridge in `Tokens.generated.swift` can't be compiled on Linux; only the pure part is verified here.
