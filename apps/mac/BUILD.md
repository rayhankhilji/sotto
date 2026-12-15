# Building Sotto for macOS

The app has never been compiled on a Mac: CI could not run (GitHub billing), so only `SottoKit` has
been built and tested, on Linux. `SottoUI` and `SottoApp` have been type-checked with Swift 6.3 on
Linux against stand-in Apple modules written from Apple's documentation, so mistakes against the
documented APIs are gone, but the real SDK can still differ. Expect a few compile errors on the first
build. "Unverified until first Mac build" at the end ranks where to look.

## What you need

- A Mac on macOS 26 or later (Apple silicon or Intel).
- Xcode 26, or its command line tools (`xcode-select --install`). `swift --version` should say 6.2 or later.
- Bun (`curl -fsSL https://bun.sh/install | bash`), which builds the bundled `sotto` engine.

## Build and run, one command

From the repository root:

```sh
./apps/mac/scripts/build-app.sh --run
```

This builds the daemon with Bun (`bun-darwin-arm64` or `bun-darwin-x64`, to match the Mac), builds the
Swift app in release, assembles `apps/mac/build/Sotto.app` (`scripts/bundle.sh`), signs it ad hoc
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

1. **Microphone**: a system prompt.
2. **Accessibility**: System Settings → Privacy & Security → Accessibility, turn on Sotto. Sotto needs it
   to see the focused app and paste into it. Ad hoc signed builds get a new signature every build, so
   macOS may forget this grant after a rebuild. Remove Sotto from the list and add it again.
3. **Talk key**: hold fn by default. If holding fn opens the emoji picker or dictation, set System
   Settings → Keyboard → "Press 🌐 key to" → "Do Nothing", or pick Right Option in onboarding.
4. **Model**: a local Ollama or LM Studio is found automatically. Cloud keys go in the Keychain from
   Models → Add key, and are passed to the engine with `config.setSecrets`, never written to disk.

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

- the app gets `Bundle/Sotto.entitlements` (audio input);
- the daemon gets `Bundle/daemon.entitlements` (allow-jit and allow-unsigned-executable-memory, needed by
  the Bun runtime).

It then submits a zip to the notary service, waits, staples the ticket, and checks the result with
`spctl --assess`. Ship `apps/mac/build/Sotto.app`, zipped with `ditto -c -k --keepParent`.

`release.yml` calls `scripts/bundle.sh` with `ARCH=arm64|x86_64`, `DAEMON=<path>`, `VERSION=<x.y.z>`.

## Unverified until first Mac build

How it was checked: `SottoUI` and `SottoApp` type-check under Swift 6.3 (the Xcode 26 compiler) in
Swift 6 language mode on Linux, against stub `AppKit`, `SwiftUI`, `AVFoundation`, `Speech`,
`CoreGraphics`, `ApplicationServices`, `Security`, `ServiceManagement` and `Darwin` modules. Each
stub declaration was copied from Apple's documentation (signature, availability, `Sendable`, actor
isolation). Foundation and Dispatch were the real Linux ones. That check found one real error, the
event tap callback, now fixed.

The items below are what that method can't settle. Each depends on the SDK's annotations or on
runtime behaviour. They are ranked by how likely they are to fail, compile errors first.

### Could fail to compile

