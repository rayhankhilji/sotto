# brand status

## Now

Direction v4 "Measured" is in. Mac has adopted the tokens, the Breath logo, Cerulean, the brand icons and the
audited icon set (9a09f33, 77a102f, 4250366).

The user answered on the logo: "make the comma a ghost by adding 2 holes as eyes". The mark is now **the ghost**:
Breath's comma with two eye counters, plus a small cut whose eyes snap to the 16 pt menu bar pixels and whose
tail is shorter. `design/logo/sheet.png` sets it beside the plain comma. `Logo.generated.swift` keeps the same API,
so mac needs no code change; mac re-bundles the regenerated icon and menu bar PNGs.

## Done (v4)

- 45a3497: tokens from DIRECTION-v4 and the plain-Swift `Tokens` namespace for SottoKit.
- 88c17aa: v4 screens (19 mockups, dark and light), the mockup system and the token lint.
- 136eabe: the logo "Breath" and the Cerulean accent with Air light ink.
  - Breath is a constructed, filled comma: two circles and one tangent, 7 nodes, cubic-only.
  - Six directions are on `design/logo/sheet.png`.
  - Host Grotesk SemiBold wordmark, the app icon, `Sotto.icon` and the menu bar template.
- 5d3a887: real brand icons (`design/brand-icons`, unaltered, `SOURCE.md`), prompts as list rows, the 4 pt grid
  and reference compare, hairlines kept out of layout, Settle dropped.
- 7796d9e: the icon audit and the type specimen.
  - Icons: 1.5 pt stroke; five unused icons dropped, leaving 33 (`design/icons/icon-sheet.png`).
  - Specimen: Host Grotesk vs Söhne vs Timeless Sans (`design/fonts/specimen.png`).
- SPEC.md, the README and BRAND.md are rewritten for v4. v3.2 is kept in `design/explorations/v3/`.

## Deviations from DIRECTION-v4

- **Sizes the brief gave in @2x pixels, halved to points:**
  - Set-up cards: the brief's 220 × 264 is now ≥ 160 × 192 with a 96 pt cover.
  - History rows are padded 16 / 20.
  - The sidebar row gap is 4.
- **Contrast fixes:**
  - Dark `textTertiary` is `#858585` and light `textTertiary` is `#687180`; both pass 4.5:1 on every surface.
  - Dark accent is `#2B72E5`, not Air's `#3B82F6`: the same hue and chroma, darkened 0.049 in OKLCH lightness so
    white text clears 4.5:1.
- **§7 logo:** the brief asked for a 1.8 pt stroked line with continuous corners. The user superseded it with
  filled, constructed outlines.
- **§7 app icon:** the brief asked for a `#0F0F0F` ground with a `#F5F5F5` mark. The icon is a white mark on
  Cerulean instead, so it stands apart in the Dock. A dark variant is one line in `make.py` if the user prefers it.
- **Wordmark:** Host Grotesk SemiBold, not SF Pro Display, because SF Pro's licence bars it from logos. SF Pro stays
  the only UI face.
- **Accent comparison:** skipped; the coordinator chose Cerulean directly.
- **Hairlines:** drawn inside overlays (SwiftUI `strokeBorder`), not as borders. Chromium rounds 0.5 px borders up
  and borders take layout space.
- **App icons:** the companies' own icons replace Simple Icons in the mockups. The Simple Icons marks are out of the
  Swift file (SVG only, for the prototype and the icon sheet).

## Asks

- User (via the coordinator): a look at the ghost on `design/logo/sheet.png`, next to the plain comma.
- User: the new Air photo series. The slots still use the current `design/images` set.
- Orchestrator: when the site unfreezes, run `node design/icon/make-icon.cjs --site` for the new favicons.
- Sotto Cloud Pro price is still undecided (the site says "announced at launch").

## Risks

- The mockups use Inter for SF Pro, so the Mac build looks slightly narrower.
- `compare-reference.png` needs the reference image (`SOTTO_REFERENCE`), which isn't in the repo.
- The site's Cloud copy rests on cloud's unconfirmed decisions (weekly allowance, Pro cap); update it if they change.
