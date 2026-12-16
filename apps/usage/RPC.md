# Usage tracker: JSON-RPC methods

The engine links `sotto_usage` (path dependency `../usage`), keeps one `Tracker` for the daemon's
lifetime and maps these methods 1:1 onto it. Every result type derives `serde::Serialize` and
produces exactly the JSON below (camelCase keys, `null` for absent options). Times are RFC 3339 UTC
strings; local dates are `YYYY-MM-DD`; money is USD as a float.

```rust
let mut tracker = sotto_usage::Tracker::new(sotto_usage::Config::from_env());
tracker.set_claude_oauth_limits(config.usage.claude_limits_check); // opt-in, default false
```

| Method                       | Rust                                                   | Cost                                            |
| ---------------------------- | ------------------------------------------------------ | ----------------------------------------------- |
| `usage.refresh`              | `tracker.refresh() -> RefreshReport`                   | warm: 3–30 ms; cold: ~0.2 s per GB of logs      |
| `usage.summary`              | `tracker.summary(&req) -> Result<Summary, UsageError>` | 1–15 ms, from memory                            |
| `usage.limits`               | `tracker.limits() -> Limits`                           | ~6 ms; up to ~10 s once per 5 min when opted in |
| `usage.sources`              | `tracker.sources() -> Sources`                         | microseconds                                    |
| `usage.captureStatusline`    | `capture_statusline(bytes, dir, now)`                  | CLI hook, not an RPC (see below)                |
| notification `usage.changed` | engine-side, from `RefreshReport`                      |                                                 |

## Watching: `usage.refresh` and `usage.changed`

There is no file watcher. The engine calls `refresh()` on a timer (every 5 s while the usage view
is open, every 60 s otherwise is plenty) and, when `changed` is true, sends the notification
`usage.changed { generation }`. The app then re-requests what it shows. `refresh()` reads only
bytes appended since the last call; a file that shrank, vanished or was replaced makes that agent
re-read from scratch (`rebuilt`). `summary` and `limits` never touch the disk except for the small
status-line capture file, so call `refresh` first.

`usage.refresh` → params `{}`, result:

```json
{
  "changed": true,
  "generation": 4,
  "filesSeen": 996,
  "filesRead": 2,
  "bytesRead": 18234,
  "linesSkippedMalformed": 0,
  "rebuilt": [],
  "durationMs": 3
}
```

## `usage.summary`

Params (all optional; unknown keys are rejected):

```json
{
  "range": "30d",
  "since": "2026-12-01",
  "until": "2026-12-16",
  "timezone": "Europe/London",
  "agents": ["claude-code", "codex"],
  "project": "/Users/me/code/shader"
}
```

- `range`: `today`, `7d`, `30d` (default), `month` (calendar month to date) or `all`. Ignored when
  `since` or `until` is present. Dates are inclusive, in `timezone`.
- `timezone`: an IANA name or a fixed offset (`-08:00`). Default: the system zone.
- `agents`: any of `claude-code`, `codex`, `gemini-cli`, `sotto`.

Result:

