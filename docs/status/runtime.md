# runtime status

## Now

- Done with the brief. Open: the `endpoints` contract Ask below; live smoke against a real key when one exists.

## Done

- `@sotto/providers`: one `LLM` per provider over plain `fetch`, native structured output per API,
  timeouts, caller abort, one retry on 429/5xx, typed `ProviderError` with human message + next step,
  local discovery, `pickAuto`, transcription (Groq, OpenAI). Verified: `bun test packages/providers`
  (52 tests, real local HTTP servers per wire format, incl. Sotto Cloud's error shapes: 401/402
  `resets_at`/403 plan codes/429 with long `Retry-After`).
- `@sotto/context`: `gather()` → `ContextPack` in < 300 ms, never throws. Repo root, name, remote
  (credentials stripped), branch (read from `.git`, worktrees included), stack, trimmed tree, README,
  agent instruction files, commits, dirty files, Claude Code + Codex sessions, GitHub issues via `gh api`.
  Verified: `bun test packages/context` (temp git repos, synthetic transcripts incl. `.jsonl.zst`), and
  against this repo and this machine's real Claude Code transcript (8 ms; session turns read correctly).

- `apps/cli` (`@sotto/cli`, wired to the real `@sotto/core`): `sotto "ramble"` / `sotto compile
  [--target] [--model] [--learn] [--json] [--answer]`, `providers list|detect|test`, `config get|set`,
  `daemon`, `mcp`. Verified:
  - `bun test apps/cli`: daemon test drives the real subprocess over stdio (every rpc.ts method, progress,
    cancel, retarget, parse errors, stdin close); MCP test uses the official SDK client; CLI tests run the
    real command end to end against a fake model.
  - `bash scripts/e2e.sh` (QA's suite, against the compiled `apps/cli/dist/sotto-linux-x64`): 11 pass.
  - Ran against this repo in a pseudo-TTY: spinner stages on stderr, prompt alone on stdout.
- Binaries: `bun apps/cli/scripts/build.ts` → `apps/cli/dist/sotto-{darwin-arm64,darwin-x64,linux-x64}`
  (85.7 / 94.4 / 104.8 MB) + `SHA256SUMS`; two builds gave identical sums. CI form `--target
  bun-darwin-<arch> --outfile <path>` (used by mac.yml, release.yml) builds one binary to that path.
  `sotto-linux-x64 --version`, `providers detect`, and a piped daemon session all run.
- Root `bun run check`: green (225 tests, 6 skipped live tests, 0 fail).

## Decisions

- **Wire formats** (each checked against the vendor's current docs on 2026-12-15; links in code):
  - OpenAI → Responses API (`/v1/responses`), instructions as the first `developer` input item (GPT-6.2+),
    `text.format` json_schema, `store: false`, `reasoning.effort: "low"` (compile is a short extraction).
  - Anthropic → Messages with `anthropic-version: 2026-10-21` and `output_config.format` json_schema.
    That version rejects `temperature`, so we never send it.
  - Gemini → Interactions API (generateContent is legacy), stateless history, `store: false`,
    `response_format` with schema, `Api-Revision: 2026-05-20`.
  - OpenRouter / Groq / LM Studio / llama.cpp / any OpenAI-compatible / Sotto Cloud → Chat Completions
    with `response_format: json_schema`. OpenRouter adds `provider.require_parameters` so it only routes
    to upstreams that honour the schema. Groq gets `strict: false` (strict only on some Groq models).
  - Ollama → `/api/chat` with the schema in `format`. `think` left unset (values differ per model).
  - `strict: true` only when the schema already satisfies strict rules (`isStrictCompatible`).
  - Temperature only goes to Groq, Ollama, LM Studio and generic OpenAI-compatible servers.
- **Structured output fallback**: a 400 to a native-schema request retries once with the schema in the
  instructions; every structured answer is validated locally; one repair turn lists exact schema errors;
  still wrong → `bad_output`.
- **402** (out of credits) maps to `rate_limit` with a credits-specific hint.
- **Default models** for "auto": Anthropic `claude-haiku-5-5`, OpenAI `gpt-6.2-sol`, Gemini
  `gemini-3.8-flash`, Groq `openai/gpt-oss-120b`, OpenRouter `anthropic/claude-haiku-5.5`, Sotto Cloud
  `auto` (server decides). Local: a mid-size chat model (7–35B) beats tiny or huge ones.
- **Auto order**: user's `providerOrder` first, then local (Ollama, LM Studio, other local servers) →
  Sotto Cloud → OpenRouter → Anthropic → OpenAI → Gemini → Groq (SOTTO.md §3). Nothing usable →
  `config` error telling the user exactly what to set.
- **Local discovery** probes Ollama `:11434`, LM Studio `:1234`, and OpenAI-compatible ports 8080
  (llama.cpp/llamafile), 8000 (vLLM), 1337 (Jan), 5000, 5001, 4891, all in parallel with a 250 ms cap.
- **Sessions**: newest transcript modified within 6 h; Claude Code dirs for the repo root, its subdirs,
  and its ancestors (ancestors only count when the transcript's latest `cwd` is inside the repo, because
  Claude Code keys transcripts by launch dir). Codex rollouts matched by `session_meta.cwd`. Thinking is
  never read; consecutive tool calls collapse to one line; credentials are redacted from all session
  text and the selection.
- **GitHub issues** via `gh api repos/{owner}/{repo}/issues` (REST; also lists PRs). It's network-bound,
  so it's cached per repo for 5 min and refreshed in the background; the first gather usually omits it.

- **CLI output**: stdout carries only the prompt (or `--json`); spinner, details and errors go to stderr.
  Exit codes: 0 ok, 1 error (message + next step), 3 a clarifying question nobody answered (non-TTY;
  re-run with `--answer`), 130 cancelled.
- **Target detection** (`--target` unset): `CLAUDECODE` → claude-code, `GEMINI_CLI` → gemini-cli,
  `CODEX_THREAD_ID` → codex, else the agent of the session just read, else `defaultTarget`.
  MCP defaults to the calling client's name.
- **Daemon errors**: JSON-RPC standard codes plus -32001 provider, -32002 compile, -32003 cancelled,
  -32004 unknown requestId, -32005 invalid settings; `error.data = { kind, hint }`. Full table in
  `apps/cli/README.md`.
- **Dependency: `zod` 4.6.6** in `apps/cli` only. It is a required peer of `@modelcontextprotocol/sdk`
  (tool input schemas are zod objects); no other use.
- **Config** at `$SOTTO_CONFIG_DIR` → `$XDG_CONFIG_HOME/sotto` → `~/.config/sotto`, `config.json`,
  written atomically; unknown keys and bad values are rejected with the valid choices. Secrets never
  touch disk: env vars or `config.setSecrets` (memory only).
- Blank optional arguments (`model: ""`) mean "use the default" on every surface, because some MCP
  clients send every field.

## Asks

- **Contracts: base URL overrides.** `SottoConfig` has nowhere to put a custom OpenAI-compatible URL,
  a non-default Ollama host or a Sotto Cloud URL. Proposed diff to `packages/contracts/src/rpc.ts`:

  ```ts
  export interface SottoConfig {
    ...
    /** Base URL overrides per provider, e.g. { "openai-compatible": "http://box:8080/v1", "sotto-cloud": "https://api.sotto.dev" }. */
    endpoints?: Partial<Record<ProviderKind, string>>;
  }
  ```

  Until then the CLI stores `endpoints` alongside the contract fields in `~/.config/sotto/config.json`
  and `config.get` returns it as an extra field.

## Risks

- Darwin binaries are cross-compiled on Linux and unsigned. The mac build must codesign them with the
  `allow-jit` and `allow-unsigned-executable-memory` entitlements (Bun's JIT needs both).
- Sotto Cloud's domain is not final. The default `https://api.sotto.dev` is overridable with
  `SOTTO_CLOUD_URL` or `endpoints["sotto-cloud"]` in config.

- No live model credentials in this container (OpenRouter returns 401 for a dummy bearer; no proxy-injected
  key). Every wire format is tested against a local fake server built from the vendor docs; the live smoke
  test runs only when `OPENROUTER_API_KEY` (or another key) is set.
