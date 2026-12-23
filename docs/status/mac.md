# mac status

## Now

- The pill and the card are exactly Willow's motion (the user's 2026-12-17 call; design/app/MOTION.md §7, WILLOW-STUDY §1–§6):
  - **Place and shape:** bottom centre of the active screen, 16 pt above the Dock, growing about its fixed bottom centre. A 34.5 tall rounded rect (r 12) on a vertical glass gradient, no stroke or glow. Listening 363, processing 96, card 364 × at least 331 (r 22.4).
  - **Motion:** timing curves only, all in `OverlayMotion` (SottoKit, tested): expand 800 ms, release 300 ms, collapse → 110 ms gap → card bloom 800 ms, dismiss gone by 590 ms. `OverlayMorph`, the wake mark, the inserted check, the "Press Return" hint and every staged hold are gone.
  - **The card:** pager, transcript, prompt, copy / good / bad / retry, Ask follow up (fn ⌘ held, or hold the button) and Confirm ↵. The project chip, the agent pill, the context note and the hint are no longer on the card. ⇥ still retargets by key.
  - **Preview card:** the processing pill holds until the first `compile.partial` (engine PR #3), then the card blooms on the prompt so far with Confirm pending; the result replaces the text in place, or a question replaces the card's content. Stale and late previews are dropped in `DaemonClient` and in the session.
  - **Follow-up:** the refined compile's utterance is `"<original>\n\nFollow-up: <words>"` until the contract has a field for it (Asks). The earlier prompt goes to History, so the pager has it.
  - **Good and bad** are stored on the history entry (`HistoryEntry.rating`). Nothing is sent.
  - **Corner icon:** opt-in now (off by default; an old saved "on" doesn't count).
  - **Prompt formatting:** `PromptMarkup` draws the engine's Markdown and XML sections (headings, bold, code, fences, bullets, tags). Copy and insert keep the raw text.
  - **Onboarding:** shows alone after a reinstall until Done, resumes the step it was on after a relaunch, and the relaunch waits for the old process to exit.
  - **Mac checks:** BUILD.md 57–61.

- Onboarding v5 (design/app/ONBOARDING.md, MOTION.md, png/onboarding):
  - **Six steps, seven with Apple's speech engine**, each with its own primary and a "Skip for now": Welcome (an example typed in, word by word), Microphone (live meter), Speech, Accessibility, Model, Try it, Done. The window is a fixed 840 × 560 with bands on fixed y and a 248 pt stage. Background is `bgPanel`.
  - **Accessibility:** the drag helper panel sits beside System Settings' window. It's positioned from the window list, which needs no permission (AX can't be used: Sotto isn't trusted yet). The step has a Waiting loop on the list diagram, and Stale after 12 s or on coming back still untrusted, with Reset (tccutil) and Restart Sotto.
  - **Model:** the engine's local probe lists Ollama and LM Studio, `LocalModelPick` picks the largest coding model, `APIKeyPrefix` names the provider from the key, and Test and continue moves on after 600 ms with the answer time.
  - **Try it:** the real overlay's pill draws in the practice field (the panel stays hidden on this step). The card shows over the field, and Insert types the prompt in line by line. The talk-key popover is here.
  - **Motion:** `Motion.step/grant/press/page/tint` come from the new tokens. Steps use a direction-aware slide with blur-out and a 24 ms band stagger. The painting has a Bayer crossfade (`sottoBayerReveal`, new in Textures.metal) and a 24 s drift. Each permission has a granted moment: chip morph, check draw, tile give, a haptic and a VoiceOver announcement. Reduce Motion is respected throughout.
  - **Tests:** `OnboardingFlowTests` (steps, labels, key prefixes, model pick). Snapshots: 15 onboarding states × 2 appearances.
  - **Mac checks:** BUILD.md 55.
- Audit (design/app/AUDIT-2026-12-17.md), first pass:
  - **Account and the sidebar share one sign-in state** (`AppModel.cloudSignedIn`). Account shows this week's prompts when signed in.
  - **Already fixed by 5e6cd55 and 29c4eab:** the Agents header photo spill and Usage's lone spinner. The empty state is "No usage yet".
  - **Strings from §6:** Model and "Uses the first model that answers.", "On this Mac. Nothing is sent.", "Pick the input in Sound settings.", "To type into your apps.", the Agents subtitle, and the error copy.
  - **Status chips in Settings' permission rows.** Switches are tinted with the accent.
  - **Page heads:** Agents, Lexicon and Shortcuts get subtitles, with 32 pt to the first section.
  - **Overlay:** the pager is hidden when there's only one prompt.
  - **Home:** set-up meta can take two lines, so SPEC's copy is back. The done card is no longer dimmed. The plan card shows prompts and the reset as "Mon 21 Dec".
- Permission rows and truncation (4621a81): each row has its own Allow or Open Settings button and a fixed status column. Status is re-checked on `didBecomeActive`, and rows wrap instead of truncating.

- Multi-model agent apps:
  - **The picker read covers Grok Build, Devin Desktop, T3 Code and paradev.** It also runs on grok.com/build and t3.chat, which were already covered as web chats.
    - In the editors (Grok Build, Devin Desktop) it runs only while their agent's composer has focus. In the agent apps (T3 Code, paradev) it runs anywhere but their code views and terminals. `Situation` now keeps the focus that decides this.
    - Same limits as before. T3 Code, paradev and Windsurf Next are added to the apps that get `AXManualAccessibility`.
  - **The provider tile comes from the model.** These harnesses are multi-model, so the agent pill shows the detected model's provider (from the picker's label, or from `pack.model` read for the same harness) when the catalog gives the harness none. Anthropic, OpenAI and Google show their marks; other providers show their initial. This replaces my earlier Ask for catalog providers.
  - **The pill names the cursor harness "Grok Build"**, the catalog's name.
  - **Tests:** 5 new fixtures, including grok.com/build. An editor-focused Grok Build sends nothing. Each harness's provider is tested.
  - **Mac checks:** BUILD.md 54.
- Model-picker round:
  - **The chat's model goes on the target.** In a web chat (claude.ai, chatgpt.com, chat.deepseek.com, chat.qwen.ai, grok.com, kimi.com, chat.z.ai, t3.chat and the rest of the catalog's web chats) or a desktop chat app (Claude, ChatGPT/Codex, Perplexity and the other desktop entries), key-down reads the model picker through Accessibility and sends its label as `Target.model` ("Opus 5.5", "GPT-6.3 Thinking", "DeepSeek-V4"). The engine maps the label through catalog/models.json.
    - The search starts at the focused composer and widens one ancestor at a time, nearest first. Only buttons, pop-up buttons and menu buttons count, and only labels that read as a model name with a version. Text, links and text fields are never read.
    - It's bounded: 400 nodes, 6 levels under each ancestor, 60 children per node, and 30 ms off the main thread. A miss sends no model.
    - Not read under the menu bar's fixed target, or in editors and terminals (the context agent reads CLI models from their configs).
    - A model arriving while listening refines the target without gathering context again.
  - **The card's agent pill names both**, e.g. "claude.ai · Opus 5.5", using the catalog's names. Cycling to another agent drops the model.
  - **Tests:** 11 synthetic AX-tree fixtures (8 sites, 2 desktop apps, Gemini's version-less picker), label recognition, limits, and a check that each fixture's label maps to a specific catalog model under the engine's normalisation.
  - **Mac checks:** BUILD.md 53. Tree shapes differ per browser.
  - **CI:** App (macOS) is green from 010d20f. Fixes along the way: the meter's timeline closure, `Shading.linearGradient` taking a `Gradient`, and a missing SwiftUI import.
  - **The agent's own model:** `context.gather` sends the catalog harness as `harness`; when the pack's `model` was read for that harness from the agent's files (not the catalog default), the pill shows it, e.g. "Claude Code · Opus 5.5". A chat picker's label wins.
- Snapshot round (real macOS snapshots from 010d20f):
  - **Photo slots fill their frame.** `ImageSlot` cropped to fill inside a stack that grew to the image's size, so the clip and hairline sat on the oversized frame: the agent header spilled over its neighbours and covers showed a second outline. The slot now takes its offered size and the photo fills it from an overlay, so there's one hairline on the slot's own edge.
  - **Set-up card subtitles fit the narrowest card:** "Hold fn in an agent", "Yours, or Sotto Cloud", "Names your repos", "Where prompts go".
  - **Usage at the minimum width:** reset lines step down to shorter forms ("Near limit · Thu 14:00", then "Near limit") rather than truncate, "Sotto's compiles" reads "Sotto" when the split card is narrow, the two plan cards share a height, and gridlines read "3M" like the mockup.
  - **Textures don't show in snapshots:** the harness captures with `cacheDisplay`, which doesn't run SwiftUI's Metal layer effects, so photos show untextured there even though the metallib is bundled. The textures need a check on a Mac (BUILD.md's texture items).
  - **Timing test:** `cleansAParagraphInWellUnderAMillisecond` takes the best of ten batches, so parallel suites on a shared runner don't fail it (c93b201 measured 1.04 ms on average under load).
  - **Usage in snapshots:** the harness serves the mockup's numbers through `TokenUsageSource` (`SampleUsage`), and `window-usage-empty-*` shows a Mac no agent has run on, with "No usage yet" where the chart goes.
