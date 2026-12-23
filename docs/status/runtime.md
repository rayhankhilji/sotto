# runtime status

## Now

- App-window daemon side done (2026-12-16): per-agent prefs, user terms, account.usage. Nothing in progress.
- **The engine is Rust now (2026-12-16, engine agent).** `apps/engine` ships as `sotto`. The TypeScript packages
  are the reference (SOTTO.md §3 and its decisions log).

## Engine (Rust, `apps/engine`)

Measured on Linux x64 with `apps/cli/scripts/bench-daemon.ts --runs 30 --idle-s 30`. The compile column is
31 `compile.run` calls against the fake model (`apps/cli/test/fake-model.ts`) in one daemon:

|               | binary   | cold start to hello p50 / p95 | idle RSS | idle CPU (30 s) | compile p50 / p95 | RSS after compiles |
| ------------- | -------- | ----------------------------- | -------- | --------------- | ----------------- | ------------------ |
| Bun (TS)      | 108.1 MB | 12 / 13 ms                    | 41.8 MB  | 5 ticks         | 2.8–3.1 / 4–5 ms  | 70–73 MB           |
| Rust (engine) | 4.2 MB   | 1 / 2 ms                      | 5.3 MB   | 0 ticks         | 2.9 / 3.3–3.6 ms  | 14 MB              |

`context.gather` on this repo takes 5–7 ms on both. The first compile in a process takes 20 ms on both.
`usage.report` takes about 50 ms cold and brings RSS to about 20 MB.

- **Verified:**
  - `cargo test` passes 196 tests (plus 1 ignored live HTTPS test), and fmt and clippy are clean.
  - `SOTTO_BIN=apps/engine/target/release/sotto bun test apps/cli/test` passes 42 of 42 (the TypeScript engine
    also passes 42), and `scripts/e2e.sh` passes 16 of 16 on both.
  - The Swift `RealDaemonTests` pass 7 of 7 with `SOTTO_DAEMON_BIN` pointing at the Rust binary.
  - A TypeScript vs Rust diff of CLI output (help, version, config, providers, cloud, errors) matched in all 20
    cases. A daemon session (compile, retarget, question, verbatim, errors) matched line for line except the
    key order noted below.
- **Not at parity (minor):**
  - Key order inside a verbatim `CompileResult`: `intent` and `terms` come after `fidelity` and `profile`.
    The JSON is the same.
  - The text of JSON parse error details.
  - The absolute times readable to a person (`readableTime`) name only common zones the way ICU does.
  - Lone UTF-16 surrogates in input.
  - `LexiconEntry` always writes `stackHints`.
  - A `ContextPack` round-tripped through the app is checked against its shape, which is stricter than the
    TypeScript cast.
  - `toFixed` rounding at exact halves.
  - The MCP server ignores a line that is not valid JSON, where the SDK answers with a parse error.
- **Usage (engine only):**
  - The methods are `usage.refresh`, `usage.summary`, `usage.limits`, `usage.sources` and
    `usage.report { days }`, plus the notification `usage.changed { generation }`.
  - `usage.statusline.status`, `usage.statusline.install` and `usage.statusline.uninstall` manage the Claude
    status-line hook.
  - The `sotto usage-statusline -- <previous command>` hook isn't in `--help`; only Claude Code runs it.
  - Sotto's own calls (`compile`, and `check` for `providers.test`) go to `<config dir>/usage/sotto.jsonl`.
    Transcription has no token counts, so it isn't logged.
