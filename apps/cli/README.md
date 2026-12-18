# sotto (CLI, daemon, MCP server)

> The `sotto` that ships is the Rust engine in `apps/engine`: same commands, flags, RPC methods and MCP tools,
> built with `cargo build --release --manifest-path apps/engine/Cargo.toml`. This TypeScript package is the
> reference it was ported from. Its tests run against either (`SOTTO_BIN=apps/engine/target/release/sotto bun
> test apps/cli/test`). The usage.* methods exist only in the engine.

Say what you want; get the prompt a specialist would write, tuned for the agent you use.

```bash
sotto "make the room feel sunlit, light up a wall the sun never touches"
sotto "…" --target codex --learn
echo "…" | sotto --json
```

Run it inside your repo. Sotto reads the repo, its agent instruction files, git state and (if allowed)
your latest Claude Code or Codex session, then compiles. The prompt goes to stdout on its own, so
`sotto "…" | pbcopy` copies exactly the prompt; details (terms, profile, model, timing) go to stderr.
If two readings would build different things, Sotto asks one question (answer inline, or pass `--answer`).
Exit codes: 0 prompt, 1 error, 3 question unanswered (non-interactive), 130 cancelled.

## Models

`sotto providers` shows what is usable and what `auto` picks. Order: your `providerOrder`, then local
servers (Ollama, LM Studio, llama.cpp and other OpenAI-compatible servers on localhost), then Sotto Cloud,
then whichever key you have.

| Provider                             | Key                  | Default model                |
| ------------------------------------ | -------------------- | ---------------------------- |
| Sotto Cloud                          | `SOTTO_CLOUD_KEY`    | `auto`                       |
| OpenRouter                           | `OPENROUTER_API_KEY` | `anthropic/claude-haiku-5.5` |
| Anthropic                            | `ANTHROPIC_API_KEY`  | `claude-haiku-5-5`           |
| OpenAI                               | `OPENAI_API_KEY`     | `gpt-6.2-sol`                |
| Gemini                               | `GEMINI_API_KEY`     | `gemini-3.8-flash`           |
| Groq                                 | `GROQ_API_KEY`       | `openai/gpt-oss-120b`        |
| Ollama, LM Studio, OpenAI-compatible | none                 | best installed chat model    |

```bash
sotto config set compileModel ollama/qwen3:8b
sotto config set endpoints.openai-compatible http://my-box:8080/v1
sotto providers test
```

If a second provider is set up (a key, an endpoint, or a local server already found), a compile whose provider
is down (5xx after one retry, no answer within 30 s, no connection) is retried once on it. Auth, rate-limit and
bad-output errors are never retried elsewhere, and a key is only ever sent to the address it was set up for.

Config lives in `~/.config/sotto/config.json` (`$XDG_CONFIG_HOME` and `$SOTTO_CONFIG_DIR` respected).
Keys are read from the environment and never written to disk.

## Sotto Cloud

Sotto Cloud has no built-in address until it is deployed under a chosen domain (`SOTTO_CLOUD_DEFAULT_URL` in
`packages/providers/src/catalog.ts`). Point Sotto at your deployment, then get a free key for this machine:

```bash
export SOTTO_CLOUD_URL=https://sotto-cloud.<account>.workers.dev   # or: sotto config set endpoints.sotto-cloud <url>
export SOTTO_CLOUD_KEY=$(sotto cloud trial)                          # prints only the key; put it in your shell profile
sotto cloud status                                                   # plan, usage this week, devices (--json for all of it)
```

The key is a per-device `sk-sotto-…` key. A `SOTTO-…` licence code only adds a device to a Pro account (the
Mac app does that). `cloud trial` keeps a random device id in `device-id` next to the config (mode 0600), so
asking again replaces this machine's key on the same account instead of starting a new trial. Sotto Cloud
also does speech-to-text for the Mac app; `transcribe.run` tries it first.

## MCP

```bash
claude mcp add sotto -- sotto mcp
```

Tools: `compile_prompt` (renders for the calling agent by default), `gather_context`, `lookup_term`.

## Daemon (for the Mac app)

`sotto daemon` speaks newline-delimited JSON-RPC 2.0 over stdio: one object per line, UTF-8.
Every method in `packages/contracts/src/rpc.ts` is implemented. stdout carries protocol only; logs go to stderr.

- Requests run concurrently; responses may arrive out of order (match on `id`).
- `compile.run` sends `compile.progress` notifications (`{ requestId, stage }`, stages `lexicon`, `intent`,
  `question`, `render`, `fidelity`, then `done`) before its response.
- A compile `target` is `{ agent, model?, harness?, workType? }`. `agent` is one of the five original ids
  (`claude-code`, `codex`, `cursor`, `gemini-cli`, `other`); `harness` is a catalog id from `catalog/targets.json`
  (e.g. `grok-build-cli`, `deepseek-web`, `t3-code`) and wins when the engine knows it, so send both: the
  harness's mapped agent in `agent`, its id in `harness`. With no `model`, the harness's default applies.
  `workType` pins a `catalog/work-types.json` id instead of the inferred one; the result reports `workType`.
  A known harness other than `other` always compiles, even with no repo (a web chat or app builder).
- `compile.cancel { requestId }` aborts a running compile; that `compile.run` then fails with code -32003.
- `compile.retarget` works on the last 32 compiled requestIds; it makes no model call. For an older prompt (history, or after a
  daemon restart) pass `restore: { request, result }` exactly as `compile.run` took and returned them.