1. **AppKit and Foundation closures under strict concurrency** (`AppController.swift`: the
   `NSEvent` local monitor, the workspace notification observer, both `Timer(timeInterval:repeats:block:)`
   timers; `StatusItem.swift` pulse timer). Each closure is formed on the main actor and calls
   main-actor methods. If the SDK marks a handler `@Sendable` and not main-actor, Swift 6 reports
   "call to main actor-isolated instance method in a synchronous nonisolated context".
   *Fix:* wrap the body in `MainActor.assumeIsolated { … }`. All of these run on the main thread:
   local monitors always do, the observer uses `queue: .main`, and the timers are on the main run loop.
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
3. **`AttributedString` with a SwiftUI `Color` foreground** (`OverlayView.swift:201`, spoken text).
   The documented attribute is `AttributeScopes.SwiftUIAttributes.foregroundColor`. The file also sees
   AppKit's `NSColor` attribute of the same name. If the compiler calls it ambiguous, write
   `a.swiftUI.foregroundColor = …`.
   [foregroundColor](https://developer.apple.com/documentation/foundation/attributescopes/swiftuiattributes/foregroundcolor).
4. **`.task(id:)` isolation** (`OverlayView.swift`). The stub needed `@_inheritActorContext` to accept
   main-actor model access, as the real SDK declares. If it errors, mark the closure `@MainActor in`.
   [task(id:priority:_:)](https://developer.apple.com/documentation/swiftui/view/task(id:priority:_:)).
5. **`kSec*` constants** (`Keychain.swift`) as globals under strict concurrency. They're imported C
   constants and normally fine. If one is flagged, copy it into a local `let` first.
   [kSecClass](https://developer.apple.com/documentation/security/ksecclass).
6. **Warnings to expect, not errors:**
   - `installTap(onBus:…)` is deprecated in macOS 27;
   - Swift 6.4 may warn that a `weak` capture "differs" (`AppController.swift` timers and the
     observer).

   [installTap](https://developer.apple.com/documentation/avfaudio/avaudionode/installtap(onbus:buffersize:format:block:)).

### Could misbehave at run time

7. **The Bun daemon under the hardened runtime.** `Bundle/daemon.entitlements` grants
   `allow-jit` and `allow-unsigned-executable-memory`. If the signed app reports the engine exited at
   launch (`Contents/Helpers/sotto daemon` killed with `SIGKILL`/code signature invalid), add
   `com.apple.security.cs.disable-executable-page-protection`, `allow-dyld-environment-variables` and
   `disable-library-validation`, Bun's full documented set.
   [Bun: codesign a macOS executable](https://bun.sh/guides/runtime/codesign-macos-executable),
   [allow-jit](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.cs.allow-jit).
8. **fn / globe as the talk key.** The tap matches key code 63 (`kVK_Function`) and also 179, which
   some globe-key keyboards may report, with `maskSecondaryFn` for down/up. If holding fn does nothing,
   log `keyCode` in `AppController.tapEvent` and add it to `Hotkey.matches`. If fn opens the emoji
   picker, set "Press 🌐 key to" → "Do Nothing" (onboarding says so).
   [maskSecondaryFn](https://developer.apple.com/documentation/coregraphics/cgeventflags/masksecondaryfn).
9. **Focus before ⌘V.** After a card, `relinquishKey()` orders the non-activating panel out and back
   in, then the inserter waits 50 ms (120 ms if it had to activate the app) and posts ⌘V to
   `cghidEventTap`. If the paste lands nowhere, raise the 50 ms or call
   `NSRunningApplication.activate` unconditionally.
   [orderOut(_:)](https://developer.apple.com/documentation/appkit/nswindow/orderout(_:)),
   [post(tap:)](https://developer.apple.com/documentation/coregraphics/cgevent/post(tap:)),
   [nonactivatingPanel](https://developer.apple.com/documentation/appkit/nswindow/stylemask-swift.struct/nonactivatingpanel).
10. **Pasting where Accessibility shows nothing.** An app with no focused AX element now gets the paste
    (terminals like Alacritty and kitty expose little). In an app with nothing focused, ⌘V may then do
    nothing; the prompt is still in History. Rule: `TextTarget.accepts` in `SottoKit`.
11. **Speech without `SFSpeechRecognizer` authorization.** Apple's SpeechAnalyzer sample asks only for
    the microphone, so Sotto does too. If transcription fails with an authorization error, call
    `SFSpeechRecognizer.requestAuthorization` in onboarding (the usage string is in `Info.plist`). Also
    check that `.volatileResults` partials replace each other and finals accumulate.
    [SpeechAnalyzer](https://developer.apple.com/documentation/speech/speechanalyzer),
    [Apple's sample](https://developer.apple.com/documentation/speech/bringing-advanced-speech-to-text-capabilities-to-your-app),
    [volatileResults](https://developer.apple.com/documentation/speech/speechtranscriber/reportingoption/volatileresults).
12. **iTerm2 tab detection.** Sessions are looked up under `iTermServer-*` processes as well as iTerm2
    itself. If iTerm2 still shows no repo, run `ps -o pid,ppid,tty,comm -ax | grep -i iterm` and adjust
    `TerminalResolver.hostRoots`. Shells inside tmux aren't found (tmux's server is launchd's child).
13. **`Image(systemName: "accessibility")`** in onboarding. If it renders empty, pick the name from the
    SF Symbols app. [Image(systemName:)](https://developer.apple.com/documentation/swiftui/image/init(systemname:)).
14. **Toolbar and search in the main window** rely on `sceneBridgingOptions = [.toolbars, .title]`
    (`Windows.swift`). If the History and Lexicon search fields don't appear, try `.all`, or move
    `.searchable` out of the toolbar placement.
    [sceneBridgingOptions](https://developer.apple.com/documentation/swiftui/nshostingcontroller/scenebridgingoptions).
15. **Term highlights under the glyphs** (`PromptTextView.swift` overrides `draw(_:)` and draws before
    `super`). If they don't show, or the selection hides them, draw them in `drawBackground(in:)` instead.
    [draw(_:)](https://developer.apple.com/documentation/appkit/nsview/draw(_:)).
16. **Snapshots** (`--snapshot`) render through `cacheDisplay(in:to:)`; glass may look flat offscreen.
    That's a snapshot limitation, not an app bug.
    [cacheDisplay(in:to:)](https://developer.apple.com/documentation/appkit/nsview/cachedisplay(in:to:)).

### Packaging and CI

17. **Release binary path.** `bundle.sh` expects `.build/<arch>-apple-macosx/release/Sotto` after
    `swift build -c release --arch <arch>`. If SwiftPM puts it elsewhere, use
    `swift build -c release --arch <arch> --show-bin-path`.
18. **`macos-26` runner label** in `.github/workflows/mac.yml`. If GitHub reports no such runner, use
    the newest `macos-*` label in [actions/runner-images](https://github.com/actions/runner-images) with
    Xcode 26 selected.
