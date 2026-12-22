# sotto (CLI, daemon, MCP server)

> The `sotto` that ships is the Rust engine in `apps/engine`: same commands, flags, RPC methods and MCP tools,
> built with `cargo build --release --manifest-path apps/engine/Cargo.toml`. This TypeScript package is the
> reference it was ported from. Its tests run against either (`SOTTO_BIN=apps/engine/target/release/sotto bun
> test apps/cli/test`). The usage.* methods, `prompt.suggest` and `sotto suggest` exist only in the engine.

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

The model writes the prompt itself, as the sharpest practitioner of each field involved would: your intent in
your voice, with each lay phrase replaced by the field's precise term, and every name, number, path and quoted
string kept. Its length follows the ask: a few lines for a follow-up, a compact brief for a task, and for a
kickoff the full brief (frame, your words, diagnosis, what to build, acceptance, constraints, process, report
back) built on the project's real files, gates and conventions. With `--learn`, each upgrade is listed.

```bash
sotto suggest "the search box fires a request on every keystroke, make it wait till i stop typing"
```

`sotto suggest` rewrites a prompt you typed the same way, never asks a question, and prints nothing to stdout
(only a reason to stderr, exit 0) when the draft is too short, isn't a request, or is already precise.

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
- `compile.partial { requestId, prompt }` previews the prompt text as the model writes it (OpenRouter, Groq,
  LM Studio, OpenAI-compatible servers), at most one every 80 ms, cut at a word boundary and already in the
  target's format. The `compile.run` result replaces it and may differ from it, or be a question; no preview
  arrives after the result, and none for a reply that asks a question.
- A `compile.run` result's profile ends `@2` when the model wrote the prompt (`@1` is the template a structured
  reply, or older history, renders through). `depth` says how much it wrote: `quick` (a follow-up or small fix),
  `task` or `kickoff`. `fidelity.untracedClaims` lists any name, number or path the speaker said that the
  prompt dropped, and any number or path it states that neither the speaker nor the project did; a dropped one
  costs one repair turn first. `compile.retarget` of an `@2` prompt only changes its surface (XML sections for
  Claude, `@path` mentions where the harness takes them, markdown elsewhere), with no model call.
- `prompt.suggest { requestId, text, target, context }` rewrites a draft typed into the target's input box, for
  a coach that offers to swap it in. It returns `{ kind: "suggestion", worth, prompt, upgrades, gist, timings }`:
  `worth: false` (with an empty `prompt`) when the draft is too short, isn't a request ("thanks", "ok
  continue"), is already precise, or the rewrite would drop something typed exactly; the short ones are decided
  locally with no model call. `gist` is at most 70 characters ("Names it: debounce, request cancellation"). It
  never asks a question, streams `compile.partial` under its `requestId`, and `compile.cancel` stops it (-32003);
  send a new requestId as the draft changes and cancel the old one.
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

## Project brain (what `context.gather` adds)

The pack carries four optional fields that make the prompt read like it came from someone who knows the project.
None of them calls a model, and none of them is ever logged.

- `brief: { summary, layout[≤20], gates[], conventions[≤15], status? }`: what the project is, where things live,
  the commands that must pass (from `package.json` scripts, Makefile/justfile targets, CI workflow steps, and the
  commands in CLAUDE.md, AGENTS.md, CONTRIBUTING and the docs they link), the rules agents follow (from those docs,
  the PR template, and git history: commit trailers, Conventional Commits, branch prefixes) and what's in flight
  (`STATUS`/`TODO`/`ROADMAP`, `docs/status/*.md`). It is built in about 30 ms, cached in memory and at
  `<config dir>/brain/brief-<hash>.json`, keyed by the default branch's head and the mtimes of the files it read,
  and rebuilt in the background when the key changes; a gather never waits for a rebuild, only the first ever
  gather of a repo waits (up to its budget) for the first build. Trimmed to about 5,200 characters.
- `memory: [{ at, ask, outcome?, open? }]`, newest first, at most 8: each compile's request for this project, one
  line, and what came of it, joined later from evidence: a commit or the open PR that matches it, the agent's
  session reporting it done, or a follow-up reporting a problem. `open` lists what the speaker left undecided.
  Stored only on this machine at `<config dir>/brain/memory-<hash>.json` (mode 0600), at most 200 per project.
  `config.set { patch: { memory: false } }` stops recording and leaves the field out; it is on by default.
- `research: [{ path, line, symbol?, excerpt, why }]`, at most 6: where the things the speaker named are defined
  and called, with up to 12 numbered lines each. Names are heard the way people say them ("intent system" →
  `INTENT_SYSTEM`, "render dot rs" → `render.rs`, "begin work" → `beginWork`). It runs in `compile.run` (it needs
  the ramble), within 150 ms; on a 7,000-file repo it takes about 30 ms. Files are read only inside the repo: a
  tracked symlink pointing outside it is never followed.
- `github.prs` (every open PR, newest first, at most 10, each with its checks) and `github.defaultBranchCi`.

### GitHub access

Only the repo's `owner/name`, branch names and an issue or PR number the speaker said go to GitHub, never the
ramble's text. The token is the first of:

1. `GH_TOKEN` or `GITHUB_TOKEN` in the daemon's environment;
2. `oauth_token` for github.com in gh's `hosts.yml` (`$GH_CONFIG_DIR`, `$XDG_CONFIG_HOME/gh` or `~/.config/gh`);
3. `gh auth token --hostname github.com`, which reads the macOS keychain, where `gh auth login` keeps the token by
   default. `gh` is looked for on `PATH` and then in `/opt/homebrew/bin`, `/usr/local/bin`, `/opt/local/bin`,
   the Nix profile and `~/.local/bin`, since an app launched from Finder gets launchd's short `PATH`.

With no token, public repos still work unauthenticated (60 requests an hour, so refreshes are every 10 minutes);
the open-PR list needs a token. No token found is retried every 5 minutes, so `gh auth login` is picked up
without a restart. Refreshes run in the background with ETags (unchanged data costs no rate limit) every 60 s
when authenticated, and stop when fewer than 5 requests remain until GitHub's reset. A first fetch hands the
gather the repo, this branch's PR and CI and the open issues as soon as they are in; the PR list follows.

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