- `provider.warm` (send it on key-down) resolves the model the next compile will use and opens its connection
  (one bodiless `HEAD`, no key, no tokens) or, for Ollama, loads the model. Calls within 20 s reuse the last
  result. `warmed: false` means nothing is configured or the provider can't be reached; it never errors.
- `compile.progress` on the `lexicon` stage carries `detail`, e.g. `"4 terms found"`.
- `compile.partial { requestId, prompt }` previews the prompt while the model's reply streams in (OpenRouter, Groq,
  LM Studio, OpenAI-compatible servers), at most one every 80 ms. The `compile.run` result replaces it and may
  differ from it, or be a question; no preview arrives after the result.
- The result's `timings.stages` says where the time went: `prepareMs`, `lexiconMs`, `intentMs`, `renderMs`,
  `fidelityMs`, and each model call's `connectMs` (0 on a kept-alive connection), `ttfbMs` and `ms`.
- `config.setSecrets` keeps keys in memory only; an empty string removes one.
- `config.set { patch: { agents: { codex: { doneWhen: false } } } }` sets per-agent prompt preferences
  (`askQuestion`, `doneWhen`, `keepVerbatim`, all on by default, and `model`, the model profile the render
  targets). Agents merge: a patch changes only the flags it names, `null` resets a flag, `{ codex: null }`
  resets the agent. `compile.run` uses `target.agent`'s preferences; `compile.retarget` uses the new agent's.
- `config.set { patch: { vocabulary: "keep" } }` turns vocabulary upgrades off. With `"upgrade"` (the default) the
  prompt says the speaker's lay wording in the field's precise terms ("not jump around when it loads" becomes
  "cumulative layout shift"), keeping intent, names, numbers, files and quoted text, and `compile.run` returns each
  replacement in `upgrades: [{ said, term, why, entryId? }]` (absent when there are none). `said` is always the
  speaker's exact words, `term` is always written in the prompt, and a term from a lexicon carries its `entryId`.
  A retarget keeps the upgrades. `"keep"` asks for and records none (`keepVerbatim` then applies as before).
- `lexicon.list { field?, query?, offset?, limit?, cwd? }` returns every field (`{ field, title, count }`),
  one page of built-in entries (`{ id, term, field, definition, settles }`, 50 by default, 200 at most;
  `total` counts matches before paging), the user's own terms in full, and with `cwd`, `suggestions`: the
  project's name and workspace packages not already kept. Suggestions are never saved on their own.
- `lexicon.setUserTerms { terms: [{ term, definition? }] }` replaces the user's own terms. They are trimmed,
  deduplicated case-insensitively and saved to `user-terms.json` next to the config; the tidy list comes back.
  A term said in a compile goes to the model with its definition, and its spelling is restored verbatim in the
  prompt (`moss runner` becomes `moss-runner`). A malformed entry fails with -32005.
- `account.usage` returns `{ kind: "cloud" | "own-key" | "local", compilesUsed?, compilesLimit?,
  transcriptionsUsed?, transcriptionsLimit?, resetsAt? }` for the model that compiles. The numbers come
  only with `cloud`, read from Sotto Cloud's `GET /v1/account`; limits are absent on Pro. If no model is
  set up, it fails with -32001 (`config`).
- Closing stdin cancels running work and exits 0.

Errors: standard codes (-32700 parse, -32600 invalid request, -32601 unknown method, -32602 invalid params,
-32603 internal) plus:

| Code   | Meaning                        | `error.data.kind`                                           |
| ------ | ------------------------------ | ----------------------------------------------------------- |
| -32001 | provider failed                | `auth`, `rate_limit`, `unreachable`, `bad_output`, `config` |
| -32002 | compiler refused               | `empty_utterance`, `intent_invalid`, `model_failed`         |
| -32003 | cancelled                      | `cancelled`                                                 |
| -32004 | unknown requestId for retarget | `unknown_request`                                           |
| -32005 | invalid settings               | `config`                                                    |

`error.message` is a sentence for the user; `error.data.hint` is the next step. Show both. Provider errors also
carry `error.data.provider` (e.g. `"openrouter"`) so the app can name it.

## Building binaries

The shipped binary: `cargo build --release --manifest-path apps/engine/Cargo.toml` (`apps/engine/target/release/sotto`).
The TypeScript reference build:

```bash
bun apps/cli/scripts/build.ts                 # darwin-arm64, darwin-x64, linux-x64
bun apps/cli/scripts/build.ts darwin-arm64    # one target
bun apps/cli/scripts/build.ts --target bun-darwin-arm64 --outfile "$RUNNER_TEMP/sotto"   # CI: one target, explicit path
```

Output: `apps/cli/dist/sotto-<target>` and `apps/cli/dist/SHA256SUMS`. Standalone (Bun embedded), and
byte-identical across rebuilds of the same source with the same Bun version. Binaries cross-compiled on
Linux are not code-signed; sign them on macOS when bundling. Built with `--minify --bytecode`; the MCP server
is loaded only by `sotto mcp`.

Measuring: `bun apps/cli/scripts/bench-daemon.ts` (size, cold start to `sotto.hello`, idle RSS and CPU) and
`scripts/openrouter-budget.sh && bun apps/cli/scripts/bench-latency.ts --models <p/m,…>` (per-stage p50/p95 of
real compiles; it spends real money).