```json
{
  "range": { "since": "2026-12-11", "until": "2026-12-11", "timezone": "Europe/London" },
  "totals": {
    "input": 3060,
    "output": 435,
    "cacheWrite": 0,
    "cacheRead": 1500,
    "reasoning": 90,
    "totalTokens": 4995,
    "costUsd": 0.04218,
    "requests": 7,
    "unpricedRequests": 0
  },
  "days": [
    {
      "date": "2026-12-11",
      "input": 3060,
      "output": 435,
      "cacheWrite": 0,
      "cacheRead": 1500,
      "reasoning": 90,
      "totalTokens": 4995,
      "costUsd": 0.04218,
      "requests": 7,
      "unpricedRequests": 0,
      "agents": [
        {
          "agent": "codex",
          "input": 3000,
          "output": 400,
          "cacheWrite": 0,
          "cacheRead": 1500,
          "reasoning": 90,
          "totalTokens": 4900,
          "costUsd": 0.041475,
          "requests": 4,
          "unpricedRequests": 0
        },
        {
          "agent": "claude-code",
          "input": 60,
          "output": 35,
          "cacheWrite": 0,
          "cacheRead": 0,
          "reasoning": 0,
          "totalTokens": 95,
          "costUsd": 0.000705,
          "requests": 3,
          "unpricedRequests": 0
        }
      ]
    }
  ],
  "agents": [{ "agent": "codex", "...": "same totals fields" }],
  "projects": [
    { "path": "/Users/me/code/api", "name": "api", "...": "totals fields", "agents": ["codex", "sotto"] },
    { "path": null, "name": null, "...": "usage whose project is unknown" }
  ],
  "models": [{ "model": "gpt-5.5", "agent": "codex", "...": "totals fields" }],
  "pricing": { "source": "LiteLLM model_prices_and_context_window.json", "snapshot": "2026-12-16" },
  "generation": 4
}
```

Token fields mean the same for every agent:

- `input`: prompt tokens not read from or written to a cache (OpenAI and Gemini counts, which
  include cached tokens, are normalised to this).
- `output`: includes reasoning/thinking tokens, which are billed as output; `reasoning` repeats that
  share where the agent reports it (Codex, Gemini).
- `cacheWrite`, `cacheRead`: prompt-cache writes and hits.
- `totalTokens` = input + output + cacheWrite + cacheRead.
- `costUsd`: API list price from the bundled snapshot (the agent's own `costUSD` when it logged
  one; the provider's reported charge for Sotto's calls). For subscription plans this is what the
  same use would cost on the API, which is the "maxxing" number. `unpricedRequests` counts requests
  whose model is not in the snapshot; their tokens count and their cost is 0.
- Rows are sorted by cost, largest first; `days` oldest first and only days with usage.

Errors: `UsageError { message, hint }` → JSON-RPC error `-32602` with `data: { message, hint }`,
e.g. `{ "message": "Unknown range \"fortnight\".", "hint": "Use today, 7d, 30d, month or all, or give since/until dates." }`.

## `usage.limits`

Params `{}`. One entry per subscription provider, always both, so the app can show each row's state.

```json
{
  "providers": [
    {
      "agent": "claude-code",
      "status": "available",
      "source": "claude-statusline",
      "plan": null,
      "observedAt": "2026-12-16T13:40:00Z",
      "reason": null,
      "message": null,
      "meters": [
        {
          "id": "five-hour",
          "label": "5-hour",
          "usedPercent": 25.0,
          "windowMinutes": 300,
          "resetsAt": "2026-12-16T17:00:00Z",
          "resetSinceObserved": false,
          "projection": { "percentAtReset": 75.0, "fullAt": null }
        },
        {
          "id": "weekly",
          "label": "Weekly",
          "usedPercent": 41.2,
          "windowMinutes": 10080,
          "resetsAt": "2026-12-20T09:00:00Z",
          "resetSinceObserved": false,
          "projection": null
        }
      ],
      "block": {
        "start": "2026-12-16T12:00:00Z",
        "end": "2026-12-16T17:00:00Z",
        "active": true,
        "lastActivity": "2026-12-16T13:39:12Z",
        "tokens": {
          "input": 5120,
          "output": 48211,
          "cacheWrite": 210334,
          "cacheRead": 3902114,
          "reasoning": 0
        },
        "totalTokens": 4165779,
        "costUsd": 9.84,
        "requests": 212,
        "burnRate": { "tokensPerMinute": 43393.5, "costPerHour": 6.15 },
        "projected": { "totalTokens": 9372000, "costUsd": 22.1 },
        "limitEstimate": { "tokens": 11800421, "basis": "max-previous-block" },
        "projectedLimitAt": null
      }
    },
    {
      "agent": "codex",
      "status": "unavailable",
      "source": null,
      "plan": null,
      "observedAt": null,
      "reason": "no-codex-sessions",
      "message": "No Codex sessions on this Mac yet. Limits appear after your first Codex run.",
      "meters": [],
      "block": null
    }
  ],
  "generatedAt": "2026-12-16T13:41:00Z",
  "generation": 4
}
```

