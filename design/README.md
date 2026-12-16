# design/

Sotto's design source: tokens, type, icons, auras, the logo and app icon, and the prototypes and mockups. Read
`BRAND.md` for what the brand is and `app/SPEC.md` for the window and overlay. This file says where things come
from and how to rebuild them.

| What         | Source                                       | Build                                           | Output                                                                                  |
| ------------ | -------------------------------------------- | ----------------------------------------------- | --------------------------------------------------------------------------------------- |
| Tokens (v4)  | `tokens.json` (W3C design tokens)            | `bun design/build.ts` (checked by the tests)    | `apps/mac/Sources/SottoKit/Theme/Tokens.generated.swift`, `app/v4/tokens.css`           |
| Tokens (v3)  | `explorations/v3/tokens-v3.json` (legacy)    | the same                                        | `web/tokens.css` (frozen site), `apps/mac/Sources/SottoUI/Theme/Tokens.generated.swift` |
| UI icons     | `icons/ui-icons.ts`                          | `bun design/icons/make-icons.ts` (`--check`)    | `icons/ui/*.svg`, `icons/ui/sprite.svg`, `icons/swift/SottoIcons.generated.swift`       |
| Brand marks  | Simple Icons, pinned in `icons/package.json` | `bun install --cwd design/icons`, then the same | `icons/brand/*.svg`, `icons/brand/sprite.svg`, `icons/brand/brands.json`, the Swift     |
| Icon sheet   | the sprites                                  | `node design/icons/sheet.cjs`                   | `icons/icon-sheet.png`                                                                  |
| Auras        | `auras/make_auras.py` (procedural)           | `python3 -I design/auras/make_auras.py`         | `auras/*.jpg`; `node design/auras/contact.cjs` draws `auras/aura-contact-sheet.png`     |
| Display face | Syne (OFL), subset                           | see Fonts below                                 | `fonts/syne/`                                                                           |

The `.cjs` renderers need Playwright on `NODE_PATH` (`NODE_PATH=$(npm root -g)`).

## Icons

Two sets, never mixed up (DIRECTION-v3 §12).

- **Sotto's UI icons**: 38 line icons on a 20 pt grid, 1.6 pt stroke, round caps and joins, corners of 1.5 pt,
  drawn on the Settle mark's curve (the dictation icon is the mark). They replace SF Symbols in the sidebar,
  set-up cards, settings, history actions and the overlay's buttons. Add one in `icons/ui-icons.ts` with where
  it's used, run the build, and look at the sheet at 20 pt before you commit it.
- **Brand marks**: from [Simple Icons](https://simpleicons.org) 16.41.0, CC0-1.0, only to identify an agent or an
  app, in the brand's own colour or in the text colour. In the Mac app the real installed app icon
  (NSWorkspace) always wins; a mark is the fallback. We never draw a company's logo ourselves. Simple Icons has
  no OpenAI (Codex, ChatGPT), Visual Studio Code, Slack, macOS Terminal or Messages mark, because their owners
  asked for them to be left out; those show the installed app icon or the agent's tint. `brand/brands.json`
  records each mark's source and the package version; to update, bump the pin, `bun install --cwd design/icons`
  and rebuild (the build fails if a slug disappears or a missing brand appears).

`SottoIcons.generated.swift` is plain SwiftUI with no assets: `SottoIcon` and `SottoBrand` enums hold absolute
path data that `SottoPathData` draws into any rect. `SottoIconImage(icon:size:)` scales the stroke with the size.

## Auras

Eight original landscapes behind feature cards (DIRECTION-v3 §11): dusk desert, sea at night, alpine meadow,
neon city haze, forest fog, salt flats, aurora and autumn. `make_auras.py` draws each from gradients, soft light
blobs and horizon curves at 320 × 200, reduces it to 64 × 40 and saves a JPEG under 3 KB (each is about 1 KB).
No photos and no stock. Only colour and the big shapes survive, because the app blurs them hard (28 pt),
saturates them 1.35× and lays a black gradient over them (tokens `aura.*`) so white text keeps 4.5:1.

### Your own auras

Drop any JPEG, PNG or HEIC into `~/Library/Application Support/Sotto/Auras/` (create the folder if it isn't
there). Sotto reads the folder at launch, and once it holds any image, your images replace the bundled eight. A
file named after what it sits behind is used there: `claude-code.jpg`, `codex.jpg`, `cursor.jpg`,
`gemini-cli.jpg`, `setup.jpg`, `plan.jpg`, `onboarding.jpg` or `prompt.jpg`. Every other card picks one of your
images and keeps it from launch to launch. Small images are fine and load faster: the app blurs them anyway, so
64 × 40 is enough. To go back to the bundled set, empty the folder. Your images stay on your Mac.

## Fonts

All SIL Open Font License 1.1, each with its `OFL.txt`.

- **Syne** (Bonjour Monde, version 2.200, weights 400–800): the display face for the wordmark in the app, headlines
  and stat numbers. Subset with `pyftsubset` to Latin-1 plus typographic punctuation, arrows and the minus sign,
  keeping `kern liga lnum tnum onum pnum case ccmp locl`. Stat numbers use `lnum tnum`, because Syne's default
  figures are old-style. Why Syne is in `BRAND.md`.
- **Host Grotesk**: the site and the logo lockup.
- **Spline Sans Mono**: code on the site. The Mac app uses SF Pro for UI and SF Mono for code.