- Catalog round (8e659e4, pack v2 b986374):
  - **Detection reads `TargetCatalog`.**
    - Bundle ids, terminal process names (with argv markers for interpreter installs), web hosts and paths, then window-title site names. Dictation is the default when nothing matches. The hand-kept `AppCatalog` lists, `AgentProcess` and `AIWebTargets` are gone.
    - The catalog's corrections are in: `com.openai.chat` is ChatGPT Classic, `com.openai.codex` the ChatGPT/Codex app, Windsurf's id is Devin Desktop, and Cursor's id is the Grok Build app.
    - Each signal has its own table, so the Grok Build app (bundle id), the Grok Build TUI (`grok` process) and grok.com (title) never collide. The same goes for `claude`/"Claude" and `devin`/"Devin".
    - `CatalogSyncTests` now checks that every signal leads to an entry.
  - **Routing:** compiles send `Target { agent, harness? }`. `agent` stays one of the five contract ids. `harness` is the catalog id when it says more (`deepseek-web` under `other`, `chatgpt-classic` under `codex`), and absent when the agent's own id is the harness. The engine resolves it against the catalog since 9870c20 (tested against the real daemon).
  - **Browsers:** web targets route to prompt mode in Chrome and Safari through `BrowserPageProbe`. 31 sample URLs and 15 titles are tested, and Google Docs in the same browser still dictates. ChatGPT Atlas and Comet are in the Chromium family, Zen is Firefox, Orion is WebKit. Their address scripts are off until checked on a Mac, so the window title decides there.
  - **Agents page:**
    - Tabs are the harnesses in use: prompted for (from history, newest first), then installed (apps by bundle id, CLIs on disk), then the default. Each opens today's card.
    - "More agents" lists the rest of the catalog, searchable and grouped into Terminal, Editors & desktop and Web, in 56 pt rows.
    - Icons: the installed app's icon, else the bundled brand, else a neutral tile with the provider's initial. No drawn logos.
    - Paintings by provider: Anthropic, OpenAI, xAI (Grok Build) and Google, with "other" for the rest.
    - The pill and History name the harness ("Writing for DeepSeek chat").
    - The per-agent switches stay keyed by contract agent, so harnesses that compile as `other` share one set. The card says so ("General settings").
  - **Project chip (pack v2):**
    - `context.gather` sends `windowTitle` (editors), `page` (browser tabs) and `project` (the user's pick).
    - The ready card's header shows "Using <name>" or "Which project?", with the alternatives in its menu. Picking one gathers again with `project=<root>`, recompiles the prompt on screen, and is remembered per browser host and tab title, or editor window, for the session.
    - Pack notes show as one grey line under the header.
  - **Tests:** 294 pass, 9 of them against the real daemon. The real-daemon tests include a gather with a page and project, and a compile carrying a harness.
  - **Mac checks:** BUILD.md 29 and 50 to 52.
- Rust engine round (08fd0c3):
  - **Status line switch:** `usage.statusline.status`, `install` and `uninstall` are wired. "Read Claude's plan limits from its status line" is a switch in the Claude card's popover and in Settings › Privacy (under "Claude plan limits"). Turning it on is the consent. The copy under it names the settings file, says Sotto runs first and then the user's own status line, says only the two percentages and reset times are kept, and says turning it off puts theirs back. The switch moves at once and goes back with the reason if the engine fails. If the user's status line changed since, turning it off says Sotto left it alone.
  - **`usage.changed`:** the notification triggers a refresh, queued if a read is already out. The 60 s poll stays as the fallback.
  - **Engine report details:** an empty `resetsAt` (or null) reads "Reset since last read". A null cost shows no cost, not $0.00. `withoutLogs: ["cursor"]` greys Cursor.
  - **Tolerant decoding:** `AgentKind` is now an open `RawRepresentable` struct.
    - The five named agents are static members and `allCases`. Any other id decodes as itself (`isKnown` false) and goes back out unchanged.
    - A catalog harness id reads by its `TargetCatalog` name ("qwen-code" → "Qwen Code"); anything else reads as words ("grok-build" → "Grok build", a host such as chat.deepseek.com as is). Either way it gets the generic icon, Markdown format and the "other" image slot.
    - `SottoConfig.agents` keeps unknown agents rather than dropping them, so saving never loses them.
    - `Spender` accepts any agent id.
    - The usage report decodes lossily: an unknown service, window kind or malformed entry is dropped, and an unknown limits status reads as none, without failing the page.
    - Unknown notifications were already tolerated.
  - **Tests:** 5 new unit tests, plus `usageReportAndTheStatusLineSwitch` against the real daemon. It uses a throwaway HOME, checks the report shape, and checks that on/off restores a user's own status line byte for byte, other keys included. All 280 (with the catalog's sync tests) pass with and without `SOTTO_DAEMON_BIN`.
  - **Mac checks:** BUILD.md 49.
