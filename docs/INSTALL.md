# Installing Sotto

Sotto needs macOS 26 (Tahoe) or later.

## 1. Download

From the [latest release](https://github.com/rayhankhilji/sotto/releases/latest), take the DMG for your
Mac's chip (Apple menu › About This Mac, "Chip"):

- Apple M1 or later: `Sotto-AppleSilicon.dmg`
- Intel: `Sotto-Intel.dmg`

To check the download, compare its checksum with the line for it in the release's `SHA256SUMS`:

```bash
shasum -a 256 ~/Downloads/Sotto-AppleSilicon.dmg
```

## 2. Install

Open the DMG and drag **Sotto** onto **Applications**. Eject the DMG.

## 3. First open

If the release notes say the build is signed and notarized, double-click Sotto in Applications and skip to
step 4.

A beta build may be signed ad hoc only, without an Apple Developer ID. macOS then blocks the first open with a
dialog saying Apple could not verify Sotto is free of malware. Click **Done**, then:

1. Choose Apple menu › System Settings › Privacy & Security.
2. Scroll down to Security. Next to the message about Sotto, click **Open Anyway**. The button is there for
   about an hour after you tried to open the app.
3. Enter your login password, then click **Open** in the dialog that follows.

macOS remembers the exception; after that Sotto opens normally. Since macOS 15, Control-click (right-click) ›
Open no longer skips this check, so use System Settings. Apple's documentation:
[Open a Mac app from an unknown developer](https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unknown-developer-mh40616/mac),
[Safely open apps on your Mac](https://support.apple.com/en-us/102445),
[Updates to runtime protection in macOS Sequoia](https://developer.apple.com/news/?id=saqachfa).

**Terminal alternative.** If there's no Open Anyway button, or macOS says Sotto "is damaged", remove the
quarantine flag your browser put on the download:

```bash
xattr -dr com.apple.quarantine /Applications/Sotto.app
```

This tells macOS the app didn't come from the internet, so Gatekeeper doesn't check it at all. Do it only for a
copy whose checksum matches `SHA256SUMS` from this repo's release page.

## 4. Permissions

Onboarding walks through each one, and each can be skipped and turned on later in Sotto's Settings ›
Privacy › Permissions or in System Settings › Privacy & Security.

- **Microphone**: so Sotto hears you while you hold the talk key (**fn** by default). Click Allow.
- **Speech Recognition**: asked when dictation runs on Apple's on-device recogniser: always on Intel Macs, and
  on Apple silicon until Sotto's own speech model (Parakeet, Settings › Dictation) is on this Mac.
- **Accessibility** (onboarding calls it Typing): so Sotto can type into your apps. Onboarding opens System
  Settings › Privacy & Security › Accessibility; switch Sotto on, or drag it into the list. Without it, Sotto
  still works but you copy prompts from its card.
- **Automation**: the first time you talk in Chrome, Arc, Brave, Edge or Safari, macOS asks whether Sotto may
  control that browser. Sotto only asks it for the address of the current tab. If you say no, Sotto goes by the
  window title.

**After an update** of an ad hoc signed build, macOS may still show Sotto switched on in Accessibility but not
let the new copy type, because it ties the grant to the old copy's signature. To fix it:

1. Quit Sotto (menu bar icon › Quit Sotto).
2. In System Settings › Privacy & Security › Accessibility, select Sotto and click **–** to remove it.
3. Click **+**, choose `/Applications/Sotto.app`, and switch it on.
4. Open Sotto again.

During onboarding, if Sotto is still waiting after you switch it on, it offers **Reset and ask again**, which
removes Sotto from the list and asks again, and **Restart Sotto**.

## 5. Choose a model

Onboarding's Model step offers three choices; pick one and click **Test and continue**, or skip and choose
later in Settings › Models.

- **On this Mac**: Sotto looks for Ollama and LM Studio running on this Mac and picks the largest coding model
  it finds; you can pick another. Compiling then stays on your Mac. If neither is installed, it links to both.
- **Your API key**: paste a key from Anthropic, OpenAI, OpenRouter, Groq or Gemini. Sotto tells the provider
  from the key and stores it in your Keychain.
- **Sotto Cloud**: **Start free** sets up Sotto's hosted model on this Mac. No account or card needed.

Then the Try it step lets you practise with the talk key; nothing is sent.

The last step, Done, has **Suggest better prompts as I type**, on by default: in AI agent inputs only, what you
type is sent to the model you chose and a sharper prompt appears in the corner (Tab swaps it in). Turn it off
there or in Settings › General.

## Uninstall

1. If you turned on "Read Claude's plan limits from its status line" (Usage), turn it off first, so Claude
   Code's previous status line is put back.
2. Quit Sotto (menu bar icon › Quit Sotto) and move `/Applications/Sotto.app` to the Trash.
3. To remove its data too (history, the speech model, settings), run these in Terminal:

```bash
rm -rf ~/Library/Application\ Support/Sotto ~/.config/sotto
```

```bash
defaults delete app.sotto.mac
```

```bash
tccutil reset All app.sotto.mac
```

API keys are in your login keychain: open Keychain Access, search for `app.sotto.mac`, and delete the entries.