- `status`: `available` (reading under 30 minutes old), `stale` (older: the agent hasn't run since,
  so use in the browser or desktop app may not be counted yet; show `observedAt`), `unavailable`
  (no reading; show `message`), `error` (the opt-in check failed; show `message`, older meters may
  still be present).
- `source`: `codex-log` (Codex writes `rate_limits` into its rollouts), `claude-statusline`
  (captured from Claude Code's status-line payload), `claude-oauth` (the opt-in check).
- `reason` codes: `statusline-not-captured`, `oauth-error`, `no-codex-sessions`, `no-limits-recorded`.
- Plan windows are shared by the CLI, desktop app and web app of one account (claude.ai and
  chatgpt.com in Chrome or Safari), so a fresh meter covers browser tabs too.
- `usedPercent` is 0–100 and may exceed 100 where a plan allows it. When the window has reset since
  the reading, `usedPercent` is 0, `resetsAt` is null and `resetSinceObserved` is true.
- `projection` assumes the window's average pace so far continues: `percentAtReset`, and `fullAt`
  when that pace reaches 100% before the reset.
- `block` is the local estimate from this agent's own logs (ccusage's five-hour blocks): the latest
  block, active or not. `limitEstimate` is the largest earlier block, because providers publish no
  token limits; `projectedLimitAt` is when the burn rate reaches it, if before the block ends.

## `usage.sources`

Params `{}`. For onboarding and settings ("Found Claude Code and Codex logs").

```json
{
  "sources": [
    {
      "agent": "claude-code",
      "paths": ["/Users/me/.config/claude/projects", "/Users/me/.claude/projects"],
      "records": 150029,
      "firstSeen": "2026-09-01T08:12:00Z",
      "lastSeen": "2026-12-16T13:39:12Z"
    },
    {
      "agent": "codex",
      "paths": ["/Users/me/.codex/sessions", "/Users/me/.codex/archived_sessions"],
      "records": 0,
      "firstSeen": null,
      "lastSeen": null
    }
  ],
  "claudeOauthLimits": false,
  "pricingSnapshot": "2026-12-16"
}
```

## Claude status-line capture (recommended Claude meter)

Claude Code pipes a JSON payload to the user's status-line command after each response; for Pro,
Max and Ultra plans it includes `rate_limits.five_hour` / `seven_day` (`used_percentage`,
`resets_at`), documented at code.claude.com/docs/en/statusline. Nothing else on the machine records
these numbers. Wiring, for the engine and the mac app:

1. The engine adds a CLI subcommand, e.g. `sotto usage-statusline [-- <previous command>...]`,
   that reads stdin, calls `capture_statusline(&stdin, state_dir, now_ms)`, then runs the user's
   previous status-line command with the same stdin and prints its output (so their status line
   keeps working). `src/bin/sotto-usage.rs statusline` is a working reference.
2. The mac app offers a toggle ("Read Claude's plan limits from its status line"). With the user's
   consent it sets `statusLine` in `~/.claude/settings.json` to
   `{ "type": "command", "command": "<sotto> usage-statusline -- <their previous command>" }`, and
   restores the previous value when turned off.
3. The capture file (`<state dir>/claude-statusline.json`) holds only the limit numbers and the
   capture time: no session id, path, model or text.

## Opt-in Claude limits check (experimental)