- Design v4.1's remaining list (98c6d7e) and the usage RPC (d1d1666):
  - **Textures assigned** (TEXTURES.md §3 and §5): `SlotTreatment` says what each slot does. Set-up cards and agent headers use 2 pt dither, plan uses dither, empty History uses 7 pt glyphs over the panel, empty Lexicon uses halftone, and onboarding uses 3 pt dither. Hovering dissolves to the painting with an ease-out and reverses from wherever it got to. A done card settles. Agent headers stack a glyph layer over the dither on hover. Onboarding dissolves in. `TextureTransition` holds the timing math, with tests.
  - **Palettes:** up to 24 colours with a spread of 20/255. Each image's palette, low and high come from `design/treatment/palettes.json` through `scripts/sync-palettes.py` (`TexturePalettes.generated.swift`), and a test fails if the two drift.
  - **Glyph atlas:** JetBrains Mono Medium is bundled with its OFL licence in `Resources/Fonts`.
  - **Mic test:** holding the talk key on onboarding's hotkey step now opens the mic into a discard sink. The pill meter and the painting (drift plus spread) follow the level. Nothing is kept.
  - **Untextured:** the pill, the overlay, and slots showing the user's own image stay plain.
  - **Alignment:**
    - Nav runs Home, Agents, Usage, Lexicon, Shortcuts on ⌘1 to ⌘5.
    - The empty History state is design's card ("No prompts yet", the glyph painting, the talk key), and the filter and search are hidden until there's history.
    - The lockup, agent stack, 192 pt set-up cards, 56 pt rows, 102 pt history rows and 48 pt scroll edge were already in from e582edb.
  - **Usage:**
    - `DaemonClient` conforms to `TokenUsageSource` through a single `usage.report` method (params `{ days }`, result `TokenUsage.Report`). Method not found keeps "This version of the engine doesn't read agent usage yet."
    - Plans carry RPC.md's `status`, `reason`, `message` and `observedAt`. A stale reading shows "Last read HH:mm", and an unavailable one shows the engine's message.
    - The Report gains `withoutLogs`: those agents (Cursor) read "No local logs", greyed with no bar, and stay out of the totals and project stacks.
    - Claude's card shows "Set up Claude limits" with a popover explaining the status-line hook. Its switch appears once there is an action to set it (see Asks).
    - 6 new tests.
  - **Not done:**
    - The k-means palette for the user's own images (those slots show raw).
    - `usage.changed` (the app still polls every 60 s).
    - Orphan control: SwiftUI `Text` ignores `lineBreakStrategy`.
  - **Mac checks:** BUILD.md 47 to 49.
