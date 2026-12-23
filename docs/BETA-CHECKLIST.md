# Sotto beta: 20-minute check on your Mac

Run through this once before v0.1.0 goes public. Each line is pass or fail. For a fail, send a screenshot
and one line on what happened; that's enough to fix it. The full engineering list (54 items) is
`apps/mac/BUILD.md` › "Unverified until first Mac build"; this is the part that decides whether we ship.

You need: macOS 26 on Apple silicon, the `Sotto-app` zip from the latest green **mac** run (Actions tab), and
one of: Ollama or LM Studio running, or an OpenRouter / Anthropic / OpenAI key.

## 1. Install and first launch (3 min)

- [ ] Unzip, drag Sotto to Applications, right-click → Open (it's unsigned in the beta). It opens.
- [ ] The menu bar shows the Sotto mark.
- [ ] Onboarding asks for Microphone and Speech, then Accessibility. After turning Accessibility on, Sotto
      notices without a restart.
- [ ] Settings › Model finds your local model, or takes your key. "Test" answers in a few seconds.

## 2. Plain dictation (3 min)

- [ ] In Notes, hold **fn**, say a sentence, let go. Clean text lands where the cursor was.
      (If fn opens emoji or dictation: System Settings › Keyboard › "Press 🌐 key to" → Do Nothing.)
- [ ] Same in Slack or Messages, and in a Safari text field.
- [ ] The pill sits next to the text field, and the pill-to-card motion is smooth (no jump, no flash).

## 3. Prompt compiling in an agent (5 min)

- [ ] In a terminal running Claude Code inside a git repo, hold fn and ramble a task ("the login page breaks on
      mobile, fix it, check the tests"). A structured prompt lands in the input, mentioning real files from the
      repo.
- [ ] The card's pill reads "Claude Code · <your model>", e.g. "Claude Code · Opus 5.5".
- [ ] The "Using <repo>" chip names the right repo.
- [ ] Press ⇥ on the card: it retargets to another agent without a new model call.
- [ ] Same in Codex or Grok Build (Cursor), if you have them. In Grok Build, with the **agent chat** focused,
      the pill shows the model from its dropdown; with the **code editor** focused, no model is shown.

## 4. Browser sessions (4 min)

- [ ] In Chrome on claude.ai: hold fn in the chat box. The pill reads "claude.ai · <model in the picker>".
- [ ] Same on chatgpt.com in Safari (Safari may ask to allow Sotto to control it: allow).
- [ ] On a github.com pull request tab, ramble "fix what CI is complaining about". The prompt cites the
      failing check and the PR, not generic advice. (Needs `gh auth login` or a GH_TOKEN.)

## 5. App window and Usage (3 min)

- [ ] Open the window from the menu bar. Home, History, Agents, Usage and Settings all open; nothing is
      clipped or overlapping at the smallest window size.
- [ ] Paintings show their texture (dither / halftone), not a flat photo. (Snapshots can't capture this.)
- [ ] Usage shows your real Claude Code / Codex token use for the last 7 days.
- [ ] Dark mode: true black, white text, nothing glowing cheaply.

## 6. Leave it running (2 min, then an hour)

- [ ] Activity Monitor: Sotto idle near 0% CPU. Note its memory and the `sotto` helper's (rough targets: under
      ~150 MB and ~30 MB; the on-device speech model adds ~0.3–0.6 GB while loaded).
- [ ] After an hour of normal use, no crash and no stuck pill.

## Send back

Pass/fail per section, screenshots of any fail, and, if anything crashed, the newest `Sotto-*.ips` from `~/Library/Logs/DiagnosticReports/`.
