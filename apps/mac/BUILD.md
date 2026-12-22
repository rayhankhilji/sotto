# Building Sotto for macOS

The app has never been compiled on a Mac: CI could not run (GitHub billing), so only `SottoKit` has
been built and tested, on Linux. `SottoUI` and `SottoApp` have been type-checked with Swift 6.3 on
Linux against stand-in Apple modules written from Apple's documentation, so mistakes against the
documented APIs are gone, but the real SDK can still differ. Expect a few compile errors on the first
build. "Unverified until first Mac build" at the end ranks where to look.

## What you need

- A Mac on macOS 26 or later (Apple silicon or Intel).
- Xcode 26, or its command line tools (`xcode-select --install`). `swift --version` should say 6.2 or later.
- Rust (`curl https://sh.rustup.rs -sSf | sh`, stable 1.88 or later), which builds the bundled `sotto` engine
  (`apps/engine`). Its TLS library (rustls with ring) compiles a little C and assembly, so the engine needs
  Xcode or its command line tools for the macOS SDK headers, the same install as above. For an Intel build on
  Apple silicon, also run `rustup target add x86_64-apple-darwin`.

## Build and run, one command

From the repository root:

```sh
./apps/mac/scripts/build-app.sh --run
```

This builds the engine with cargo
(`cargo build --release --manifest-path apps/engine/Cargo.toml --target aarch64-apple-darwin`, or
`x86_64-apple-darwin` on an Intel Mac), builds the Swift app in release, assembles
`apps/mac/build/Sotto.app` (`scripts/bundle.sh`), signs it ad hoc
with the hardened runtime, and opens it. Without `--run` it only builds.

To run the unit tests too:

```sh
cd apps/mac && swift test
SOTTO_DAEMON_BIN=$PWD/build/sotto swift test   # also drives the real engine (no keys, no network)
```

To render every view to PNG for review (no permissions, microphone or daemon needed):

```sh
apps/mac/build/Sotto.app/Contents/MacOS/Sotto --snapshot /tmp/sotto-snapshots
```

Run it from the repository root, or pass `--examples design/examples/examples.json`.

## First launch

Sotto lives in the menu bar (no Dock icon). Onboarding asks for:

1. **Microphone and speech recognition**: two system prompts.
2. **Accessibility**: System Settings → Privacy & Security → Accessibility, turn on Sotto. Sotto needs it
   to see the focused app and paste into it. Ad hoc signed builds get a new signature every build, so
   macOS may forget this grant after a rebuild. Remove Sotto from the list and add it again.
3. **Talk key**: hold fn by default. If holding fn opens the emoji picker or dictation, set System
   Settings → Keyboard → "Press 🌐 key to" → "Do Nothing", or pick Right Option in onboarding.
4. **Model**: a local Ollama or LM Studio is found automatically. Cloud keys go in the Keychain from
   Settings → Model → Add key, and are passed to the engine with `config.setSecrets`, never written to disk.

On-device speech (SpeechAnalyzer) downloads its language model the first time. That needs a network
connection once.

## Signing and notarizing for other Macs

You need a Developer ID Application certificate in your login keychain, and a notarytool profile:

```sh
xcrun notarytool store-credentials sotto-notary --apple-id you@example.com --team-id TEAMID
```

Then:

```sh
./apps/mac/scripts/build-app.sh --sign "Developer ID Application: Your Name (TEAMID)" --notarize sotto-notary
```

The script re-signs the daemon and then the app with a secure timestamp and the same entitlements
`bundle.sh` uses:

- the app gets `Bundle/Sotto.entitlements` (audio input, Apple Events);
- the daemon gets none: it is a native Rust binary with no JIT, so the hardened runtime needs no exceptions.

It then submits a zip to the notary service, waits, staples the ticket, and checks the result with
`spctl --assess`. Ship `apps/mac/build/Sotto.app`, zipped with `ditto -c -k --keepParent`.

`release.yml` calls `scripts/bundle.sh` with `ARCH=arm64|x86_64`, `DAEMON=<path>`, `VERSION=<x.y.z>`.

## Unverified until first Mac build

How it was checked: `SottoUI` and `SottoApp` type-check with 0 errors under Swift 6.4 in Swift 6
language mode on Linux, against stub `AppKit`, `SwiftUI`, `AVFoundation`, `Speech`, `CoreGraphics`,
`ApplicationServices`, `Security`, `ServiceManagement` and `Darwin` modules. Each stub declaration was
copied from Apple's documentation (signature, availability, `Sendable`, actor isolation); the v3
additions (`AnyTransition.modifier(active:identity:)`, `AngularGradient(colors:center:angle:)`,
`Image(nsImage:)`, `contentTransition(_:)`, `NSRunningApplication.icon`,
`NSWorkspace.urlForApplication(withBundleIdentifier:)`, `AXUIElementCopyParameterizedAttributeValue`,
`NSWindow.ignoresMouseEvents`, `AVAudioPlayer(data:)`, `ContentTransition.numericText`, `View.hidden()`)
and the v3.1 window's (`Animation.spring(duration:bounce:blendDuration:)`, `LazyVGrid`, `GridItem`,
`Menu(content:label:)`, `Button(_:role:action:)`, `ProgressView(value:total:)`, `Namespace`,
`matchedGeometryEffect(id:in:properties:anchor:isSource:)`, `menuIndicator(_:)`,
`confirmationDialog(_:isPresented:titleVisibility:actions:message:)`, `accessibilityAction(named:_:)`,
`TextField(_:text:)`, `TextFieldStyle.plain`, `ignoresSafeArea(_:edges:)`, `KeyboardShortcut.cancelAction`,
`NSEvent.removeMonitor(_:)`, `NSApplication.appearance`, `NSSavePanel`, `UTType.json`, `onSubmit(of:_:)`), the
logo's and routing's (`Path.addQuadCurve(to:control:)`, `Path.addCurve(to:control1:control2:)`, `Path.closeSubpath()`,
`StrokeStyle(lineWidth:lineCap:lineJoin:miterLimit:dash:dashPhase:)`, `NSBezierPath.curve(to:controlPoint1:controlPoint2:)`,
`NSBezierPath.close()`, `NSBezierPath.lineJoinStyle`, `NSStatusItem.variableLength`, `NSOpenPanel` with `canChooseFiles`,
`canChooseDirectories`, `allowsMultipleSelection` and `urls`, `NSSavePanel.directoryURL`, `prompt`, `message`,
`UTType.application`), and v3.2's (`Path.trimmedPath(from:to:)`, `Path.boundingRect`,
`Shape.stroke(_:style:antialiased:)`, `GraphicsContext.drawLayer(content:)`, `addFilter(_:options:)`, `Filter.blur(radius:options:)`,
`Shading.linearGradient(_:startPoint:endPoint:options:)` with `AnyGradient(_:)`, `Gradient(colors:)`, `Ellipse`,
`RadialGradient(colors:center:startRadius:endRadius:)`, `saturation(_:)`, `blendMode(_:)`, `rotation3DEffect(_:axis:anchor:anchorZ:perspective:)`,
`Section(content:header:)`, `PinnedScrollableViews.sectionHeaders`, `NSImage(contentsOf:)`, `Shape.stroke(style:)`)
were checked against their documentation pages, as were v2's (`TextRenderer`, `Text.Layout`,
`onScrollGeometryChange`, `SFSpeechRecognizer` authorization, `NSView.hitTest`). Foundation and Dispatch were the real Linux ones.

