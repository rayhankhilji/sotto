Sotto is the intent layer between you and your coding agent. Hold a key and ramble at your Mac; Sotto reads
your repo and session and types the prompt a specialist would write into Claude Code, Codex, Cursor or a chat.

## Download

- Apple silicon (M1 or later): [Sotto-AppleSilicon.dmg](https://github.com/rayhankhilji/sotto/releases/download/__TAG__/Sotto-AppleSilicon.dmg)
- Intel: [Sotto-Intel.dmg](https://github.com/rayhankhilji/sotto/releases/download/__TAG__/Sotto-Intel.dmg)
- Command line engine only: `sotto-darwin-arm64` / `sotto-darwin-x64` on the
  [rayhankhilji/sotto release](https://github.com/rayhankhilji/sotto/releases/tag/__TAG__)
- `SHA256SUMS` lists the checksum of each file.

Install, first open and permissions: [docs/INSTALL.md](https://github.com/rayhankhilji/sotto/blob/__TAG__/docs/INSTALL.md).

## Requirements

- macOS 26 (Tahoe) or later.
- A model: Ollama or LM Studio running on this Mac, or an API key for OpenRouter, Anthropic, OpenAI, Gemini or
  Groq.

## Known limits of this beta (__VERSION__)

- If the build isn't signed with a Developer ID, macOS blocks the first open; INSTALL.md shows the one-time way
  past it, and each update may need Accessibility turned on again.
- No automatic updates yet: download the new DMG and replace the app.
- Prompt compiling sends what you said and the context Sotto gathered to the model you chose; with a local
  model nothing leaves your Mac.
- English only.
- It's a beta: expect rough edges, and send the newest `Sotto-*.ips` from `~/Library/Logs/DiagnosticReports/`
  with any crash report.