`Config::claude_oauth_limits` / `Tracker::set_claude_oauth_limits(true)`. Reads Claude Code's own
stored sign-in read-only (`~/.claude/.credentials.json`, or on macOS its Keychain item
"Claude Code-credentials" via `/usr/bin/security`, which shows the system's Keychain prompt) and
asks `api.anthropic.com/api/oauth/usage` at most every 5 minutes (15 minutes after an error, or the
server's `Retry-After`). The endpoint is undocumented; any failure is reported as `status: "error"`
with a next step, never a crash. Proposed config field: `SottoConfig.usage.claudeLimitsCheck: boolean`
(default `false`).

## Mapping to the app's `TokenUsage.Report`

The Mac app's Usage page (`apps/mac/Sources/SottoKit/Usage/TokenUsage.swift`) reads one `Report`
for 7, 30 or 90 days. The engine can build it from `usage.summary` (with `since` set to today minus
`days - 1`) and `usage.limits`:

- `daily`: one entry per day of the period, oldest first. `days` only lists days with usage, so
  fill the gaps with `tokens: 0, cost: null`. `tokens` is `totalTokens`; `cost` is `costUsd`, or
  `null` when `unpricedRequests` equals `requests`; `topSpender` is the first (costliest) entry of the day's `agents`.
- `agents`: the top-level `agents`, as `{ spender: agent, tokens: totalTokens, cost: costUsd }`. Agent ids are
  the same strings on both sides (`sotto` included).
- `projects`: `projects`, as `{ name, agents, tokens: totalTokens }`, skipping `name: null`.
- `plans`: `claude` from the `claude-code` provider and `chatgpt` from `codex`. `windows` is `null`
  unless `status` is `available` or `stale`; meter `five-hour` becomes `session`, `weekly` becomes
  `week`, `used` is `usedPercent / 100`, `resetsAt` is copied. `name` is `plan`.

## Sotto's usage log

The engine appends one line per model call to `<sotto config dir>/usage/sotto.jsonl`
(`$SOTTO_CONFIG_DIR/usage/sotto.jsonl`, else `$XDG_CONFIG_HOME/sotto/usage/…`, else
`~/.config/sotto/usage/…`) with `sotto_usage::append_sotto_event(path, &SottoUsageEvent { … })`.
One `write` per line, append-only, UTF-8 JSON, newline-terminated. Counts and metadata only:
never prompt text.

```jsonl
{"v":1,"ts":"2026-12-12T09:00:00.000Z","kind":"compile","model":"anthropic/claude-haiku-4-5","provider":"openrouter","inputTokens":1200,"outputTokens":300,"cacheReadTokens":0,"cacheWriteTokens":0,"costUsd":0.0042,"target":"claude-code","project":"/Users/me/code/shader"}
```

| Field              | Type   | Required | Meaning                                                                                      |
| ------------------ | ------ | -------- | -------------------------------------------------------------------------------------------- |
| `v`                | number | yes      | Format version, `1`.                                                                         |
| `ts`               | string | yes      | RFC 3339 UTC time of the call.                                                               |
| `kind`             | string | yes      | `compile`, `retarget`, `transcribe`, …                                                       |
| `model`            | string | yes      | Model id as sent to the provider.                                                            |
| `provider`         | string | no       | Provider kind (`openrouter`, `anthropic`, `ollama`, `cloud`…).                               |
| `inputTokens`      | number | yes      | Prompt tokens not read from or written to a cache.                                           |
| `outputTokens`     | number | yes      | Completion tokens, reasoning included.                                                       |
| `cacheReadTokens`  | number | no       | Prompt-cache hits.                                                                           |
| `cacheWriteTokens` | number | no       | Prompt-cache writes.                                                                         |
| `costUsd`          | number | no       | The provider's reported charge; omitted → priced from the snapshot. Local models: write `0`. |
| `target`           | string | no       | Agent the prompt was compiled for.                                                           |
| `project`          | string | no       | Absolute path of the user's project.                                                         |

Lines that fail to parse are skipped and counted in `linesSkippedMalformed`. These records appear
in every aggregate as agent `sotto`.