- **Needs a Mac:**
  - The first `aarch64-apple-darwin` build (ring needs Xcode's SDK headers).
  - The signed helper under the hardened runtime with no entitlements.
  - `usage.limits` with the opt-in check, which reads the Keychain through `/usr/bin/security`.

## Latency and leanness (measured, 2026-12-15)

Compile path, real OpenRouter calls on design/examples utterances (pool-hall, pool-hall-followup,
platformer-jump), `apps/cli/scripts/bench-latency.ts`. ms p50 / p95; "before" for Haiku and Sonnet is the same
code with the cache marks stripped (`--variant no-cache`) plus the pre-change baseline run.

| model            |        | n   | context   | lexicon   | intent       | render    | fidelity  | total        | $/compile |
| ---------------- | ------ | --- | --------- | --------- | ------------ | --------- | --------- | ------------ | --------- |
| Haiku 5.5        | before | 33  | 9.6 / 25  | 2.7 / 23  | 2251 / 3151  | 0.3 / 0.7 | 1.5 / 2.5 | 2263 / 3187  | 0.00050   |
| Haiku 5.5        | after  | 33  | 5.6 / 13  | 2.8 / 24  | 2084 / 4149  | 0.2 / 0.7 | 1.6 / 2.4 | 2096 / 4193  | 0.00026   |
| Sonnet 5.5       | before | 12  | 5.5 / 18  | 3.9 / 27  | 2620 / 4319  | 0.2 / 0.8 | 1.5 / 2.1 | 2629 / 4359  | 0.00983   |
| Sonnet 5.5       | after  | 12  | 5.2 / 9.9 | 3.3 / 25  | 2444 / 4339  | 0.1 / 0.8 | 1.3 / 2.1 | 2453 / 4350  | 0.00517   |
| Gemini 3.8 Flash | before | 9   | 24 / 28   | 1.5 / 2.1 | 2934 / 4040  | 0.1 / 0.3 | 1.3 / 1.8 | 2960 / 4069  | 0.00247   |
| Gemini 3.8 Flash | after  | 9   | 6.0 / 11  | 1.4 / 2.9 | 3810 / 11524 | 0.1 / 0.3 | 1.6 / 4.6 | 3822 / 11532 | 0.00242   |

- The model call is > 99% of a compile. Non-streamed, so TTFB is response headers and equals the total.
  Streaming probes: Haiku TTFT ~0.5–0.9 s then ~250 tok/s for ~350–450 output tokens; Sonnet TTFT ~1.1–1.4 s,
  ~170 tok/s. Output length, not input, sets the time. p95s are single upstream stalls (Gemini once took 11.5 s).
- Context's "before" 25 ms was a fresh worktree whose git index wasn't refreshed yet, not a code change.
- Lexicon p95 (~23 ms) is the first compile in a process; after `provider.warm` it is ~2 ms (primed).
- Prompt caching (system + worked example, ~2.7k tokens): Sonnet p50 −180 to −400 ms across runs (TTFT probe
  1369 → 1114 ms), Haiku latency unchanged within noise; input cost −45% (Sonnet) and −49% (Haiku).
- Direct Anthropic effort: via OpenRouter, Sonnet 5.5 at effort high (the direct API's default) spent 666
  reasoning tokens and took 9.0 s against 3.9 s at low; the direct wire now sends low (not measurable here
  without an Anthropic key).
- `provider.warm`: cold vs warm compile in fresh processes, Haiku n=8 each: intent p50 2080 → 2012 ms. In this
  container the agent proxy terminates TLS locally and keeps upstream connections, so a plain request is
  ~110–160 ms cold or warm (one first-ever 819 ms); the DNS + TCP + TLS saving on a real network can't be
  measured here. What it measurably removes: the first-compile lexicon/JIT cost (17 → 2 ms) and the local
  probe for `auto` (cached 15 s).

Daemon, `apps/cli/scripts/bench-daemon.ts` (Linux x64; idle CPU in clock ticks over 30 s):

|        | binary (linux / darwin-arm64) | cold start to hello p50 / p95 | idle RSS | idle CPU         |
| ------ | ----------------------------- | ----------------------------- | -------- | ---------------- |
| before | 105.0 / 85.7 MB               | 65 / 78 ms                    | 51.5 MB  | 3 ticks / 10 s   |
| after  | 108.0 / 88.9 MB               | 11–13 / 12–16 ms              | 41–42 MB | 4–7 ticks / 30 s |

An empty compiled Bun process reading stdin measures 13 ms, 34.6 MB and 4 ticks / 30 s: the daemon sits at
the runtime's floor for start and idle CPU; size is the embedded Bun runtime (the JS is ~0.7 MB).

## Done

- **App window, daemon side (2026-12-16).** `SottoConfig.agents` prefs (askQuestion, doneWhen, keepVerbatim,
  model) in core compile/retarget; retarget follows the new agent's prefs. User terms in `user-terms.json`
  (`lexicon.setUserTerms`), fed to the model as `<names>`, spellings restored deterministically, known to
  fidelity; `lexicon.list` pages built-ins and suggests project names from `cwd`. `account.usage` maps the
  existing `GET /v1/account`. Verified: snapshot of every eval fixture × agent unchanged under default
  prefs, `examples.ts --check`, a test per toggle, runtime/daemon tests, `bun run check`, `scripts/e2e.sh`.
  No live spend.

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
- Sotto Cloud client (follow-up): key is `SOTTO_CLOUD_KEY` (a per-device `sk-sotto-…` key); no invented default
  URL (`SOTTO_CLOUD_DEFAULT_URL` is unset until a domain is chosen; without SOTTO_CLOUD_URL/`endpoints` it is
  unavailable with a hint); speech-to-text via Cloud (`TRANSCRIBE_KINDS` starts with sotto-cloud);
  `sotto cloud trial` / `sotto cloud status`. Verified: unit tests against fake servers built from
  `apps/cloud/README.md`, then the compiled binary against the real `apps/cloud` app served locally with real
  OpenRouter upstream: no-URL error, trial (twice; same device id, file 0600), `providers` → `auto →
  sotto-cloud/auto`, a real compile through Cloud, and `cloud status` showing 1 of 100 compiles.
- Live (proxy-injected OpenRouter key, gated on `scripts/openrouter-budget.sh`, ~$0.06 total): the live smoke
  test passes for every OpenRouter catalog model (Haiku 5.5, Sonnet 5.5, GPT-6.2 Sol, Gemini 3.8 Flash,
  Gemini 4 Hydrogen); real `sotto compile` against this repo with Haiku 5.5 (2.2 s) and Opus 5.5 (6.2 s), both
  fidelity-clean. This caught a real bug: Gemini on OpenRouter spent the whole budget thinking and stopped with
  `length`; fixed (see Decisions).
- Root `bun run check`: green.

## Decisions

- **Latency pass (2026-12-15)**: kept only what measured as a win (table above). `--minify --bytecode` builds
  (+3 MB for 5× faster start); MCP server imported only by `sotto mcp`; lexicons validated on first use;
  `cache_control` on the stable prefix for Anthropic (direct and OpenRouter `anthropic/*`), driven by the new
  `LLMRequest.cachePrefix`; Anthropic direct `output_config.effort: "low"` (models ≥ 4.6, Opus 4.5);
  OpenRouter `reasoning: low` kept (without it Gemini 3.8 Flash spent 1064 reasoning tokens, 12.7 s).
- **Tried, not kept**: `reasoning: {effort: "minimal"}` on Gemini (no faster); `reasoning: none` (Gemini
  400s: reasoning is mandatory); dropping `reasoning` for Claude (no change); OpenRouter `verbosity: low`
  (no clear change, p95 worse); `max_tokens` 1500 (no latency effect; 3000 stays). Not tried: dropping
  always-empty schema fields (~50 output tokens, ~0.2 s on Haiku) because strict OpenAI schemas need every
  key required, and that is the compiler's call.
- **provider.warm**: HEAD to the API base with no key (any status counts), Ollama empty-chat model load;
  20 s reuse window per provider/model; never throws. `target` param accepted but unused (the compile model
  doesn't depend on the agent).
- **Fallback**: one retry on the next ready provider in the auto order (keys, endpoints, local servers
  already detected; no new probing) for `unreachable` only (5xx after retry, timeout, no connection). The
  primary's error is reported if both fail. Hosted timeout 30 s (was 60).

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
- **OpenRouter reasoning**: send `reasoning: {effort: "low"}` (compiling is a short extraction). With
  `require_parameters`, a model that can't reason gets OpenRouter's 404 "No endpoints found that can handle the
  requested parameters"; we retry once without `reasoning`, and if the schema itself is the problem the
  structured-output fallback (instructions + local validation) now also triggers on that 404, not only on 400.
- **`device-id`** for `cloud trial` lives next to the config (0600): re-asking on the same machine replaces its
  key on the same trial account rather than minting new trials. Keys themselves are never written.
- Blank optional arguments (`model: ""`) mean "use the default" on every surface, because some MCP
  clients send every field.

## Asks

- None open. (`SottoConfig.endpoints` landed in 2e8bfc3; the CLI now uses the contract type.)

## Risks

- Darwin binaries are cross-compiled on Linux and unsigned. The mac build must codesign them with the
  `allow-jit` and `allow-unsigned-executable-memory` entitlements (Bun's JIT needs both).
- Sotto Cloud has no address until the user deploys it and picks a domain; set `SOTTO_CLOUD_DEFAULT_URL` in
  `packages/providers/src/catalog.ts` then. Until then Cloud needs `SOTTO_CLOUD_URL` or `endpoints["sotto-cloud"]`.
- Only OpenRouter was exercised live. Anthropic, OpenAI, Gemini and Groq direct wires are tested against fakes
  built from their docs.