The items below are what that method can't settle. Each depends on the SDK's annotations or on
runtime behaviour. They are ranked by how likely they are to fail, compile errors first.

### Could fail to compile

1. **AppKit and Foundation closures under strict concurrency** (`AppController.swift`: the
   `NSEvent` local monitor, the workspace notification observer, the permission poll
   `Timer(timeInterval:repeats:block:)`). Each closure is formed on the main actor and calls
   main-actor methods. If the SDK marks a handler `@Sendable` and not main-actor, Swift 6 reports
   "call to main actor-isolated instance method in a synchronous nonisolated context".
   *Fix:* wrap the body in `MainActor.assumeIsolated { … }`. All of these run on the main thread:
   local monitors always do, the observer uses `queue: .main`, and the timer is on the main run loop.
   [addLocalMonitorForEvents](https://developer.apple.com/documentation/appkit/nsevent/addlocalmonitorforevents(matching:handler:)),
   [addObserver(forName:object:queue:using:)](https://developer.apple.com/documentation/foundation/notificationcenter/addobserver(forname:object:queue:using:)),
   [Timer(timeInterval:repeats:block:)](https://developer.apple.com/documentation/foundation/timer/init(timeinterval:repeats:block:)).
2. **Darwin process APIs** (`ProcessTable.swift`): these field paths were stubbed by hand, not checked
   against the real SDK:
   - `kinfo_proc` fields (`kp_proc.p_comm`, `kp_eproc.e_tdev`, `e_tpgid`);
   - `proc_pidinfo` and `PROC_PIDVNODEPATHINFO` being visible through `import Darwin`;
   - `devname` returning an implicitly unwrapped pointer;
   - the `var st = stat(); stat(path, &st)` overload.

   *Fix:* if `proc_pidinfo` isn't found, it lives in `<libproc.h>`; add a one-line C shim target that
   includes it. Field paths: see `sys/sysctl.h` and `sys/proc_info.h` in the SDK.
3. **`BlurFade` as a transition modifier** (`Theme/Palette.swift`). `ViewModifier` is main-actor;
   `AnyTransition.modifier(active:identity:)` takes it generically. If the compiler wants the value
   `Sendable`, it already is by its fields; mark the struct `Sendable` explicitly.
   [modifier(active:identity:)](https://developer.apple.com/documentation/swiftui/anytransition/modifier(active:identity:)).
4. **`PromptRenderer: TextRenderer`** (`Overlay/Card.swift`). It stores plain values and is
   `Animatable` through `animatableData`; if the SDK wants it `Sendable`, it already is by its fields.
   [TextRenderer](https://developer.apple.com/documentation/swiftui/textrenderer).
5. **`kSec*` constants** (`Keychain.swift`) as globals under strict concurrency. They're imported C
   constants and normally fine. If one is flagged, copy it into a local `let` first.
   [kSecClass](https://developer.apple.com/documentation/security/ksecclass).
6. **Warnings to expect, not errors:**
   - `installTap(onBus:…)` is deprecated in macOS 27;
   - Swift 6.4 warns that a `weak` capture "differs" in three `Task` closures in `AppController.swift`.

   [installTap](https://developer.apple.com/documentation/avfaudio/avaudionode/installtap(onbus:buffersize:format:block:)).

### Could misbehave at run time

7. **The Rust engine on macOS.** `apps/engine` has been built and tested on Linux only. On the first Mac
   build, check that `cargo build --release` succeeds for `aarch64-apple-darwin` (ring's C needs the SDK
   headers from Xcode; without them the error names `assert.h` or `stdint.h`), and that the signed app's
   `Contents/Helpers/sotto daemon` answers. It is signed with the hardened runtime and no entitlements, which a
   native binary without JIT needs. Then `SOTTO_DAEMON_BIN=$PWD/build/sotto swift test` drives it from the
   app's own tests. If the engine can't reach a provider, check the system's trust settings: it trusts the
   Mozilla roots built into it (webpki-roots) plus `SSL_CERT_FILE` and `NODE_EXTRA_CA_CERTS`, not the
   macOS keychain, so a corporate proxy's root has to be given in one of those.
8. **Clicks through the overlay panel.** The panel is fixed at 560 × 660 and transparent. The pill
   sets `ignoresMouseEvents`; a card should take clicks only on its shape. `ShapeHostingView.hitTest` returns nil outside the shape
   rect SwiftUI reports, and the window server already passes clicks through fully transparent pixels.
   If clicks beside a card still land on the panel, check the reported shape rect.
   [hitTest(_:)](https://developer.apple.com/documentation/appkit/nsview/hittest(_:)).
9. **Focus before ⌘V.** After a sheet, `relinquishKey()` orders the non-activating panel out and back
   in, then the inserter waits 50 ms (120 ms if it had to activate the app) and posts ⌘V to
   `cghidEventTap`. If the paste lands nowhere, raise the 50 ms or call
   `NSRunningApplication.activate` unconditionally. The panel must never become key while listening:
   check that typing in the frontmost app is undisturbed during a hold.
   [orderOut(_:)](https://developer.apple.com/documentation/appkit/nswindow/orderout(_:)),
   [post(tap:)](https://developer.apple.com/documentation/coregraphics/cgevent/post(tap:)),
   [nonactivatingPanel](https://developer.apple.com/documentation/appkit/nswindow/stylemask-swift.struct/nonactivatingpanel).
10. **The added-term underline** (`PromptRenderer`). It assumes `Run[TermMark.self]` finds the
    custom attribute on a term's runs and draws 1.5 pt at baseline + 3. If the underline is missing,
    check `customAttribute` survives the `Text` interpolation.
    [Text.Layout](https://developer.apple.com/documentation/swiftui/text/layout).
11. **Where the pill lands** (`ContextProbe`, `OverlayPlacement`). The pill sits left of the focused
    element's frame, using the caret (`AXBoundsForRange` on `AXSelectedTextRange`) only for the line in
    editors taller than 200 pt. Frames are flipped from AX's top-left origin against the primary screen.
    Many apps (Electron, terminals) answer with a zero rect or not at all; the pill then sits 16 pt
    inside the window's bottom-left, then near the screen's bottom. A card that wouldn't fit above
    the pill hangs down from its top instead. Check it in Notes, Safari, VS Code, Terminal and Ghostty, and on a second display above or
    left of the primary one, where a flipped y is easiest to get wrong.
    [AXUIElementCopyParameterizedAttributeValue](https://developer.apple.com/documentation/applicationservices/1461203-axuielementcopyparameterizedattri).
12. **`TextEditor` in a non-activating panel** (E to edit). The panel becomes key for cards
    (`canBecomeKey` follows `acceptsKey`), so the editor should take typing. If it doesn't, the key
    monitor may be swallowing keys: it returns false for plain keys only while `editing` is set.
    [TextEditor](https://developer.apple.com/documentation/swiftui/texteditor).
13. **The pill's cost.** The dot column and the rim each run a `TimelineView(.animation)` only while
    listening or compiling and share one `PillMeter` (per-dot springs), advanced once per timestamp
    from inside the timeline's body; the rim also blurs an 8 pt copy of its gradient every frame. If
    SwiftUI warns about state changing during a view update, the meter is a plain class, not
    observed, so it is safe to move the `advanceMeter` call into the `Canvas` closure. Check in
    Instruments that the pill stays under a few percent of one core while you talk and falls to idle
    once it closes, and that the 30 Hz level task stops with the mic. If the glow is costly, draw it
    once into a `drawingGroup()` and rotate that.
    The blur-in transitions blur whole subtrees for 300–500 ms; if the card stutters as it opens,
    drop the blur from the prompt block first.
14. **Speech authorization.** Onboarding now asks for `SFSpeechRecognizer` authorization next to the
    microphone. The callback is `@Sendable` so it can't trip Swift 6's main-actor check when Speech
    calls it on its own queue. Also check that `.volatileResults` partials replace each other and
    finals accumulate.
    [requestAuthorization(_:)](https://developer.apple.com/documentation/speech/sfspeechrecognizer/requestauthorization(_:)),
    [volatileResults](https://developer.apple.com/documentation/speech/speechtranscriber/reportingoption/volatileresults).
15. **fn / globe as the talk key.** The tap matches key code 63 (`kVK_Function`) and also 179, which
    some globe-key keyboards may report, with `maskSecondaryFn` for down/up. If holding fn does nothing,
    log `keyCode` in `AppController.tapEvent` and add it to `Hotkey.matches`. If fn opens the emoji
    picker, set "Press 🌐 key to" → "Do Nothing" (onboarding says so).
    [maskSecondaryFn](https://developer.apple.com/documentation/coregraphics/cgeventflags/masksecondaryfn).
16. **Pasting where Accessibility shows nothing.** An app with no focused AX element gets the paste
    (terminals like Alacritty and kitty expose little). In an app with nothing focused, ⌘V may then do
    nothing; the prompt is still in History. Rule: `TextTarget.accepts` in `SottoKit`.
    Browsers: dictation pastes with the pasteboard and ⌘V, then restores the user's clipboard after 400 ms.
    - Check a plain `<input>`, a `<textarea>` and contenteditable editors: Google Docs, Notion and the claude.ai
      composer, in Chrome and Safari.
    - Check Chrome doesn't report the focused element as `AXWindow` before its tree is built; that role would
      refuse the paste.
    - Check the restored clipboard still holds a copied image.
17. **iTerm2 tab detection.** Sessions are looked up under `iTermServer-*` processes as well as iTerm2
    itself. If iTerm2 still shows no repo, run `ps -o pid,ppid,tty,comm -ax | grep -i iterm` and adjust
    `TerminalResolver.hostRoots`. Shells inside tmux aren't found (tmux's server is launchd's child).
18. **The v3.1 window's chrome and motion** (`MainWindowView.swift`, `Windows.swift`). The sidebar runs
    under the traffic lights (`fullSizeContentView`, a transparent title bar, `ignoresSafeArea()`), and
    the window moves by its background. Check that the lockup clears the traffic lights (50 pt from the
    top), that dragging a history row or a slider doesn't move the window, that the sidebar highlight
    slides between pages (`matchedGeometryEffect`) and that the settings sheet scales in over the scrim
    and closes with Esc or a click outside. History and Lexicon rows open through `SpringHeight`, a
    measured frame on the morph spring: check that rows below slide instead of jumping inside the
    `LazyVStack`, and that the first frame of a row doesn't animate from zero. The Shortcuts recorder
    swallows `flagsChanged` through a local monitor while `AppModel.recordingKey` stops the event tap
    from starting a session; if fn doesn't register there, check item 15. The detected-agent icons come
    from `AgentDetector`: apps by bundle id, CLIs from the usual install directories (a GUI app's `PATH`
    is minimal), all CLIs under one Terminal icon.
    [matchedGeometryEffect](https://developer.apple.com/documentation/swiftui/view/matchedgeometryeffect(id:in:properties:anchor:issource:)).
19. **SF Pro only** (DIRECTION-v4 §5). No fonts are bundled or registered. Check headline and value (20 and
    24 pt) render in SF Pro Display and everything smaller in SF Pro Text, with tabular figures in times and stats.
20. **Snapshots** (`--snapshot`) render through `cacheDisplay(in:to:)`. Overlay states render at the
    panel's 560 × 660 in dark mode; animations show their final frame. The pill shows Terminal's icon.
    The window renders each page and each settings section at 980 × 700, light and dark.
21. **Playing back the recording** (audio error cards). `Tape` resamples each microphone buffer to
    16 kHz mono in memory alongside the recogniser (at most a minute) and `AVAudioPlayer(data:)` plays
    it as WAV. Check the play button works after "Sotto didn't hear anything", that it stops at the end,
    and that the extra resample doesn't show in CPU while listening. The audio is dropped when the
    overlay closes.
    [cacheDisplay(in:to:)](https://developer.apple.com/documentation/appkit/nsview/cachedisplay(in:to:)).

### Packaging and CI

22. **Release binary path.** `bundle.sh` takes the binary from `swift build -c release --arch <arch> --show-bin-path`,
    since the folder differs between Swift versions (a local Xcode build did not use `.build/<arch>-apple-macosx`).
23. **`macos-26` runner label** in `.github/workflows/mac.yml`. If GitHub reports no such runner, use
    the newest `macos-*` label in [actions/runner-images](https://github.com/actions/runner-images) with
    Xcode 26 selected.

### Speech engine and dictation router

How it was checked: `SottoApp` type-checks with 0 errors against the stubs above plus a stub `FluidAudio` module
holding only the API `SpeechParakeet.swift` calls, each signature copied from `Vendor/FluidAudio`. The vendored
tree was checked separately (see `Vendor/FluidAudio/VENDORED.md`). Routing, engine choice, streaming
agreement and the cleaner are SottoKit and run in `swift test` on Linux.

24. **The vendored FluidAudio target compiles on macOS 26.** It has never been built with the real SDK here.
    `mac.yml` builds it alone first (`swift build -c release --arch arm64 --target FluidAudio`) so a failure
    names it. The likeliest breaks are in methods called on Core ML types (`MLModel`, `MLMultiArray`), which the
    Linux check can't see. If one fails, compare the file against upstream at the commit in VENDORED.md.
25. **Model download.** Settings › Dictation › Download fetches about 484 MB (int8 encoder) from Hugging Face into
    `~/Library/Application Support/Sotto/Models`. Check the bar moves without jumping back, Cancel stops it,
    a second Download resumes from the `.partial` files, Delete removes the folder, and the size shown matches
    Finder. The first load compiles the encoder for the Neural Engine. Upstream measured about 3.4 s cold on an
    iPhone 16 Pro Max, then 162 ms warm. Time it on a Mac.
26. **Memory while loaded.** Not measured. The estimate is roughly 0.3–0.6 GB RSS with the model loaded (446 MB int8
    encoder mapped, plus decoder, joint and Core ML's working set). Check it in Activity Monitor before and
    after the first utterance and 10 minutes later, when it should drop as the model unloads.
27. **Accuracy and latency.** Upstream reports WER 2.27% (LibriSpeech test-clean) and 4.12% (test-other) and about
    150× real time on an M5 Pro. Check on your own speech: how long from letting go until a 10 s utterance is
    pasted, and how much the live words flicker while you speak.
    Live words come from re-decoding the whole recording every 0.6 s or more, slowing as the recording
    grows. Watch the Neural Engine in `powermetrics` during a long hands-free dictation.
28. **The focused tab's address** (`ContextProbe`, `BrowserAccess`, `AppleEventsURLAsker`; order and timeouts in
    `BrowserPageProbe`, tested). In order, Sotto tries:
    1. Accessibility: walk from `AXFocusedUIElement` up to the `AXWebArea` and read `AXURL`.
       - When a Chromium browser first comes to the front, Sotto sets `AXManualAccessibility` and
         `AXEnhancedUserInterface` on it, once per pid. Electron apps get `AXManualAccessibility` only.
       - Sotto turns `AXEnhancedUserInterface` back off when it quits.
    2. Apple Events: `URL of active tab of front window` for the Chrome family and Arc, `URL of front document`
       for Safari.
       - This runs off the main thread while the pill already listens. An answer within 800 ms re-routes the
         press (`DictationSession.refine`).
       - macOS asks once per browser, on the first press there. Until the user allows it, the window title
         decides.
    3. The window title ("Claude - Google Chrome").

    Check:
    - claude.ai, chatgpt.com and gemini.google.com each compile in Chrome, Safari, Arc and Brave: on the first
      press after a fresh launch (by Apple Events or the title) and after it (by Accessibility).
    - A Google Doc in the same browser still dictates.
    - Typing in the address bar dictates. It never asks the browser.
    - The consent prompt reads as Info.plist's NSAppleEventsUsageDescription. It appears only after the
      `com.apple.security.automation.apple-events` entitlement is signed in (ad hoc signing included).
    - Window move and resize animations in Chrome while `AXEnhancedUserInterface` is on, and after Sotto quits.
    - Dia (no scripting dictionary) relies on Accessibility alone.
29. **Bundle ids.** Every bundle id comes from `catalog/targets.json` (generated as `TargetCatalog`), taken from
    published sources rather than read off installed apps: `com.openai.chat` is ChatGPT Classic, `com.openai.codex`
    the ChatGPT/Codex app, `com.exafunction.windsurf` Devin Desktop, `com.todesktop.230313mzl4w4u92` the Grok Build
    app. Confirm each one you have with `osascript -e 'id of app "ChatGPT"'`, and that the new browsers (ChatGPT
    Atlas, Comet, Zen, Orion) route by window title; their address scripts are off until checked.
30. **Apple fallback.** With the model not downloaded, or after a failed load, the next utterance uses Apple's
    SpeechAnalyzer. Delete the model mid-session and dictate again to check.

### Logo, app icon and per-app routing

How it was checked: the mark and wordmark geometry is generated from design's SVGs by `scripts/make-logo.py`
(`SottoKit/Logo/Logo.generated.swift`), and `LogoTests` parse it and check it still matches
`design/logo/lockup-on-dark.svg`. The drawing code type-checks against the stubs above. Nothing was rendered.

31. **The Breath mark and lockup** (`Theme.swift`: `LogoShape`, `SottoMark`, `Lockup`). Both are filled from
    `Logo.mark` / `Logo.lockupMark` and `Logo.lockupWordmark` in the text colour. Compare the sidebar lockup
    (x-height 10 pt, `Tokens.Layout.lockupXHeight`) and onboarding's with `design/logo/lockup-on-dark.svg` and
    `lockup-on-light.svg` at the same size. The wordmark is filled with the nonzero rule, so the counters of both
    o's must be open. The mark's tail must hang below the baseline.
32. **The menu bar mark** (`StatusItem.swift`). Idle loads design's `SottoTemplate-16pt.png` and its @2x from
    `Contents/Resources`, which `bundle.sh` copies; if they're missing it falls back to `markSmall` drawn at
    16 pt, cropped to `Logo.markSmallBox`. While listening the drawn mark's ink steps from 40% to full with the
    voice, and while compiling it breathes. Check the drawn and bundled images line up when they swap, and that
    both tint in light, dark and a coloured menu bar.
33. **The app icon.** `bundle.sh` always builds `AppIcon.icns` from `design/icon/Sotto.iconset`. When `xcrun actool`
    exists it also compiles `design/icon/Sotto.icon` into `Assets.car` and adds `CFBundleIconName`, so macOS 26
    draws its Liquid Glass variants. The actool flags were taken from Xcode's build log format, not run here: if
    actool rejects them, run `xcrun actool --help` and check that Finder and the Dock show the glass icon.
34. **Where Sotto prompts** (Settings › General, `RoutingViews.swift`). App names and icons come from
    `NSWorkspace.urlForApplication(withBundleIdentifier:)`; an app that's gone shows the name history recorded and
    a dashed icon. Add app… opens an `NSOpenPanel` on /Applications over the window. Check that a new row starts at
    Prompt, that Automatic removes it, and that a history row's ⋯ menu ticks the matching "Always … in" item.

### v3.2: motion, meter, true black, History

How it was checked: the morph's timing (`SpringCurve`, `MorphTiming`), the meter (`BarMeter`, `EnvelopeBands`,
`PillMeter`), history's meta line and filters, the image catalog and the token lint (`TokenLintTests`) run in `swift test` on Linux. The views
type-check against the stubs above. Nothing was rendered; record the overlay at 60 fps and step through it.

35. **The morph** (superseded by 57: `OverlayMorph` is gone). Pill → card: the pill's icon blurs out, the container grows,
    and the card's groups appear only once it is at least 420 pt wide (about 220 ms in). Card → pill: the card's
    text fades for 160 ms before the container moves. Check frame by frame that no text is ever cut by the
    shrinking mask, nothing draws over the pill's icon, the shadow and the rim stay on the shape, and Show all
    and the pager still spring at once. `SpringCurve` assumes SwiftUI maps `Spring(duration:bounce:)` to
    ω₀ = 2π / duration and ζ = 1 − bounce; if reveals land early or late, compare with `Spring.value(target:time:)`.
36. **The meter** (`MeterBars`). Eight bars on critically damped springs at display rate: check there's no jitter
    or stepping at 120 Hz, that silence breathes rather than freezing, that onsets kick the middle bars first,
    and that the timeline stops (no CPU in Instruments) once the pill compiles to a card or hides.
37. **Wake and check** (superseded by 57: no wake mark, no check). The pill wakes with the Breath mark (white 90%, 20 pt) rising in on the appear spring;
    it hands over to the bars at 420 ms. After an insert the check draws itself. There is no flying point (v4 §9).
38. **v4 surfaces and the hairline** (`Theme.swift`, from `Tokens.generated.swift`). Compare Home, History and
    Settings with design's v4 mockups in both appearances: base `#0F0F0F`, panel `#141414`, raised `#1E1E1E`, no
    glow, bloom or shadow anywhere in the window. `Theme.hairline` is `Tokens.Stroke.hairline` (0.5 pt) but never
    under one device pixel: check it is one crisp pixel on Retina and on a 1x external display. Check the
    content panel's 8 pt inset and r.lg corner sit concentric with the window corner.
39. **History.** Day headers (meta, tertiary) pin while their day scrolls (`LazyVStack` pinned section headers
    inside the page's `ScrollView`); check they don't overlap the filter chips. Each day is one list card; rows
    have a 64 pt time column and dividers that start at the body. Rows stagger in once each as they appear; check
    fast scrolling doesn't leave rows transparent, and that a prompt row expands in place without the card's
    corners clipping its last line.
40. **Design's icons** (`SottoIcons.generated.swift`, copied by `scripts/sync-icons.sh`; `IconSyncTests` fails if it
    drifts). UI icons are stroked paths at 1.6 pt per 20 pt, brand marks filled. Check they sit on the text baseline
    where SF Symbols did (sidebar, card buttons, pager, pill lock) and read at 15 pt on true black.
41. **Glitch list** (`docs/status/mac.md`, design's twelve). Step through pill → card → pill at 60 fps (Quartz
    Debug's frame meter, or a screen recording at 0.25x). The card rides the container's width, scaled from the
    anchor (`MorphTiming.ridingScale`), and blurs in at about 80% of it. Nothing may show outside the shape:
    corners, glyphs, the shadow. On ⇥ and the pager only one prompt and one transcript show at a time. A
    shorter agent name waits for the old name before the pill shrinks; Show all fades before lines pass under
    it; the bottom fade is there on the first frame of a long prompt; the hint never returns after a key or a
    click. Check `scaleEffect` on the card costs no frames during the morph, and that scaled text doesn't
    shimmer as it reaches 1.
42. **Image slots** (`ImageSlot.swift`, `ImageCatalog`). `bundle.sh` copies design's 17 photos from
    `design/images` to `Contents/Resources/Images`; files in `~/Library/Application Support/Sotto/Images/` win by
    name (case-insensitive, .jpg/.jpeg/.png/.heic). Check each slot aspect-fills without letterboxing: set-up
    covers (96 pt), the onboarding half, agent headers (72 pt), the plan strip (56 pt), empty states (360 pt wide,
    16:9). Each has an inner hairline. Rename the folder to check the fallback: flat control with the mark at 10%.
    Images decode once (`SlotImages` cache); check scrolling History with the empty state costs no frames.
43. **Home's measures** (v4 §4). Sidebar 208 with 32 pt rows; panel padding 36/32; sections 40 apart; the stat card
    in four columns; the set-up well recessed on base with four 192 pt cards sharing its width at a 6 inset and concentric r.md corners;
    the headline's agent icons at 28 pt, overlapping by 8 with a 2 pt panel ring. Check with design's 4 pt grid
    overlay.
44. **Primary buttons** read `Theme.accent` (`Tokens.Colors.accent`, Cerulean `#1767E6` light, `#2B72E5` dark):
    an accent capsule, 32 tall, white label (5.1:1 and 4.53:1). Check the dark one on a real display.
45. **Brand icons** (`BrandIcon`, `BrandTile`, `BrandIconCatalog`). The installed app's icon wins; otherwise
    `bundle.sh` copies design's files to `Contents/Resources/BrandIcons`. `full` files are clipped to a 22.5%
    continuous squircle; `mark` files sit centred on a raised tile with 16% padding. Sizes: 28 pt in the Home
    headline and agent cards, 20 in rows, 16 in chips and retarget tabs. Check `ghostty.svg` loads through
    `NSImage(contentsOf:)`, iTerm2's 64 px JPEG stays sharp enough at 28 pt on 2x, and the headline stack overlaps
    8 with a 2 pt panel ring. Uninstall Claude (or run under a fresh user) to see the bundled fallback.
46. **Hairlines inside the shape.** Every edge is a `strokeBorder` and every row divider is an overlay
    (`View.divider`), so they add nothing to layout. Measure panel padding (36/32) and card padding (24/20/16)
    in a screenshot from the content edge, not from the line.
47. **Image-slot textures** (`Shaders/Textures.metal`, `Theme/Texture.swift`, `TextureSpec`, `SlotTreatment`,
    design's `treatment/TEXTURES.md` §3 and §5). Each slot's palette, low and high come from
    `design/treatment/palettes.json` (`scripts/sync-palettes.py` writes `TexturePalettes.generated.swift`;
    `paletteTableMatchesDesign` fails if they drift). A slot showing the user's own image stays raw. The pill and
    overlay carry no texture.
    - **Build:** `bundle.sh` compiles `Textures.metallib` with `xcrun -sdk macosx metal` and `metallib`
      (`-mmacosx-version-min=26.0`, flags unverified). If the Metal toolchain is missing it warns, and the slots
      show plain paintings. Check that the metallib lands in Resources and that removing it gives plain paintings
      with no console errors.
    - **Set-up cards:** 2 pt dither in the image's own palette (up to 24 colours, spread 20/255). Hovering a card
      dissolves it to the painting over 0.32 s with an ease-out, cell by cell in Bayer order; leaving reverses from
      wherever it got to (0.24 s). A done card settles on the painting over 0.6 s.
    - **Agent headers:** dither, and on hover a second layer of 6 pt JetBrains Mono glyphs dissolves in on top
      (0.42 s in, 0.3 s out). Check both layers stack: dither under glyphs, no seam, no flash on fast re-hover.
    - **Empty History:** 7 pt glyphs on the panel colour, dissolving in over 0.9 s when the card appears. This is
      the heaviest layer: watch the frame time on a large window.
    - **Plan and empty Lexicon:** dither and halftone, still.
    - **Onboarding:** 3 pt dither dissolving in over 0.9 s after 0.15 s. On the hotkey step, holding the key opens
      the mic into a discard sink: the painting drifts and its spread rises with the level (0.4 s in, 0.6 s out on
      release), and the pill meter follows the same level. Nothing is recorded or kept.
    - **Glyph atlas:** drawn at run time in JetBrains Mono Medium (`Resources/Fonts`, OFL in `OFL.txt`), registered
      for the process; it falls back to the system monospace if the font is missing. Check the glyphs are centred
      in their cells, not cut at the top.
    - **Colour space:** `layer.sample` may return linear values while the palette and `stretched` assume sRGB.
      If the tones look washed out or too dark next to `treat.py`, convert in the shader.
    - **Clock:** the timeline runs only while something moves or the mic test listens, and only while the window
      is on screen (minimise it and watch CPU fall to idle). Reduce Motion swaps every dissolve for a 0.15 s
      cross-fade and ignores the level.
48. **Design v4.1 alignment** (SPEC §4.2–4.8). Compare with `design/app/png/v4/*`:
    - **Sidebar lockup:** uses the small cut (`lockupMarkSmall`); the eyes stay open at x-height 10.
    - **Headline stack:** 20 pt tiles overlapping 6, with a 2 pt panel ring and the tile hairline, and the stack's
      centre level with the headline's line box.
    - **Stats:** "214 prompts" and "3 h 40 min" share one baseline per column.
    - **Set-up cards:** 192 pt tall; each title and meta line stays on one line at the 160 pt minimum card width.
    - **Nav:** Home, Agents, Usage, Lexicon, Shortcuts in that order, on ⌘1 to ⌘5 from anywhere in the window.
    - **Empty History** (`home-empty-*.png`): with no prompts the filter menu and search are hidden and the card
      reads "No prompts yet" over "Hold fn in Claude Code and say what you want built." with the key you chose.
    - **History:** collapsed rows are exactly 102 pt, and the time sits on the said line's baseline.
    - **Rows:** settings, agent switch, lexicon and shortcut rows are 56 pt with nothing truncated in English.
      Watch the Speech to text row beside its pop-up, and the Parakeet row's status text.
    - **Scroll edge:** the bottom of each page fades over about 48 pt.
    - **Orphans:** look for a paragraph ending on a lone word (onboarding, the Privacy pane's notes). SwiftUI's
      `Text` doesn't apply `NSParagraphStyle.lineBreakStrategy`, so `.pushOut` isn't set; any orphan is a copy fix.
49. **Usage** (`UsageView.swift`, `LimitPill`, `UsageMenuMeters`, `TokenUsage`, `DaemonClient` as
    `TokenUsageSource`). The app asks the engine for `usage.report` (`apps/usage/RPC.md`, "Mapping to the app's
    TokenUsage.Report") on each `usage.changed` notification, with a 60 s poll as the fallback, and on the period
    control. An engine without the method answers "method not found": the page reads "This version of the engine
    doesn't read agent usage yet.", the Home pill and the menu meters are absent, and the menu's Usage item opens
    the page. With the Rust engine (`bundle.sh` builds it), compare with `design/app/png/v4/usage-*.png` and
    `menubar-*.png`:
    - **Plan cards:** the reset sits on the label's baseline. At 90% or more the meter and reset turn danger, with
      the warning icon. Countdowns tick each minute. A window that reset since the reading reads "Reset since last
      read". A day or agent with nothing priced shows no cost, never $0.00.
    - **Live refresh:** with the page open, run Claude Code or Codex and watch the page update within seconds
      (`usage.changed`), not on the next minute.
    - **Chart:** bars 4 pt apart (narrower at 90 days), today in accent, and gridlines at 0/1M/2M/3M. Hovering
      anywhere in a column shows the rule and the tooltip, and the tooltip stays inside the card at the right
      edge.
    - **Split:** agents by tokens with Sotto's compiles last. Agents the report lists in `withoutLogs` (Cursor)
      follow greyed, with no bar and "No local logs", and are left out of the totals and the project stacks.
    - **Claude limits:** until Claude Code's status line is captured, the Claude card shows "Set up Claude
      limits" ("Fills after Claude Code's next answer" once on). Its popover explains the hook and holds the switch
      "Read Claude's plan limits from its status line", with what it changes and that off puts it back. The same
      switch sits in Settings › Privacy under "Claude plan limits". With a status line of your own in
      `~/.claude/settings.json`: turn it on, check yours still shows in Claude Code and the meters fill after its
      next answer, turn it off, and diff the file against `settings.json.sotto-backup` (only `statusLine` differs).
      A failure puts the switch back with the reason under it. A stale reading shows "Last read HH:mm".
    - **Agents a newer engine knows:** an agent id this build has no copy for shows the generic app icon and its
      catalog name ("Qwen Code"), or its id as words, and nothing else on the page breaks.
    - **Home pill:** at the headline's right, 32 tall; clicking it opens Usage.
    - **Menu:** the meters view is 280 wide at the top of the menu (`NSHostingView` in an `NSMenuItem`), sized
      by `fittingSize`. Check that it isn't clipped and that it redraws when reopened.
50. **Detection from the catalog** (`Detection/Harness.swift`, `AppCatalog`, `TerminalResolver`). Every route reads
    `TargetCatalog`, with dictation when nothing matches. For each case, check the pill names the harness and the
    compile carries `harness` (the engine log, or History's meta line):
    - **Terminal process:** `qwen`, `grok`, `devin` and `opencode` in Ghostty and iTerm2 compile for Qwen Code,
      Grok Build, Devin CLI and OpenCode. A `node …/@qwen-code/qwen-code/…` install is caught by argv.
    - **Desktop bundle:** the Grok Build app's chat compiles for Grok Build; its terminal running `grok` compiles for
      the Grok Build TUI. Devin Desktop, T3 Code, ChatGPT Classic and the Codex app each compile as themselves.
    - **Web host:** in Chrome and Safari, claude.ai, chatgpt.com, chat.deepseek.com, chat.qwen.ai, app.devin.ai,
      grok.com, t3.chat and kimi.com compile (via the tab address, or the Apple Events probe on a fresh Chrome),
      and a Google Doc in the same window dictates.
    - **Title fallback:** in Firefox, "… - Grok — Mozilla Firefox" compiles for Grok and "… - Google Docs" dictates.
51. **Agents for dozens** (`AgentsView`, `HarnessIcon`, `HarnessUse`). The tabs are the harnesses you've prompted,
    then those installed, then the default. The tab row scrolls sideways when it outgrows the page. Below,
    "More agents" lists the rest in Terminal, Editors & desktop and Web: 56 pt rows, nothing wrapping, search
    by name or provider, and a row opens its card. Icons: the installed app's icon, the bundled one for Claude,
    Codex, Grok Build, Gemini, VS Code and the other bundled brands, else a neutral tile with the provider's
    initial. Card paintings follow the provider: Anthropic, OpenAI, xAI, Google, then the "other" painting.
    Home's headline shows the first five installed.
52. **Project chip** (`ProjectChipMenu`, `ProjectChip`, `ProjectMemory`; context pack v2). In a browser tab or an
    editor without a terminal cwd, the ready card's header shows "Using <repo>" (or "Which project?" when the
    engine wasn't sure), with pack notes as one grey line under the header. Pick another project from the chip:
    the prompt compiles again with that project's context, and the next prompt in the same tab or window starts
    with your pick. Check the chip doesn't push the close button and long repo names truncate in the middle.

53. **Model from the chat's picker** (`ModelPicker`, `ModelProbe`). In a web chat or desktop chat app, key-down
    reads the model picker beside the composer through Accessibility, off the main thread within about 30 ms,
    and sends its label as `Target.model`; the card's agent pill then reads e.g. "claude.ai · Opus 5.5". The
    fixtures in `ModelPickerTests` are synthetic: AX tree shapes differ per browser (Chrome, Safari, Arc, Firefox)
    and per site release, so check on each of claude.ai, chatgpt.com, chat.deepseek.com, chat.qwen.ai, grok.com,
    kimi.com, chat.z.ai and t3.chat, and in the Claude, ChatGPT and Perplexity apps, that the pill shows the
    model you picked. Where it doesn't, record the window's tree as `AXSnapshot` JSON (role, title, value,
    description, focused, children) and add it as a fixture. Firefox builds web trees only with
    Accessibility on, and Chromium only once `BrowserAccess` has asked; Gemini's picker ("Fast", "Thinking")
    names no model, so it sends none. Time the probe on a long chat: it must give up rather than delay the pill.
54. **Model picker in the multi-model agent apps** (`Situation.readsModelPicker`, `ProviderTile`). In Grok Build
    (formerly Cursor) and Devin Desktop, the picker is read only while the agent's composer has focus; in T3 Code
    and paradev, anywhere but their code views and terminals. Sotto sets `AXManualAccessibility` on all four the
    first time each comes to the front. Check that T3 Code and paradev are Electron and build their trees once it's
    set, and that each composer's focus reads as chat (`EditorFocus.classify`). Then compile from each composer with
    a few models picked: the pill should read e.g. "T3 Code · Opus 5.5" with the provider's tile in front of it.
    With the code editor focused in Grok Build, the pill must show no model.
55. **Onboarding v5** (`OnboardingView`, `OnboardingSteps`, `OnboardingParts`, `OnboardingPainting`,
    `AccessibilityHelper`; design/app/ONBOARDING.md, MOTION.md). Run `tccutil reset All app.sotto.mac` first, then
    launch. Check each step against design/app/png/onboarding:
    - The window is 840 × 560 and nothing truncates. Steps slide in their direction (Back and Escape go left) and
      the footer stays put. The painting changes in Bayer cells over 0.7 s and drifts slowly (no drift under Reduce
      Motion). If the paintings show no texture anywhere, the metallib failed: see bundle.sh's warning.
    - Microphone: Allow microphone shows the system dialog, and the chip reads Waiting until you answer. Allowed
      starts the meter (the menu bar's mic dot shows while this step is up), and the line turns to "Sotto hears you."
      after half a second of voice. A denial offers Open Microphone settings and Skip for now.
    - Speech: shown only when Parakeet isn't ready.
    - Accessibility: Open Accessibility shows the system prompt, opens the pane, and floats the drag helper below
      System Settings' window. Dragging the icon into the list must add Sotto. The helper follows the window and
      closes once Sotto is trusted. Coming back to onboarding untrusted, or 12 s of waiting, shows Stale, with Reset and
      ask again (tccutil reset, the prompt again, the pane again) and Restart Sotto (quits and reopens this copy).
      Check whether `AXIsProcessTrusted()` turns true without the restart once the switch is on; if it only turns true after Restart, say so.
    - Model: Ollama and LM Studio are found if running, with the largest coding model picked. Pasting `sk-ant-…`
      names Anthropic. Test and continue shows Testing, then "Answered in … ms" and moves on after 0.6 s; a bad key
      shows the engine's message and Test again.
    - Try it: holding the talk key draws the pill in the practice field, not at the cursor; letting go shows the
      card over the field; Return or Insert types the prompt into the field and the primary turns to Continue. Use a
      different key changes the key everywhere.
    - Done: Open Sotto applies the login switch, closes onboarding and opens Home. Closing onboarding from its
      close button stops the meter and the helper.
56. **Corner icon** (`CornerDockPanel`, `CornerBadge`, `CornerDock`/`CornerDrag` in SottoKit). Off by default since 57;
    turn it on in Settings › General › Corner icon. Sotto's mark in a 44 pt
    black tab, flush in the bottom-left corner of the screen's visible frame (above the Dock, below the menu bar),
    square on the two screen edges and rounded (16) on the corner facing the middle.
    - Drag it to each corner: it follows the pointer as a rounded chip with a window shadow, and on release slides
      (0.28 s; instantly with Reduce Motion) into the nearest corner of the screen it was dropped on, flush with
      both edges. It never stays anywhere but a corner. Quit and relaunch: it comes back in the same corner.
    - With two displays: drag it onto the second and it docks there; unplug that display and it moves to the same
      corner of the remaining one. Hide or move the Dock: the bottom corners follow.
    - Click opens Home (onboarding while the microphone or Accessibility is missing). Right-click: Open Sotto, the
      four corners, Hide corner icon. Settings › General › Corner icon brings it back.
    - States: idle (white mark); listening (the mark breathes with the voice); writing (a blue arc circles the
      mark); set-up unfinished (dim mark, grey dot); error (red dot, the error's title as the tooltip).
    - Check it never takes focus from the app being typed into, appears on every Space and over full-screen apps,
      and sits under the overlay card when both overlap. Snapshots: `corner-*.png`.

### v6: the Willow pill, the preview card, prompt formatting, onboarding

How it was checked: `OverlayMotion` (every size, curve and derived moment), the session's follow-up, rating and
preview paths, `compile.partial` parsing and routing (`DaemonClient` drops stale and late previews), `PromptMarkup`,
the onboarding resume and the relaunch script run in `swift test` on Linux. The views type-check against the stubs.
Nothing was rendered; record the overlay at 60 fps and compare it with `design/app/MOTION.md` §7.

57. **The pill and the card** (`OverlayModel`, `Overlay.swift`, `OverlayMotion`, `OverlayPanel.place`). Bottom centre
    of the active screen, 16 pt above the Dock, on any display and with the Dock hidden or on the side.
    - Hold fn: a 34.5 square stretches to 363 over 800 ms and fades in; the bars and the words arrive at 200 ms.
      Check the bottom edge never moves and both sides grow at the same rate.
    - Let go: it contracts to 96 in 300 ms (half-way at 38 ms), the bars flatten, the spinner turns 3 times a second.
    - On the first preview the pill shrinks to a point and fades, and 330 ms later the card blooms from 96 × 34.5
      to 364 × h (at least 331) over 800 ms; the content arrives 300 ms in. Check the corners round in the first
      300 ms and nothing overshoots.
    - Esc or Confirm: the content leaves, then the card shrinks toward its bottom centre and is gone by about 590 ms.
      The panel orders out at 640 ms (`OverlayMotion.cardGone` + 50 ms): check no frame of the fold is cut off.
    - Plain dictation: no card; the processing pill collapses and the text lands.
    - Reduce Motion: every move becomes a 120 ms ease; the spinner holds still.
    - Snapshots: `overlay-pill-start`, `-listening`, `-compiling`, `-card-preview`, `-ready`, `-card-dismiss-mid`.
58. **The preview card** (`compile.partial`, engine PR #3). With a streaming route (OpenRouter, Groq, LM Studio,
    OpenAI-compatible) the card should bloom about 1.4 s after release with the prompt so far, Confirm dimmed with a
    spinner in place of ↵. When the result lands (about 3.1 s) the text changes in place: check the card does not
    flash, re-bloom or jump, and Return does nothing until then. A question replaces the preview. With a daemon
    built before #3 there are no previews and the card blooms on the result.
59. **Confirm, Ask follow up and the icons.** Return and a click both play the press (0.95 at 80 %, then 1.05).
    Hold fn with ⌘ on the card (or hold Ask follow up) and say a change: the pill comes back, and the card returns
    with the refined prompt and the earlier one a page back in the pager. Esc while speaking returns to the card.
    Good and bad toggle and are saved with the history entry; retry compiles again.
60. **Prompt formatting** (`PromptMarkup`, `PromptText`). Headings show without their `#`, `**bold**` in semibold,
    `` `code` `` and fenced blocks in the monospaced face with the fence lines hidden, bullets as •, and XML section
    tags dimmed. Copy and Confirm insert the prompt exactly as the engine returned it, markers included. The
    added-term underline must still sit under the right words inside bold and code runs.
61. **Onboarding after a reinstall** (`WindowRoute`, `OnboardingFlow.resume`, `Relaunch`). Delete the app and its
    settings, install, launch: only onboarding shows, with no main window behind it, until Done. Quit mid-way (or let
    the Accessibility step relaunch the app): onboarding opens on the step it was on. The relaunch waits for the old
    process to exit (up to 10 s) before `open`, so two copies never race.

### v6: the prompt coach (type-ahead suggestions)

How it was checked: `PromptCoach` (trigger gating, cache, stale and cancelled requests, Tab and Esc, the swap and
its fallback, the setting), `CoachSurface` (which apps and fields are watched; secure fields, terminals and code
never), `SwapStrategy`, `CoachPlacement` on five screen sizes in every corner, `CoachMotion`, and the
`prompt.suggest` contract (`RPCTests`, `DaemonClientTests` with a fake daemon) run in `swift test` on Linux. The
views and the app shell type-check against the stubs. Nothing was rendered or run on a Mac.

62. **Where it watches.** Type a prompt of 8+ words and pause 1.2 s in each: Claude desktop, ChatGPT desktop, Cursor
    and VS Code chat panels, Codex and Claude Code web pages, chatgpt.com, claude.ai, gemini.google.com in Safari,
    Chrome and Arc. The pill should appear in the corner icon's corner (bottom left by default) after about 300 ms
    of waiting and liquify into the panel. Check it never appears in: a terminal (Terminal, iTerm2, Ghostty, Warp),
    an editor's code view, a password field, Notes or Mail, the browser's address bar, a non-agent web page, an app
    set to "Always dictate", or before onboarding is done.
63. **Reading the field** (`CoachProbe.read`). Chromium and Electron composers (ProseMirror, Lexical) should report
    `AXTextArea` with the full text as `AXValue`. If a composer reads empty or partial, note the app: the coach
    asks nothing there (fewer than 8 words), which is safe but silent.
64. **Tab swaps it in** (`CoachProbe.swap`). In a native field (Claude or ChatGPT desktop, if their composer is a
    native text view) the value is set through Accessibility; in web and Electron composers it selects all and
    pastes. Each time the field is read back. Check: the app sends the new prompt (not the old one held in its
    state), undo (⌘Z) restores what you typed, your clipboard is back afterwards, and the check shows for about
    900 ms before the panel shrinks away. If the read-back fails the prompt is copied instead and the panel says so.
65. **Tab and Esc belong to the app otherwise.** Tab in the field with no panel up, with the panel up but focus in
    another field, while it's still streaming, and with ⇧/⌘/⌥/⌃ held: the app gets Tab. Esc dismisses only while
    the pill or panel shows, and the same text isn't suggested again.
66. **Typing on.** Type while the pill or panel shows: the panel folds back into the pill and it goes (about
    860 ms), the request is cancelled (`compile.cancel` in the engine log), and a pause asks again for the new text.
    Typing back to an earlier text shows its earlier suggestion without asking.
67. **Placement.** Every corner (drag the corner icon), with the icon shown and hidden, on a 13" and an external
    display, Dock bottom, side and hidden: the panel stays on screen, grows toward the middle from its corner, sits
    beside the icon, and never overlaps the voice pill or card. Hold the talk key while the panel shows: the coach
    steps aside for the voice overlay.
68. **The panel doesn't take focus.** With the panel up, keep typing in the agent's input; click Compare, Dismiss
    and Swap in without the agent's window losing focus. Hover an underlined term: "you wrote ‘…’ · why".
69. **Off means off.** Settings › General › "Suggest better prompts as I type" off: nothing shows and nothing is
    read from then on (no restart). The same for Pause in the menu bar and with Accessibility turned off. Onboarding's
    last step shows the switch with its one-line disclosure.
70. **Privacy.** `log stream --predicate 'process == "Sotto"'` while using it: only lines like "Sotto coach: prompt.suggest
    failed: offline" or "swapped in (select all and paste)", never the typed text or a prompt.
71. **Upgrade marks on the voice card.** Speak a vague phrase the engine upgrades: the term is underlined in the card
    without moving the layout, and hovering it reads "you said ‘…’ · why".
72. **Snapshots.** `coach-<corner>-thinking`, `-mid-expand`, `-streaming`, `-ready-upgrades`, `-swapped` for all four
    corners, and `overlay-ready-upgrades`. Compare with `design/app/MOTION.md` §7.1.