- Usage tracker UI (design's 4a49f6b, SPEC §4.8), built against a model the engine can serve:
  - **Model:** `TokenUsage` (SottoKit) holds the `Report` (plans with session and weekly windows, daily tokens and cost, per-agent shares including Sotto's compiles, projects), the `TokenUsageSource` protocol the app reads it through, and every piece of page text: k/M tokens, costs, percents, reset countdowns ("Resets in 1 h 48 min", "Resets Mon 09:00", "Near limit · …" from 90%), totals, peak, gridlines and date ticks. 8 tests use the mockup's numbers as a fake engine, including the JSON wire shape.
  - **Page:** Usage sits between Agents and Lexicon. It has a 7/30/90 day segment, two plan cards ("Not connected" when a plan can't be read, with Connect only once there's an action for it), the daily chart with hover, the split card and project rows.
  - **Home and menu:** a limit pill at the headline's right shows the window closest to its limit and opens Usage. The status menu gains the connected plans' meters at the top and a Usage item.
  - **Refresh:** usage is read when the window opens, every 60 s while it stays open, and when the menu opens.
  - **Mac checks:** BUILD.md 49.
- Design v4.1 alignment fixes (a9f6ddb, SPEC §4.2–4.8):
  - **Sidebar lockup:** `Lockup` draws `Logo.lockupMarkSmall` (open eyes) when it's under 24 pt tall, as in the sidebar and onboarding.
  - **Headline agent stack:** 20 pt tiles (`agentStack`) overlapping 6, ringed 2 pt in `panel`, each with the raised hairline (`BrandIcon(edged:)`), 12 pt after "to prompt".
  - **Stats baselines:** every number is in the value style with its unit in label on the number's baseline. All four stats carry units ("214 prompts", "3 h 40 min"), and a window with no history shows "–". `HistoryStats.duration` now returns number–unit pairs.
  - **Set-up cards:** design's titles ("Talk to an agent", "Choose a model", "Connect GitHub", "Set a default"), each with a one-line meta line 4 pt under it. Neither line wraps.
  - **History rows:** a collapsed prompt row is a fixed 102 pt, with what you said, the prompt and the meta line one line each. The time sits on the first line's baseline; the app icon moved out of the time column into the meta line's agent chip.
  - **Rows:** every `SettingRow` is 56 tall with a one-line title and description (tail truncation only as a fallback). The descriptions that wrapped were rewritten shorter. The agent switches use design's copy, and Settings' pane is "Privacy". The speech engine row reads "Runs on this Mac. Nothing leaves it." for on-device engines.
  - **Scroll edge:** pages fade into the panel at the bottom with `.scrollEdgeEffectStyle(.soft, for: .bottom)`.
  - **Not done:**
    - Orphan control (`lineBreakStrategy = .pushOut`): SwiftUI `Text` doesn't take an NSParagraphStyle, so it needs checking on a Mac.
    - The Agents page grid: the mockup shows a two-by-two card grid, but the app keeps its tabbed single card. Only the switch rows changed.
  - **Mac checks:** BUILD.md 48.
- Texture shader foundation (design's TEXTURES.md to come):
  - **Shaders:** `apps/mac/Shaders/Textures.metal` holds three `[[ stitchable ]]` layer effects ported from `design/treatment/treat.py`: `sottoDither` (an ordered 8 × 8 Bayer dither on a coarse grid, mapped to a palette, with a threshold drift), `sottoHalftone` (rings plus three dot sizes) and `sottoGlyphs` (glyphs by brightness from a glyph atlas, tinted by the cell's colour). Each can dissolve into the painting in Bayer order.
  - **Parameters:** `TextureSpec` (SottoKit) is a pure struct holding the parameters, design's palette and the same arithmetic, with 11 tests. One test reads the Metal source so the function names and the Bayer matrix stay in step.
  - **Build:** `bundle.sh` compiles `Textures.metallib` with `xcrun metal` and `metallib`; when that fails the slots show plain paintings.
  - **Applying it:** `ImageSlot` runs its texture through `SlotTexture` (`.layerEffect` inside a `TimelineView`). Still textures draw once. Drift and dissolve run only while motion is allowed and a window is visible (`WindowManager` tracks occlusion). A finished dissolve drops the effect.
  - **Mac checks:** BUILD.md 47.
- Prompt mode in Chrome ("make the chrome thingy work"):
  - **Why it failed:** Chromium browsers build their web accessibility tree only when asked, so a fresh Chrome had no tab address and fell back to the window title.
  - **Accessibility tree:** `BrowserAccess` now sets `AXManualAccessibility` and `AXEnhancedUserInterface` on Chromium browsers the first time each comes to the front (Electron apps get `AXManualAccessibility` only). `AXEnhancedUserInterface` is reset at quit.
  - **Apple Events:** while the pill listens, Sotto asks the browser for the active tab (Chrome family, Arc, Safari) off the main thread within 800 ms. If the answer arrives in time, the press is re-routed with a new `DictationSession.refine` event.
  - **Fallbacks:** the window title is still the last resort. The address bar and password fields never ask the browser.
  - **Signing and copy:** the entitlement and NSAppleEventsUsageDescription are added, and Settings › Privacy explains the browser question.
  - **Tests:** the order, timeouts, scripts and families live in `BrowserPageProbe` (SottoKit) with tests, including a slow-browser deadline.
  - **Pasting in browsers:** the paste path (pasteboard plus ⌘V, clipboard restored) needed no change. On a Mac, check that Chrome doesn't report `AXWindow` as focused before its tree exists (BUILD.md 16).
  - **Mac checks:** BUILD.md 16 and 28.
- Brand icons and hairlines (design's 5d3a887):
  - **Brand icons:** `bundle.sh` copies `design/brand-icons` to `Contents/Resources/BrandIcons`. `BrandIcon` shows the installed app's icon first; otherwise it shows design's file as a squircle tile (`full` clipped; `mark` on a raised tile with 16% padding), then a neutral tile with the app glyph. The Simple Icons marks and the initial-letter fallback are gone. Codex uses `codex.png`.
  - **Sizes:** 28 pt in the Home headline and the agent card header, 20 in rows, 16 in chips and retarget tabs.
  - **Home headline:** it now lists one icon per agent: the agent's desktop app if installed, else its CLI with the bundled icon. Icons overlap 8 with a 2 pt panel ring.
  - `BrandIconCatalogTests` check that every file exists and that its fit matches SOURCE.md.
  - **Hairlines:** edges were already `strokeBorder`. Row dividers are now overlays (`View.divider`) instead of 0.5 pt views between rows, so padding measures exactly. The `Hairline` view is gone.
  - **Mac checks:** BUILD.md items 45–46.
  - Verified (Linux): `swift test` 231 pass; stub type-check 0 errors; root `bun run check` 357 pass, 0 fail.
- Breath logo and Cerulean accent (design's 136eabe) are in:
  - **Mark:** `SottoMark`, `Lockup` and the overlay's wake fill `Logo.mark`, `Logo.lockupMark` and `Logo.lockupWordmark` in the text colour. The menu bar uses `markSmall`: idle is design's bundled `SottoTemplate-16pt` PNG, and listening and compiling draw `markSmall` with the ink stepping. The wake is now the mark rising in on the appear spring; the line that used to draw itself is gone.
  - **Legacy names:** nothing in apps/mac references the Settle names any more (`line`, `lineWidth`, `point`, `lockupSize`, `wordmark`, `wordmarkTransform`, `smallBox`, `smallLineWidth`, `smallPointRadius`), so design can delete that block.
  - **`LogoTests`:** these compare `lockupMark` and `lockupWordmark` with `lockup-on-dark.svg`, `mark` with `mark-on-dark.svg`, and `markSmall` with the menu bar SVG. They check every path parses into closed M/L/H/V/C/Z contours and that each path's sampled extent fills its box.
  - **`bundle.sh`:** as before, it builds the iconset `.icns` and, where actool exists, compiles `Sotto.icon`. It now also copies `icon-1024.png` and `menubar/SottoTemplate*.png` into Resources.
  - **Tokens:**
    - Cerulean flows through `Tokens`, checked against the hex values. There was no provisional-accent code path to remove.
    - Theme now reads design's new danger, success and scrim tokens, and the overlay's card and row radii, shadow and `overlay*` type styles.
    - Home and History follow the new layout tokens: a set-up well of four cards 192 tall sharing its width, with a 96 pt cover and done, next or to-do states; History rows padded 16/20; sidebar rows 4 apart; the onboarding window at 800 × 528.
- Verified (Linux, 2026-12-16):
  - `swift test`: 229 tests pass.
  - SottoUI and SottoApp type-check with 0 errors against doc-verified stubs (`Path.addPath`, `Bundle.image(forResource:)` added).
  - Root `bun run check`: 357 pass, 0 fail, warnings only.
- v4 "Measured" (DIRECTION-v4, design's tokens in 45a3497, photos in e96d8e8) is in:
  - **Removed:** text glow, the accent bloom, the bundled fonts (Syne, Host Grotesk, Spline Sans Mono: `bundle.sh` no longer copies fonts, `registerFonts` is gone), procedural auras and aura headers, agent tints, the stat count-up, the flying insert point, the brand-icon flip, the meter's glow and the sheet's shadow.
  - **Kept:** the overlay's black and rim, the springs, the glitch-free morph and the spring meter.
  - **Theme:** `Theme.swift` reads `Tokens` (SottoKit/Theme/Tokens.generated.swift) for surfaces, text, accent, radii (`Theme.Radius` = `Tokens.Radius`, with `nested(in:inset:)`), spacing, every §4 measure, the type scale (SF Pro, tabular figures), strokes and springs.
    - Nothing in `apps/mac` uses the legacy `SottoTokens` any more, so design can delete `SottoUI/Theme/Tokens.generated.swift`.
    - The overlay's colours come from `Tokens.Overlay`.
  - **Window:** built to §4's measures.
    - Sidebar 208, a panel inset 8 with r.lg and a hairline, panel padding 36/32, sections 40 apart.
    - The stat card in four columns, and the set-up well on base with 220 × 264 cards.
    - History as one list card per day, with a 64 pt time column and dividers from the body.
    - Home's agent icons at 28 pt, overlapping 8, with a 2 pt ring.
    - Settings is a 720 × 560 panel sheet.
  - **Image slots** (`ImageSlot`, `ImageCatalog`):
    - Set-up covers, the onboarding left half (one photo per step, in order), agent card headers, the plan strip, and the History and Lexicon empty states.
    - Each slot aspect-fills, is clipped and has an inner hairline. With no file, it shows flat control with the mark at 10%.
    - `bundle.sh` copies `design/images/*.jpg` (not the contact sheet). The user folder `~/Library/Application Support/Sotto/Images/` wins by name.
  - **Primary buttons:** an accent capsule, 32 tall, with white text. Secondary buttons are control; tertiary buttons are text only.
  - **Token lint:** `TokenLintTests` fails on any `Color(…)`, named colour, hex, numeric corner radius, `.system(size:)`, `.custom(` or system text style in `Sources/SottoUI` outside `Theme/`.
  - **Mac checks:** BUILD.md items 19, 37–39 and 42–44.
- Verified (Linux, 2026-12-16):
  - `swift test`: 229 tests pass.
  - SottoUI and SottoApp type-check with 0 errors against doc-verified stubs (`UnevenRoundedRectangle: InsettableShape`, `Font.monospacedDigit()` and `NSScreen.backingScaleFactor` were added).
  - Root `tsc -b` and `bun test` are clean (369 pass).
  - `biome check` then failed on design's `design/images/README.md`; design reformatted it in a10fe88.
- v3.1 done (DIRECTION-v3 §6, §8, §9 on design's v3.1 tokens, 21f42ea): smoother overlay motion and the new window. Waiting on a Mac build: CI can't run (GitHub billing), so `SottoUI` and `SottoApp` have only been type-checked against stubs. `apps/mac/BUILD.md` lists what to check first.
- Settle logo and per-app routing UI done: design's mark in the sidebar, onboarding and menu bar, the Icon Composer icon in `bundle.sh`, "Where Sotto prompts" in Settings › General, route items in each history row's ⋯ menu, and "Typed in <app>" on dictation rows. `apps/mac/BUILD.md` items 31–34 list what to check on a Mac.
- v3.2 (DIRECTION-v3 §10–15) in progress, structure in place ahead of design's assets:
  - The morph rebuilt so content shows only inside the container and the container never shrinks under it; the meter is spring bars on envelope bands.
  - True black with display glow, the accent bloom, auras (bundled set pending, user folder works), agent tints, formatted History with sticky days and filters.
  - Design's icon set (copied byte for byte, drift-tested) replaces SF Symbols in the sidebar, set-up, settings, history and overlay buttons; `BrandIcon` is installed app, then the agent's app, then its Simple Icons mark, then the tint (OpenAI has no mark). The eight auras are bundled; the user's own take precedence. BUILD.md items 35–40 list the Mac checks.
  - Superseded by v4 (above): glow, bloom, Syne, auras and tints are removed.
- Glitch list (brand.md, SPEC §3.2–3.6) cross-checked against `OverlayMorph` and the card; each item is confirmed in code or fixed:
  1. Square corners past the shape: confirmed. The clip, fill, shadow, hairline and rim all draw one `RoundedRectangle` built from `morph.size` and `morph.radius`, and the size and radius change in the same transaction.
  2. Pill glyphs lingering in the card: confirmed. Pill content leaves on the 160 ms exit; card content never shows before the exit ends and draws above it (`zIndex(generation)`).
  3. Said box or Show all arriving before their text: fixed. The box, its words and Show all reveal as one group. On a pager turn only the words swap inside the one box, and Show all leaves and returns with them.
  4. Long empty container: fixed. Cards now ride the container: they are scaled from the anchor by `min(1, w / W)`, so they are always inside its width (a test checks the height on every frame too). They arrive at design's w/W ≥ 0.8 (about 165 ms, close to SPEC's 168 ms header), not at 95% width (about 250 ms). `MorphTiming.plan(riding:)`.
  5. Show all riding over the lines it uncovers: fixed. Show all leaves in 80 ms, before lines pass under it. While the box grows, lines it has not reached fade in under a soft edge instead of drawing past it.
  6. Double prompt and label outside its chip on agent switch: fixed.
     - The cause of the double prompt: the old and new prompt stacked in the scroll view's implicit VStack. They now share a `ZStack`, and the new one arrives only after the old has gone (`AnyTransition.swap`).
     - Chip labels: the agent name and the Insert label (`SwapLabel`) work the same way. A wider label grows its chip first; a narrower one waits for the old label to leave before the chip shrinks.
  7. Pager ghosting the old transcript: fixed. The transcript used to be swapped as a whole box inside the card's VStack, so the old and new boxes stacked. Now there is one box, and only its words swap.
  8. The fold cutting content: confirmed for collapse, where the container waits out the exit before it shrinks. For a card that gets shorter (⇥, pager), the outgoing prompt holds the measured height until it has left, so the card shrinks only afterwards.
  9. Hint over moving body text: fixed. The hint has its own 18 pt row. It now also goes on a click that moves the body (pager, agent pill, Show all), and the 900 ms timer can no longer bring it back after the first key (`dismissHint`).
  10. Overflow lines under the footer before the fade: fixed. The fade is worked out from the content's height and the scroll offset, so it is on from the first frame, not after the first scroll-geometry callback.
  11. A seam in the fill: confirmed. There is one fill shape, and the 1 pt hairline is a `strokeBorder` drawn over its antialiased edge. No slices meet anywhere.
  12. A needless label swap: confirmed and tightened. Swaps are keyed by the text itself (`.id(text)`), so the same agent or label never swaps.
  - Also: a brand-mark flip is now sequential (old edge-on, then new), so two marks never overlap.
- The spring meter (critically damped bars on envelope bands) is done, in 9856490.
- Verified (Linux, 2026-12-16): `swift test` 227 tests pass; `SottoUI`/`SottoApp` type-check with 0 errors against doc-verified stubs; root `bun run check` 0 fail. On-Mac checks: `apps/mac/BUILD.md` item 41.

## Done

- **Package** `apps/mac/Package.swift` (SwiftPM tools 6.0, Swift 6 mode, macOS 26):
  - `SottoKit`: pure Swift, builds and tests on Linux.
  - `SottoUI` and `SottoApp`: macOS only, declared under `#if os(macOS)`.
  - Product `Sotto`.
- **SottoKit**
  - `RPC/`:
    - Swift mirrors of every contract type, including `Intent.symptom` and `TermUse.use`, decoded leniently.
    - Typed method descriptors, NDJSON framing and the `DaemonClient` actor. It correlates requests, routes progress per request, sends `compile.cancel` on cancellation, applies timeouts, restarts on crash with backoff, and re-sends Keychain secrets after every restart.
    - `RPCFailure` maps -32001..-32005 and `error.data {kind, hint}` to product errors.
  - `Session/DictationSession`: the whole flow as a pure state machine that returns effects. It covers retarget, edit, questions, stale results, talking over a compile, Esc from every phase (kept in history as not inserted) and failures that keep the words.
  - `Session/PillLabel`: the pill's stage copy, shown only once a stage has run 120 ms.
  - `Hotkey/`: gestures (hold, tap, double-tap hands-free, interrupt, Esc), talk keys and card keys.
  - `Detection/`:
    - App catalog and agent process recognition.
    - Editor focus classification.
    - Terminal resolver: the focused tab is the tty with the latest input, with the window title as tie-break.
    - Target override.
  - `History/`: JSONL store with upsert and compaction, search, day grouping and meta lines.
  - `Settings/`, `Text/` (dictation cleaner, answer matcher, highlights, fidelity line, latency formats, cubic-bezier easing), `Audio/` (level smoothing, mark scale, silence, WAV).
  - `Cloud/CloudTrial`: device id and the `POST v1/license/trial` request and parse.
  - `Snapshot/DesignExamples`: reads `design/examples/examples.json` (new schema).
- **SottoUI**: see "v3 overlay" below. (v1's cards, sidebar window, Models page and five-step onboarding are gone.)
- **SottoApp**:
  - CGEventTap talk key.
  - AVAudioEngine capture with level metering.
  - Speech: SpeechAnalyzer/SpeechTranscriber with live partials, or provider speech-to-text through `transcribe.run`.
  - AX focus and terminal cwd through sysctl and `proc_pidinfo`.
  - Insertion: pasteboard + ⌘V with clipboard restore.
  - Keychain → `config.setSecrets`.
  - Bundled daemon launch, permissions onboarding, launch at login (SMAppService), menu bar item.
  - `--snapshot <dir>` renders every view to PNG: windows and onboarding in light and dark, overlay states in dark (the overlay is always black).
- **Packaging**:
  - `scripts/bundle.sh` takes `ARCH`, `DAEMON` and `VERSION`, and ad hoc signs inside-out with the hardened runtime. The daemon gets allow-jit and allow-unsigned-executable-memory.
  - `scripts/build-app.sh` builds and runs with one command; `--sign` and `--notarize` are optional.
  - `apps/mac/BUILD.md`.
- **CI** `.github/workflows/mac.yml`:
  - Linux job: SottoKit.
  - macos-26 job: Bun daemon build, swift build and test, bundle, snapshots, artifacts.
  - Failures are reported as `::error`.
- **Verified** (Linux, Swift 6.4.3, 2026-12-15, before the follow-up slice):
  - `swift build && swift test`: **127 tests in 28 suites, all pass**.
  - With `SOTTO_DAEMON_BIN` set to a real Linux build of the daemon (`bun apps/cli/scripts/build.ts --target bun-linux-x64`), the RealDaemonTests pass: hello, providers, context gathered from this repo, the no-model error with dictation still landing, and an unknown retarget.
  - `SOTTO_LIVE=1`: one live compile + retarget through OpenRouter passed. The budget script ran before it ($2.20 of $18).
  - Not verified: anything that needs macOS. No CI run exists.
- **Follow-up slice** (2026-12-15, on 34456e1):
  - Retarget from history sends `restore`.
  - The lexicon stage row reads the daemon's `detail` ("4 terms found" becomes "4 terms to consider").
  - Provider failures name the provider ("OpenRouter couldn't compile that").
  - The fidelity line reads "2 terms added · your words checked" when no phrases were kept.
  - Verified:
    - 134 tests in 29 suites pass, with and without the real daemon.
    - `retargetFromHistoryUsesRestore` takes a design example, stores it as a history entry and retargets it to Codex on a fresh daemon. No model call.
    - The live test now also checks the lexicon `detail` (one call; spend $2.20).

- **v2 UI** (2026-12-15, `6b92482..1c51411`): the graphite instrument, hairpin meter and sheet. Superseded by v3 below; its overlay code is deleted. What carried over: the state machine, ⇥ zero-call retarget, ⌥ insert-as-said, the "Review before inserting" setting, `provider.warm` on key-down, paste-first, and the one-column window with `History · Lexicon · Settings`.

- **v3 overlay** (2026-12-15, `f04d9e1..c322091`, reconciled with SPEC v3 after 3b01d39; spec section numbers below are `design/app/SPEC.md`'s):
  - **Panel** (§1): created once, 560 × 660, fixed and transparent; the shape's bottom-left sits 48 pt in. The pill passes the mouse through (`ignoresMouseEvents`); cards hit-test their shape and take key.
  - **Anchor** (§1.1, `OverlayPlacement`, tested): 12 pt left of the focused element, bottom-aligned (with the caret line when the element is taller than 200 pt); else the caret; else 16 pt inside the frontmost window's bottom-left; else the screen at (midX − 220, minY + 24); 8 pt inside the visible frame. Near the right edge the card's x moves left by the overflow; with no room above, it hangs from the pill's top-left, decided per presentation.
  - **Pill** (§3.2, tuned numbers): 40 pt wide, 112 holding, 140 locked; the app's real icon at 20 pt, 11 pt from the top; 8 dots of 2.5 pt on a 5 pt pitch, width `2.5 + 6·level·env`, opacity `0.45 + 0.55·min(1, 1.6·level·env)`. Each dot hears the level `0.035·|i − 3.5|` s late (a 0.25 s `LevelTrail`), rides a `0.86 + 0.14·sin` phase and chases its width on its own spring (0.2 / 0.5). Compiling: the `^1.6` brightness wave, 90 ms apart, rim at 2× and 0.6. Rim: glow (6 pt, blurred 8) behind the shadowed fill, then the hairline at `1 − rim`, then the 1.5 pt stroke at 88%; rim opacity `0.35 + 0.65·min(1, 1.15·peak)` on `settle`. Lock `lock.fill` 14 × 16.
  - **Motion** (§2, §3.3): arm opens from a 40 pt circle; icon blurs in at 60 ms, dots 90, lock 140. Card content at 80 / 110 / 140 / 170 ms; the hint 900 ms after the morph starts; underlines from 620 ms, 240 ms each, 80 ms apart, `Easing.out`. ⇥ and the pager cross-fade with blur 6 and no scale, no sweep. Inserted: icon at 140 ms, check (16 pt bold) at 200 ms from scale 0.5, out at 800 ms, panel out at 1.05 s. Errors stay 8 s. All springs settle inside 500 ms (tested). Reduce Motion: cross-fades, `settle` for shape changes, rim still at 0.6, meter follows level with no ripple or spring.
  - **Card** (§3.5): 440 wide, padding 20, header 32 (pager `‹ 3 / 3 ›`, 28 pt close), transcript box (3 lines, "Show all" over a 44 pt fade when it truncates), the prompt exactly as returned (no bold labels), hint, footer 36 (agent pill with "Gemini" for Gemini CLI, copy / recompile / insert-as-said with a 350 ms flash, Insert with ⌘ "Insert and send"). C copies and R recompiles.
  - **Question** (§3.7): title 17/22 at 340, why line 13/18, rows 44 tall 6 apart, "Say it or press 1–3"; a chosen row fills for 120 ms and holds 320 ms before the answer goes.
  - **Error** (§3.8): 380 wide, `mic.slash` or `exclamationmark.triangle`, SPEC's copy table, and for audio problems a playback row: the recording plays from memory (16 kHz mono, at most a minute, dropped when the overlay closes, never written or sent) beside its waveform.
  - **Window** (§4): black / `#1C1C1E` rows in dark, white / `#F2F2F7` rows with white insets and black primaries in light; 760 × 620 default. History rows are mini cards (radius 18, padding 12): a 13/18 two-line said box, two lines of prompt with underlined terms, then agent, repo and time.
  - **VoiceOver** (§3.9): "Listening, Ghostty", "Writing the prompt", the card's title or first line, "Prompt 3 of 3", and "added term" after each added term.
  - **Measured on Linux**: product Swift (excluding `Tokens.generated.swift`) SottoKit 3,726, SottoUI 2,728, SottoApp 2,300 lines; tests 2,195. The reconciliation added 412 net lines: playback (tape and player, about 90), the meter's trail and springs (about 100), and the SPEC's card, question and error layouts.
  - Verified: `swift test` **170 tests in 37 suites pass**. `SottoUI` and `SottoApp` type-check with 0 errors against stubs extended only from Apple's documentation pages. Root `bun run check` passes.

- **v3.1** (2026-12-16, DIRECTION-v3 §6, §8, §9; tokens 21f42ea):
  - **Tokens**: the window reads `SottoTokens.Window.*` through `Theme.C` (`Palette` is gone; failure red and the mark's edge still come from `SottoTokens.Colors`). Motion uses `SottoTokens.Spring.morph | appear | settle`.
  - **Overlay smoothness** (§6): the pill ↔ card container's width, height and corner radius move on the morph spring (0.42 / 0.12). Each state's content is laid out at its final size, measured, and revealed through the container anchored at the pill's corner, so nothing re-wraps and a reversal retargets mid-flight. Card content groups fade in over the morph's last 60%, 24 ms apart, at most five (`Motion.reveal`); the prompt and what you said fade without blur. The prompt's scroll height, Show all, ⇥ and the pager change height on the same spring. Leaving content blurs out on the 160 ms exit; nothing is gated behind `if appeared` any more.
  - **Dictation** (§9): on the dictate route the pill keeps its listening look while the words are cleaned (no compile wave, no rim speed-up), then pastes and shows the check. No card.
  - **Window** (§8): 220 pt sidebar (lockup, Home, Agents, Lexicon, Shortcuts with a sliding selection; plan card; account row with the settings gear) beside the content panel (radius 16, 1 px edge). Pages cross-fade.
    - Home: "Hold fn to prompt" with the detected agents' real icons (apps by bundle id; CLIs on disk under Terminal's icon) and "Anywhere else, it types what you say."; the stats card (prompts written, terms added, words said, time saved at 40 wpm typing vs 150 wpm speaking); set-up cards 01–04 from real state until the required ones are done; History with "Search N prompts", ⋯ (Export… as JSON, Clear history… with a confirmation), day groups, rows that open in place on the morph spring (full prompt, agent tabs that retarget, Copy, Insert again). A run of silent recordings is one row.
    - Agents: the default agent, and per agent its format and target model (only the models `packages/core/src/profiles.ts` tells apart). The chosen model goes out as `Target.model`.
    - Lexicon on the new rows; Shortcuts with a talk-key recorder, hands-free and the card's keys.
    - Settings is a sheet over the window (scrim, scale-in, Esc): General (launch at login, review before inserting, explain terms, theme Light / Dark / System), Dictation, Models, Context & privacy (with permissions), Account (Sotto Cloud sign in / out).
  - Verified: `swift test` **175 tests in 37 suites pass**; `SottoUI` and `SottoApp` type-check with 0 errors against stubs extended only from Apple's documentation pages; root `bun run check` passes. Net +1,240 product lines (the window is 1,862 lines for five pages and the sheet, up 977 from the v2 window it replaces), +50 test lines.
- **Daemon wiring for the window** (2026-12-16, on 7e7fa98):
  - `SottoKit/RPC` mirrors `SottoConfig.agents` (`AgentPrefs`; patches merge per agent, `.reset` sends null), `lexicon.list`, `lexicon.setUserTerms` and `account.usage`, with encoding tests and a real-daemon test (prefs set and reset, paging and field counts, user terms trimmed and deduped, usage's -32001 with no model).
  - Agents: per agent (tabs), its format, its target model (`agents.<agent>.model`, which replaces the app-side model setting) and the three switches, all through `config.set`.
  - Lexicon reads `lexicon.list`: field chips with counts, search (200 ms settle), 50 a page with "Show more". "Your terms" on top: add, edit, remove (term and optional definition) through `lexicon.setUserTerms`; "Suggested from <repo>" chips for the repo you last prompted in add a term in one click. The app no longer bundles the lexicon files.
  - Plan card: `account.usage`. Sotto Cloud shows prompts and transcriptions used of the limit with a bar and the reset day ("this week" counts on Pro); otherwise "Your own key" or "Local model" with the model Auto picks; "No model yet" when none is set up.
  - Verified: `swift test` 180 tests pass; with `SOTTO_DAEMON_BIN` set to a Linux build of 7e7fa98's daemon, the 7 RealDaemonTests pass; stub type-check 0 errors; root `bun run check` passes.

## Decisions

- **Bundling: SwiftPM + shell scripts, no Xcode project.** It is reviewable text and builds the same in CI and locally. Fonts are copied into `Contents/Resources` rather than SwiftPM resources, because `Bundle.module` breaks signing.
- **The overlay panel takes key only while a card, question or error shows.** Card keys come through a local NSEvent monitor. The talk key and Esc come through the event tap. Focus goes back to the target app before ⌘V.
- **Plain dictation goes through the daemon in verbatim mode, with a local fallback.** With no model, the daemon errors, so the app cleans the words locally and inserts them. Dictation always lands.
- **Esc keeps the entry in history**, marked not inserted.
- **History always sends `restore` when retargeting**, not only after -32004. The daemon uses what it still holds first, so this costs nothing, and it saves a failed round trip after a restart. Each prompt entry keeps `restore: {request, result}` byte-for-byte as compile.run took and returned it. `CompiledPrompt` keeps the received JSON and encodes it back while its fields are unchanged. Request ids carry a per-launch prefix, so a held id never belongs to another prompt. The context pack in `request` is stored in local history like everything else; nothing leaves the Mac.
- **Target override** lives in settings (`targetOverride`). It changes compile routes only.
- **Focused terminal tab = most recent tty input.** It needs no Automation permission and works in every terminal.
- **Cloud sign-in** is the trial flow. The device id is stored in the Keychain.
- **v3 deviations from SPEC, each with a reason:**
  - The prompt is one SwiftUI `Text` with a `TextRenderer` drawing the underlines, not TextKit 2 lines in a `VStack`. It wraps and underlines per visual line already; blank lines are a normal line, not an 8 pt gap, and `- ` bullets don't hang. Switch to SPEC's TextKit layout if those read badly on a Mac.
  - The pager holds the current prompt and the last 9 prompts. Inserting an earlier one doesn't record it again; recompile and ⇥ work only on the current prompt.
  - The error card keeps "Insert what I said ⌥↵" under the fix when the words are kept: SPEC's timeout body offers it, and the key alone isn't discoverable.
  - Timeouts say "The model didn't answer": the app knows no provider for a transport timeout.
  - Window shortcuts (`Copy ⌘C`, `Insert again ↵`) are left off the History buttons: ⌘C and Return there would fight the search field.
- **v3.1 deviations from DIRECTION-v3, each with a reason:**
  - The silent row reads "Nothing heard · Check the microphone" and opens Sound settings: no audio is kept after the overlay closes, so there is nothing to try again.
  - General has no Sounds row: Sotto plays no sounds. Dictation shows the language read-only (Apple's recogniser follows the Mac) and has no filler-words switch: the daemon's verbatim cleanup takes no option (see Asks).
  - Shortcuts records the talk key only; the card's keys are listed, not rebindable (see Asks).
  - Theme defaults to System, as macOS apps do; the overlay is black in every theme.

## Asks

- contracts/engine: a `refine` field on `CompileRequest` (the previous prompt and the spoken change) for Ask follow up. Today the app sends one utterance, `"<original>\n\nFollow-up: <words>"`, which the engine compiles from scratch.
- engine: a feedback RPC if good and bad should reach the profile learner. Today they stay in local history.

- profiles/engine: per-harness preferences. `config.agents` only takes the five contract ids, so every harness that compiles as `other` shares one set of switches. Keying `config.agents` by catalog id, with the five staying valid, would let each keep its own. (`Target.harness` matches 9870c20's field; the app doesn't send `workType` yet.)
- stt: Settings rows are one line now (SPEC §4.8). Some `TranscriptionEngineStatus.detail` strings are longer than the Parakeet row has room for ("Runs on this Mac. 640 MB download. Until then Sotto uses Apple's speech.", and the failure lines), so they truncate. Shorter versions would fit, for example "640 MB download. Apple's speech until then." and "The download stopped. Try again to resume."
- design: the legacy `SottoUI/Theme/Tokens.generated.swift` (`SottoTokens`) and the Settle block in `Logo.generated.swift` are unused by apps/mac and can be deleted.
- design (onboarding copy, kept honest rather than as written):
  - Accessibility's lede says "Sotto looks only at the app you talk to", not "Sotto never reads your screen". Sotto does read the focused app's window title and model picker through Accessibility.
  - Try it says "It isn't sent to any agent", not "Nothing is sent". The words do go to the compile model.
  - Done's skipped Typing says "Copy prompts from the card", not "Prompts go to the clipboard". Without Accessibility, Insert shows the copy card; there is no automatic paste mode yet.
  - Sotto Cloud's button reads "Start free", not "Sign in with Apple". The Cloud trial is a device key; there is no Apple sign-in.
  - The "50 prompts a week" line is left out until Cloud states it.
- stt (optional): the meter's bands come from the 30 Hz level. If `AudioCapture`'s tap wrote a low/high band pair into `LevelMeter`, `EnvelopeBands` could use real frequency bands.
- Daemon: a `removeFillers` option for verbatim compiles, so Settings → Dictation can offer the switch.
- Card keys: rebindable Insert / Insert and send / Insert what I said / Switch agent need a key-map in `CardKeys`; say if wanted.
- Daemon: `config` errors for "no model available" carry `error.data.provider: "sotto-cloud"` (the last provider tried). The app ignores the provider for `config` and says "No model reachable". Dropping `provider` there would make the field mean "this provider failed" everywhere.
- Cloud: the Cloud domain (`api.sotto.dev`, overridable with `SOTTO_CLOUD_URL`) is not final.
- profiles: generate catalog/models.json's UI-label patterns into Swift (a `ModelCatalog` beside `TargetCatalog`), so `ModelLabel` can match the catalog's own patterns rather than its family words. Until then the mac only finds the label; the engine maps it.

## Risks

- **The pill's look rests on runtime behaviour stubs can't show**: AX frames vary by app, and the rim's per-frame blur and the blur transitions cost GPU time. BUILD.md items 10, 11 and 13 give the checks and fallbacks.

- **No macOS compile yet.** Expect a handful of compile fixes on the first Mac build. `BUILD.md` lists the APIs to check first.
- No CI run ids (billing). The macos-26 runner label is also unproven.
- tmux and WezTerm mux: their shells aren't descendants of the terminal app, so cwd and agent detection fall back to dictation.
- fn key: the default "Press 🌐 key" system setting may intercept it. Onboarding offers Right Option.
- Ad hoc builds lose the Accessibility grant on every rebuild. Developer ID signing fixes this.

## Independent review (orchestrator-commissioned, 6cab83e..dcce50d)

A second engineer type-checked SottoUI and SottoApp against hand-built stubs of the Apple modules (declarations
copied from Apple's docs JSON) with Swift 6.3 and 6.4 in Swift 6 mode: 0 errors after fixes. Fixed: a Sendable
error in the event-tap callback, session work blocking the tap, clipped first words in Apple speech, SIGPIPE on
daemon death, paste refused in AX-poor terminals, overlay swallowing keys while fading, launchd PATH hiding gh/git,
iTerm2 shell detection, globe key code 179, Developer ID re-signing. Expected first-build errors: about 0–3, ranked
in BUILD.md under "Unverified until first Mac build". SottoKit: 140 tests pass on Linux.
