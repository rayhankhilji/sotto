# Usage tracking: what each source exposes (December 2026)

Sotto's tracker reads what coding agents already write to disk. Nothing is uploaded, no browser
cookies are read, and no secret is touched except, opt-in, Claude Code's own sign-in.

## Open-source trackers surveyed

| Project                                                   | Licence                     | What we took                                                                                                                                                                                                                                                                                                                                                                                                                                                          |
| --------------------------------------------------------- | --------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **ryoppippi/ccusage** (`7c35dbc`)                         | MIT                         | The model. Now a Rust workspace with adapters for ~20 agents. Ported: Claude Code paths and parsing, message+request de-duplication and its tie-breaks, sidechain replay rule, Codex cumulative-delta logic, Gemini token normalisation, long-context and cache pricing rules, five-hour blocks, burn rate and projection. Not ported: its telemetry crate, models.dev catalogue, per-vendor price schedules, Codex fork-replay reconstruction, the ~15 other agents. |
| **steipete/CodexBar** (`1a9a8cb`)                         | MIT                         | How Claude plan meters are read: `GET api.anthropic.com/api/oauth/usage` with Claude Code's OAuth token and `anthropic-beta: oauth-2025-04-20`; response `five_hour`, `seven_day`, `seven_day_opus`, `seven_day_sonnet` with `utilization` (percent) and `resets_at`. Also its web path (claude.ai cookies) and Cursor path (cursor.com cookies), which we rejected.                                                                                                  |
| **Maciek-roboblog/Claude-Code-Usage-Monitor** (`c9d1abb`) | MIT                         | The idea of capturing Claude Code's status-line `rate_limits`, and the guard for its known slip (percent carrying the reset epoch). Its P90 limit estimate was not ported; ccusage's "largest earlier block" is simpler and good enough.                                                                                                                                                                                                                              |
| **openai/codex** (`93fa3c4`)                              | Apache-2.0                  | Field names only: `TokenCountEvent { info, rate_limits }`, `RateLimitSnapshot { primary, secondary, plan_type, limit_id }`, `RateLimitWindow { used_percent, window_minutes, resets_at }`, `TokenUsage` incl. `cache_write_input_tokens`.                                                                                                                                                                                                                             |
| **google-gemini/gemini-cli** (`35d7eb3`)                  | Apache-2.0                  | Field names only: chat recording JSONL, `TokensSummary { input, output, cached, thoughts, tool, total }`, `.project_root`.                                                                                                                                                                                                                                                                                                                                            |
| **BerriAI/litellm** (`3d67ded`)                           | MIT (outside `enterprise/`) | Price data: `model_prices_and_context_window.json`, trimmed to ~100 models by `scripts/trim_pricing.py`.                                                                                                                                                                                                                                                                                                                                                              |

Code is re-implemented, not copied; credits are in `NOTICE.md`.

## Per source

**Claude Code** — reliable, local. `~/.claude/projects/<encoded cwd>/<session>.jsonl` (also
`~/.config/claude/projects`, `$CLAUDE_CONFIG_DIR`, `subagents/` below sessions). Each assistant
message has `message.usage` with input, output, cache-creation (with a 5-minute/1-hour TTL split)
and cache-read tokens, plus `model`, `requestId`, `sessionId`, `cwd`, `isSidechain`. Pitfalls handled:
one line per content block, responses copied into resumed sessions and `/btw` sidechains, synthetic
zero-token records, agent-progress envelopes. Claude Code deletes transcripts after
`cleanupPeriodDays` (30 by default), so history older than that is gone unless Sotto keeps its own
copy (not done yet). No plan limits are written to these logs.

**Claude plan meters** — three routes:

1. _Status line (documented, chosen as default)._ Claude Code pipes `rate_limits.five_hour` and
   `seven_day` (`used_percentage`, `resets_at`) to the status-line command for Pro/Max/Ultra plans.
   Sotto captures only those numbers when the user routes their status line through Sotto. Fresh
   while Claude Code runs; covers claude.ai and desktop use because the windows are shared, but only
   updates when Claude Code next responds.
2. _OAuth usage endpoint (undocumented, experimental, opt-in)._ Same numbers account-wide, any time,
   using Claude Code's stored credential read-only (`~/.claude/.credentials.json`; on macOS the
   "Claude Code-credentials" Keychain item, which is Claude Code's own). Can change or be
   rate-limited without notice (CodexBar shows 429s in practice), so it is off by default, polled at
   most every 5 minutes, never refreshes the token (that would rotate Claude Code's refresh token),
   and fails soft.
3. _claude.ai web API with browser cookies_ — off-limits (other apps' secrets).

**Codex** — reliable, local. `~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl` (plus
`archived_sessions/`, `$CODEX_HOME`; older rollouts are zstd-compressed `.jsonl.zst`). `token_count`
events carry cumulative `total_token_usage` and per-request `last_token_usage`; repeated snapshots
must be skipped and deltas taken when `last` is missing. Input includes cached tokens. The same
events carry `rate_limits`: primary (5-hour) and secondary (weekly) `used_percent`, `window_minutes`,
`resets_at`, `plan_type`, shared with chatgpt.com and the Codex apps. Known gap: forks copy their
parent's lines; we de-duplicate by timestamp + cumulative totals, which holds when copies keep their
timestamps (they do today); ccusage's full fork-replay matcher was not ported.

**Gemini CLI** — reliable, local. `~/.gemini/tmp/<project>/chats/session-*.jsonl` (older versions:
whole-file `.json`, rewritten each turn). `gemini` messages carry `tokens` straight from the API's
usage metadata; messages are re-appended once tokens arrive, so de-duplicate by id. Input includes
cached tokens when `total` says so. `<project>/.project_root` names the directory (older hashed
directories cannot be mapped back). Telemetry (OpenTelemetry to a local file) is off by default and
not needed. No plan limits locally: Gemini's free tier has per-day request quotas that are not logged.

**Cursor** — no local token logs. Its SQLite state (`state.vscdb`) holds chat state, not per-request
token counts; usage lives on cursor.com behind a session cookie. Off-limits; not tracked.

**Browser tabs** (claude.ai, chatgpt.com in Chrome or Safari) — no token logs anywhere on disk we
may read. They are covered by the plan meters, because the 5-hour and weekly windows are shared
between web, desktop and CLI on one account.

## What's reliable

Token counts from all three CLIs: yes, exact per request. Costs: API list-price estimates from a
dated snapshot (no network); subscription users pay a flat fee, so cost reads as "value extracted".
Plan percentages: exact when fresh (Codex log, Claude status line, Claude OAuth); our five-hour
block and burn-rate numbers are estimates from local logs only, and the limit estimate is "the
biggest block you've had", because no provider publishes token limits.

## Off-limits

Browser cookies, other apps' Keychain items, refreshing or rewriting Claude Code's credential,
uploading anything, reading or storing prompt or response text (parsers skip content; only counts,
model, project path, session and timestamps are kept, in memory).
