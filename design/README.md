# design/

Sotto's design source for Direction v4 "Measured" (`DIRECTION-v4.md`): tokens, the logo and app icon, UI icons,
the bundled app icons, photos, and the mockups and motion prototype. Read `BRAND.md` for what the brand is and
`app/SPEC.md` for the window and the overlay. This file says where things come from and how to rebuild them.

| What           | Source                                        | Build                                                                                        | Output                                                                                                    |
| -------------- | --------------------------------------------- | -------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------- |
| Tokens         | `tokens.json` (W3C design tokens)             | `bun design/build.ts` (`--check`; tested)                                                    | `apps/mac/Sources/SottoKit/Theme/Tokens.generated.swift`, `app/v4/tokens.css`                             |
| Logo           | `logo/source/{geometry,wordmark,make}.py`     | `python3 -I design/logo/source/make.py`                                                      | `logo/*.svg`, `icon/*.svg`, `icon/Sotto.icon`, `icon/menubar/*.svg`, `logo/source/marks.json`             |
| Logo (Swift)   | `logo/source/marks.json`                      | `python3 -I apps/mac/scripts/make-logo.py`                                                   | `apps/mac/Sources/SottoKit/Logo/Logo.generated.swift`                                                     |
| Icon PNGs      | the SVGs above                                | `node design/icon/make-icon.cjs`                                                             | `icon/icon-1024.png`, `icon/Sotto.iconset`, `icon/menubar/*.png`, `logo/png/*.png`                        |
| Logo sheet     | `logo/source/marks.json`                      | `node design/logo/sheet.cjs`                                                                 | `logo/sheet.png` (the six directions, sizes, menu bars, icons, lockups)                                   |
| UI icons       | `icons/ui-icons.ts`                           | `bun design/icons/make-icons.ts` (`--check`)                                                 | `icons/ui/*.svg`, `icons/ui/sprite.svg`, `icons/swift/SottoIcons.generated.swift`, `icons/icon-sheet.png` |
| App icons      | the owners' sites, unaltered                  | none (`brand-icons/SOURCE.md` records each)                                                  | `brand-icons/*`                                                                                           |
| Mockups        | `app/v4/mockups.cjs`, `app/v4/screens.css`    | `node design/app/v4/mockups.cjs` (`--only=a,b`)                                              | `app/png/v4/*.png`; `app/v4/lint.cjs` fails on any literal value                                          |
| Grid, compare  | the live mockup layout                        | `node design/app/v4/annotate.cjs`                                                            | `app/png/v4/home-dark-grid.png`, `compare-reference.png` (needs `SOTTO_REFERENCE=<image>`)                |
| Text audit     | the rendered mockups                          | `node design/app/v4/textaudit.cjs`                                                           | fails on wraps, orphans, clipped text and stat baselines (SPEC §4.9)                                      |
| Textures       | `treatment/treat.py`, `treatment/textures.js` | `python3 -I design/treatment/treat.py palettes design/images design/treatment/palettes.json` | `treatment/palettes.json` (24 colours, low/high per image); spec in `treatment/TEXTURES.md`               |
| Texture motion | `treatment/proto/scenes.js`                   | `node design/treatment/proto/record.cjs`                                                     | `treatment/motion/*.mp4`, `treatment/stills/*.png`                                                        |
| Type specimen  | `fonts/specimen.cjs`                          | `node design/fonts/specimen.cjs`                                                             | `fonts/specimen.png`                                                                                      |

The `.cjs` renderers need Playwright on `NODE_PATH` (`NODE_PATH=$(npm root -g)`). The logo scripts need
`skia-pathops` and `fonttools` (`pip install skia-pathops fonttools`).

## Logo

The mark is "Breath", a filled comma built from two circles and one tangent (`BRAND.md` has the construction and
why). `geometry.py` holds the six directions compared on the sheet; `make.py` writes every file from the chosen one.
Every exported path is cubic-only (M/L/H/V/C/Z): Skia folds raised cubics back into quadratics, so exports go
through a pen that raises each one exactly. The wordmark is Host Grotesk SemiBold outlined from the variable font,
with the t–t crossbars joined. Never edit the SVGs by hand; change the source and rebuild, then rebuild the Swift.

## Icons

Two sets, never mixed up.

- **Sotto's UI icons**: 33 line icons on a 20 pt grid, 1.5 pt stroke, round caps and joins. They replace SF
  Symbols in the sidebar, set-up cards, settings, history actions and the overlay's buttons. Add one in
  `icons/ui-icons.ts` with where it's used, run the build, and look at the sheet before you commit it.
- **App icons**: each company's own icon, downloaded from its official site and never redrawn, recoloured or
  cropped (`brand-icons/`, with the URL and date in `SOURCE.md`), used only to show which app a prompt goes to. In
  the Mac app the installed app icon (`NSWorkspace`) always wins; these are the bundled fallback. The mockups draw
  them as squircle tiles; a bare mark sits on a neutral `bg.raised` tile. The older Simple Icons marks
  (`icons/brand/`, CC0, pinned in `icons/package.json`) are SVG only now, for the motion prototype and the icon sheet; the Swift file holds UI icons alone.

`SottoIcons.generated.swift` is plain SwiftUI with no assets. Mac copies it byte for byte
(`apps/mac/scripts/sync-icons.sh`), so after any `make-icons.ts` change, mac re-runs that script.

## Photos

The user's series lives in `images/` (the brief is `IMAGES.md`), cropped to the v4 slots (`DIRECTION-v4.md` §6):
set-up covers, onboarding, agent headers, the plan strip and empty states. Photos are never tinted, blurred or put
under text. People can override them with their own folder (`images/README.md`).

## Fonts

- **SF Pro and SF Mono** are the app's only faces (system fonts, not in the repo). The mockups render on Linux with
  Inter and Spline Sans Mono standing in.
- **Host Grotesk** (OFL, `fonts/host-grotesk/`): the wordmark and brand display. `fonts/specimen.png` compares it
  with Söhne and Timeless Sans; those two are licensed, never downloaded, and were captured from their owners' own
  pages.
- **Spline Sans Mono** (OFL): code in the mockups and on the site.

## History

`explorations/` keeps what v4 replaced: `v3/` (the v3.2 brand, tokens, auras, Syne, motion and PNGs; the frozen
site still reads `web/tokens.css`), `settle/` (the v3.1 logo) and the v1 photo brief. Nothing there is built.
