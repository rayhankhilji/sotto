# Brand icons

Each company's own app icon or mark, downloaded unaltered from its official site on 2026-12-16. They are used only
to identify the app a prompt goes to. They are never redrawn, recoloured, cropped or edited.

In the app, the installed app's icon from NSWorkspace wins. These files are the fallback, for when the app isn't
installed or is a CLI.

How they're shown: as a macOS squircle tile (28 pt in the Home headline and agent cards, 20 pt in rows, 16 pt in
chips and retarget tabs). A file that is a full app icon (**full**) is clipped to the squircle. A mark that ships
without a tile (**mark**) sits centred on a neutral `bg.raised` tile with 16% padding, so every app reads as the
same shape. See `design/app/v4/mockups.cjs` (`ICONS`).

| file          | app                  | fit  | source                                                                                           |
| ------------- | -------------------- | ---- | ------------------------------------------------------------------------------------------------ |
| `claude.png`  | Claude Code (Claude) | full | https://claude.ai/apple-touch-icon.png                                                           |
| `codex.png`   | Codex (OpenAI)       | mark | https://chatgpt.com/cdn/assets/startup-v2/optimized/assets/favicon-180x180.9e0103ce69.png        |
| `cursor.png`  | Cursor               | full | https://cursor.com/marketing-static/apple-touch-icon-light.png                                   |
| `gemini.png`  | Gemini CLI (Google)  | mark | https://www.gstatic.com/lamda/images/gemini_sparkle_4g_512_lt_f94943af3be039176192d.png          |
| `github.png`  | GitHub               | full | https://github.githubassets.com/apple-touch-icon-180x180.png                                     |
| `ghostty.svg` | Ghostty              | mark | https://ghostty.org/_next/static/media/ghostty-logo.6bcc6c33.svg                                 |
| `iterm2.jpg`  | iTerm2               | full | https://iterm2.com/favicon.ico (a 64 px JPEG served under that name; the bytes are unchanged)    |
| `linear.png`  | Linear               | full | https://linear.app/static/apple-touch-icon.png?v=2                                               |
| `vscode.png`  | Visual Studio Code   | mark | https://code.visualstudio.com/assets/apple-touch-icon.png                                        |
| `warp.png`    | Warp                 | full | https://www.warp.dev/apple-touch-icon-180x180.png                                                |
| `zed.png`     | Zed                  | mark | https://zed.dev/_next/static/media/logo_icon.0-tj1lufhpk1c.webp (served as PNG; bytes unchanged) |

Codex uses OpenAI's own icon (the ChatGPT apple-touch icon), because the Codex page publishes no separate one.
iTerm2's site has no standalone icon larger than its 64 px favicon. That's enough for 28 pt at 2x (56 px), but
the installed icon is what users will see.

Trademarks belong to their owners.
